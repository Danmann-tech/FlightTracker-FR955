import FlightKit
import Foundation

enum LinkState: Equatable {
    case noDevice, bluetoothOff, notConnected, connected
    var label: String {
        switch self {
        case .noDevice: return "No watch chosen"
        case .bluetoothOff: return "Bluetooth off"
        case .notConnected: return "not connected"
        case .connected: return "connected"
        }
    }
}

/// The connection to the Flight Tracker app on the watch.
@MainActor
protocol WatchLink: AnyObject {
    var state: LinkState { get }
    var deviceName: String { get }
    var onMessage: ((Any) -> Void)? { get set }
    var onStateChange: (() -> Void)? { get set }
    func start()
    /// Opens Garmin Connect's device picker; the answer comes back as a URL.
    func chooseDevice()
    func handleURL(_ url: URL) -> Bool
    func send(_ message: [String: Any]) async -> Bool
    /// Asks the watch to open Flight Tracker if it isn't running (a prompt on the watch).
    func openAppOnWatch() async -> Bool
}

/// The watch app's id from watch/manifest.xml. If you change the app id there
/// (for example for a new store listing), change it here too.
enum WatchApp {
    static let id = UUID(uuidString: "578a7bf8-28aa-4654-a1ec-942ed52f18f9")!
    static let urlScheme = "flighttracker-ciq"
}

#if canImport(ConnectIQ)
import ConnectIQ

/// Garmin Connect IQ Mobile SDK. Messages go over Bluetooth, which stays on in flight mode.
@MainActor
final class ConnectIQLink: NSObject, WatchLink, IQDeviceEventDelegate, IQAppMessageDelegate {
    private(set) var state: LinkState = .noDevice
    private(set) var deviceName = ""
    var onMessage: ((Any) -> Void)?
    var onStateChange: (() -> Void)?
    private var device: IQDevice?
    private var app: IQApp?
    private let ciq: ConnectIQ = ConnectIQ.sharedInstance()

    private let kUUID = "watch.uuid", kModel = "watch.model", kName = "watch.name"

    func start() {
        ciq.initialize(withUrlScheme: WatchApp.urlScheme, uiOverrideDelegate: nil,
                       stateRestorationIdentifier: "FlightTrackerConnectIQ")
        let d = UserDefaults.standard
        if let u = d.string(forKey: kUUID), let uuid = UUID(uuidString: u) {
            use(IQDevice(id: uuid, modelName: d.string(forKey: kModel) ?? "", friendlyName: d.string(forKey: kName) ?? "Garmin watch"))
        }
    }

    func chooseDevice() { ciq.showDeviceSelection() }

    func handleURL(_ url: URL) -> Bool {
        guard url.scheme == WatchApp.urlScheme else { return false }
        let devices = (ciq.parseDeviceSelectionResponse(from: url) as? [IQDevice]) ?? []
        // Prefer a Forerunner 955 if several are returned.
        if let dev = devices.first(where: { $0.friendlyName.localizedCaseInsensitiveContains("955") || $0.modelName.contains("955") }) ?? devices.first {
            let d = UserDefaults.standard
            d.set(dev.uuid.uuidString, forKey: kUUID)
            d.set(dev.modelName, forKey: kModel)
            d.set(dev.friendlyName, forKey: kName)
            use(dev)
        }
        return true
    }

    private func use(_ dev: IQDevice) {
        if let old = device { ciq.unregister(forDeviceEvents: old, delegate: self) }
        if let a = app { ciq.unregister(forAppMessages: a, delegate: self) }
        device = dev
        deviceName = dev.friendlyName ?? "Garmin watch"
        ciq.register(forDeviceEvents: dev, delegate: self)
        let a = IQApp(uuid: WatchApp.id, store: WatchApp.id, device: dev)
        app = a
        ciq.register(forAppMessages: a, delegate: self)
        update(ciq.getDeviceStatus(dev))
    }

    private func update(_ s: IQDeviceStatus) {
        switch s {
        case .connected: state = .connected
        case .bluetoothNotReady: state = .bluetoothOff
        case .invalidDevice: state = .noDevice
        default: state = .notConnected
        }
        onStateChange?()
    }

    nonisolated func deviceStatusChanged(_ device: IQDevice!, status: IQDeviceStatus) {
        Task { @MainActor in self.update(status) }
    }

    nonisolated func receivedMessage(_ message: Any!, from app: IQApp!) {
        guard let m = message else { return }
        let box = UncheckedBox(m)
        Task { @MainActor in self.onMessage?(box.value) }
    }

    func send(_ message: [String: Any]) async -> Bool {
        guard let a = app, state == .connected else { return false }
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            ciq.sendMessage(message, to: a, progress: nil) { result in
                c.resume(returning: result == .success)
            }
        }
    }

    func openAppOnWatch() async -> Bool {
        guard let a = app, state == .connected else { return false }
        let installed: Bool = await withCheckedContinuation { c in
            ciq.getAppStatus(a) { st in c.resume(returning: st?.isInstalled ?? false) }
        }
        guard installed else { return false }
        return await withCheckedContinuation { c in
            ciq.openAppRequest(a) { r in
                c.resume(returning: r == .success || r == .failure_AppAlreadyRunning || r == .failure_PromptNotDisplayed)
            }
        }
    }
}

private struct UncheckedBox: @unchecked Sendable {
    let value: Any
    init(_ v: Any) { value = v }
}
#endif

/// A pretend watch for demo mode and the iOS simulator: flies Canberra–Melbourne
/// ten times faster than real time, answers pack transfers, and can lose its GPS
/// so the relay can be tried at home.
@MainActor
final class SimulatedWatch: WatchLink {
    private(set) var state: LinkState = .connected
    let deviceName = "Forerunner 955 (demo)"
    var onMessage: ((Any) -> Void)?
    var onStateChange: (() -> Void)?

    var watchHasGPS = true
    var speedup = 10.0
    private(set) var flying = false
    private var flightStart = Date()
    private var route: [LatLon] = [LatLon(-35.3069, 149.195), LatLon(-37.6707, 144.8379)]
    private var origin = "YSCB", dest = "YMML"
    private var packDate = ""
    private var zones = 0
    private var timer: Timer?
    private var phoneFix: (LatLon, Date)?
    private var expectParts = 0
    private var samples: [TripSample] = []

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
    }

    func chooseDevice() {}
    func handleURL(_ url: URL) -> Bool { false }
    func openAppOnWatch() async -> Bool { true }

    func startFlight(route: [LatLon], origin: String, dest: String) {
        self.route = route.count >= 2 ? route : self.route
        self.origin = origin
        self.dest = dest
        flightStart = Date()
        samples = []
        flying = true
    }

    func endFlight() {
        guard flying else { return }
        flying = false
        let start = Int(flightStart.timeIntervalSince1970)
        let mins = samples.last?.minute ?? 0
        let header: [String: Any] = ["v": 1, "o": origin, "d": dest, "start": start, "end": start + (mins + 2) * 60,
                                     "to": start + 3 * 60, "ld": start + mins * 60,
                                     "km": Int(Geo.lengthKm(samples.map(\.point))), "maxFt": samples.map(\.altFt).max() ?? 0,
                                     "maxKt": 462, "maxCab": samples.map(\.cabinFt).max() ?? 0, "zones": 0,
                                     "cities": 0, "countries": 1, "pd": packDate, "every": 60]
        let rows = samples.flatMap(\.row)
        let chunk = 60 * 4
        let n = max(1, (rows.count + chunk - 1) / chunk)
        for k in 0..<n {
            var m: [String: Any] = ["t": "tr", "id": start, "k": k, "n": n,
                                    "r": Array(rows[(k * chunk)..<min(rows.count, (k + 1) * chunk)])]
            if k == 0 { m["h"] = header }
            deliver(m)
        }
    }

    /// Demo flight minutes since takeoff (sped up).
    private var demoMinutes: Double { Date().timeIntervalSince(flightStart) * speedup / 60 }

    private func tick() {
        var st: [String: Any] = ["t": "st", "o": origin, "d": dest, "pd": packDate, "nz": zones, "bat": 82, "hr": 71,
                                 "trk": flying ? 1 : 0, "q": watchHasGPS ? 4 : 0, "own": watchHasGPS ? 1 : -1, "src": 0]
        guard flying else {
            st["pos"] = watchHasGPS ? 1 : 0
            st["la"] = Int(route[0].lat * 100_000); st["lo"] = Int(route[0].lon * 100_000)
            deliver(st)
            return
        }
        let along = RouteAlong(Geo.routeLine(route))
        let m = demoMinutes
        // Taxi 3 min, then 780 km/h with a gentle climb and descent.
        let km = max(0, (m - 3) * 13)
        if km >= along.totalKm { endFlight(); return }
        var (p, trk) = along.pointAt(km)
        let toGo = along.totalKm - km
        let alt = min(37000.0, km * 400, toGo * 300)
        // Best fix: the watch's own GPS is "usable" (about 80 m), so a phone fix wins.
        var src = 0
        let phoneRecent = phoneFix.map { Date().timeIntervalSince($0.1) < 15 } ?? false
        if phoneRecent, let (fp, _) = phoneFix { p = fp; src = 1 } else if !watchHasGPS { src = 3 }
        st.merge(["sm": 0, "we": watchHasGPS ? 80 : -1, "pe": phoneRecent ? 14 : -1, "gp": 0,
                  "np": 1]) { $1 }
        st.merge(["pos": 1, "la": Int(p.lat * 100_000), "lo": Int(Geo.normLon(p.lon) * 100_000), "al": Int(alt / Geo.ftPerM),
                  "sp": km > 0 ? 2170 : 80, "hd": Int(trk * 10), "src": src, "ph": km <= 0 ? 0 : alt < 36000 ? (km < toGo ? 1 : 3) : 2,
                  "cab": Int(min(6400, alt * 0.18))]) { $1 }
        deliver(st)
        let minute = Int(m)
        if samples.last?.minute != minute {
            samples.append(TripSample(minute: minute, lat: p.lat, lon: p.lon, altFt: Int(alt), cabinFt: Int(min(6400, alt * 0.18)),
                                      source: PosSource(rawValue: src) ?? .watch, phase: km <= 0 ? .ground : .cruise,
                                      heartRate: 68 + minute % 7, spo2: minute % 9 == 0 ? 94 : 0))
        }
    }

    func send(_ message: [String: Any]) async -> Bool {
        try? await Task.sleep(nanoseconds: 150_000_000)
        switch message["t"] as? String {
        case "fx":
            if let la = message["la"] as? Int, let lo = message["lo"] as? Int {
                phoneFix = (LatLon(Double(la) / 100_000, Double(lo) / 100_000), Date())
            }
        case "p0":
            let ix = message["ix"] as? [String: Any] ?? [:]
            expectParts = message["n"] as? Int ?? 0
            packDate = ix["date"] as? String ?? ""
            zones = ix["nz"] as? Int ?? 0
            if let r = ix["route"] as? [String: Any] {
                origin = r["o"] as? String ?? origin
                dest = r["d"] as? String ?? dest
                let p = r["p"] as? [Int] ?? []
                route = stride(from: 0, to: p.count - 1, by: 2).map { LatLon(Double(p[$0]) / 1000, Double(p[$0 + 1]) / 1000) }
            }
            deliver(["t": "ak", "i": 0, "ok": 1, "m": ""])
        case "pp":
            try? await Task.sleep(nanoseconds: 400_000_000)
            deliver(["t": "ak", "i": message["i"] as? Int ?? 0, "ok": 1, "m": ""])
        default:
            break
        }
        return true
    }

    private func deliver(_ m: [String: Any]) {
        let cb = onMessage
        DispatchQueue.main.async { cb?(m) }
    }
}
