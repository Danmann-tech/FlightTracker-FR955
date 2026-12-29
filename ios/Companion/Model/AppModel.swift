import CoreLocation
import FlightKit
import Foundation
import Observation
import SwiftUI

/// Progress of building, downloading and sending one trip's pack.
struct PackJob: Equatable {
    enum Step: Int { case build, download, send, confirm, done }
    var step: Step = .build
    var status = ""
    var error: String?
    var sentBytes = 0
    var totalBytes = 0
}

/// The best position available for the live map.
struct LivePosition: Equatable {
    var point: LatLon
    var trackDeg: Double
    var gsMps: Double
    var altFt: Double?
    var source: PosSource
    var accuracyM: Int?
    var updated: Date
}

@MainActor
@Observable
final class AppModel {
    let store = Store()
    let relay = Relay()
    private(set) var airports: AirportList?
    private(set) var link: WatchLink
    private(set) var linkState: LinkState = .noDevice
    private(set) var status: WatchStatus?
    /// Positions the watch reported during this flight (for the live map's flown track).
    private(set) var flown: [LatLon] = []
    /// Status reports this flight by position source (watch, phone, estimate), for the split bar.
    private(set) var sourceCounts: [PosSource: Int] = [:]
    var jobs: [UUID: PackJob] = [:]
    var lastImported: TripRecord?
    var banner: String?

    // Settings (UserDefaults; the token is in the Keychain).
    var repo: String { didSet { UserDefaults.standard.set(repo, forKey: "repo") } }
    var packURL: String { didSet { UserDefaults.standard.set(packURL, forKey: "packURL") } }
    var autoRelay: Bool { didSet { UserDefaults.standard.set(autoRelay, forKey: "autoRelay"); updateArming() } }
    var demoMode: Bool { didSet { UserDefaults.standard.set(demoMode, forKey: "demoMode") } }
    /// The published advisory zones the phone builds packs with (no token needed).
    var zonesURL: String { didSet { UserDefaults.standard.set(zonesURL, forKey: "zonesURL") } }
    /// Last downloaded zone list (kept for building offline) and when it was checked.
    var zoneList: ZoneList?
    var zonesChecked: Date? { didSet { UserDefaults.standard.set(zonesChecked, forKey: "zonesChecked") } }
    @ObservationIgnored var worldCache: WorldData?
    /// Detailed map downloads in progress: trip -> (done, total).
    var mapJobs: [UUID: (done: Int, total: Int)] = [:]
    /// Trips whose detailed map should be on the phone but isn't complete (kept across launches).
    @ObservationIgnored var mapsWanted: Set<UUID> = [] {
        didSet { UserDefaults.standard.set(mapsWanted.map(\.uuidString), forKey: "mapsWanted") }
    }
    @ObservationIgnored var mapTries: [UUID: Int] = [:]
    var mapNetwork = (connected: true, cheap: true)
    @ObservationIgnored var tileKeyCache: [String: [TileStore.Key]] = [:]
    /// Sharp blocks by route, worked out off the main thread (sharpBlocks(_:)).
    var blockCache: [String: [TileMath.Block]] = [:]
    @ObservationIgnored var blockJobs: [String: Task<[TileMath.Block], Never>] = [:]
    /// Counts deletions of map imagery, so screens showing sizes update.
    var tilesChanged = 0
    /// The map detail last chosen, used for new trips.
    var sharpMaps: Bool { didSet { UserDefaults.standard.set(sharpMaps, forKey: "sharpMaps") } }
    var mapsOnCellular: Bool {
        didSet {
            UserDefaults.standard.set(mapsOnCellular, forKey: "mapsOnCellular")
            if mapsOnCellular != oldValue { restartDetailMaps() }
        }
    }
    var autoDetailMaps: Bool { didSet { UserDefaults.standard.set(autoDetailMaps, forKey: "autoDetailMaps") } }
    var token: String {
        get { Keychain.get("token") ?? "" }
        set { Keychain.set(newValue, for: "token") }
    }
    var hasToken: Bool { Keychain.get("token") != nil }
    /// The user's own OpenAIP API key, for restricted areas in packs built on the phone.
    var openAIPKey: String {
        get { Keychain.get("openaip") ?? "" }
        set { Keychain.set(newValue, for: "openaip"); openAIPChanged.toggle() }
    }
    var openAIPChanged = false
    var openAIPChecked: Date? { didSet { UserDefaults.standard.set(openAIPChecked, forKey: "openaipChecked") } }
    @ObservationIgnored var openAIPCache: [[String: Any]]?

    private var assembler = TripAssembler()
    private var ackWaiter: (part: Int, cont: CheckedContinuation<(Bool, String)?, Never>)?
    private var timer: Timer?
    private var noOwnGPSSince: Date?
    private var lastHello = Date.distantPast
    private var started = false

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["autoRelay": true, "sendEvery": 5.0, "pauseWhenWatchGPS": true, "liveActivity": true])
        repo = d.string(forKey: "repo") ?? ""
        packURL = d.string(forKey: "packURL") ?? ""
        zonesURL = d.string(forKey: "zonesURL") ?? AppModel.defaultZonesURL
        zonesChecked = d.object(forKey: "zonesChecked") as? Date
        openAIPChecked = d.object(forKey: "openaipChecked") as? Date
        d.register(defaults: ["autoDetailMaps": true])
        mapsOnCellular = d.bool(forKey: "mapsOnCellular")
        mapsWanted = Set((d.stringArray(forKey: "mapsWanted") ?? []).compactMap(UUID.init(uuidString:)))
        autoDetailMaps = d.bool(forKey: "autoDetailMaps")
        sharpMaps = d.bool(forKey: "sharpMaps")
        autoRelay = d.bool(forKey: "autoRelay")
        #if canImport(ConnectIQ) && !targetEnvironment(simulator)
        let demo = d.bool(forKey: "demoMode")
        demoMode = demo
        link = demo ? SimulatedWatch() : ConnectIQLink()
        #else
        demoMode = true
        link = SimulatedWatch()
        #endif
        relay.sendEvery = d.double(forKey: "sendEvery")
        relay.pauseWhenWatchHasGPS = d.bool(forKey: "pauseWhenWatchGPS")
        relay.liveActivityOn = d.bool(forKey: "liveActivity")
        if let url = Bundle.main.url(forResource: "airports", withExtension: "json"), let data = try? Data(contentsOf: url) {
            airports = try? AirportList(json: data)
        }
    }

    var hasRealSDK: Bool {
        #if canImport(ConnectIQ) && !targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    var simulated: SimulatedWatch? { link as? SimulatedWatch }

    func start() {
        cleanUpDetailMaps()
        guard !started else { return }
        started = true
        link.onMessage = { [weak self] m in self?.received(m) }
        link.onStateChange = { [weak self] in self?.linkState = self?.link.state ?? .noDevice }
        link.start()
        linkState = link.state
        relay.send = { [weak self] m in await self?.link.send(m) ?? false }
        relay.onLocation = { [weak self] _ in self?.keepAlive() }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        if demoMode && store.trips.isEmpty { addDemoTrip() }
        resumeDetailMaps()
        savedZoneList()   // so the maps can show the zones
        updateArming()
        Task { await hello() }
    }

    func handleURL(_ url: URL) {
        _ = link.handleURL(url)
        linkState = link.state
    }

    /// Restarts the link after the demo-mode switch changes.
    func switchLink() {
        #if canImport(ConnectIQ) && !targetEnvironment(simulator)
        link = demoMode ? SimulatedWatch() : ConnectIQLink()
        started = false
        status = nil
        start()
        #endif
    }

    // MARK: periodic

    private func tick() {
        relay.tick()
        if Date().timeIntervalSince(lastHello) >= 30 { Task { await hello() } }
        if let s = status, Date().timeIntervalSince(s.received) > 90 { status = nil }
        updateArming()
        if let s = status, let t = store.current, let p = store.pack(for: t.id) {
            let a = RouteAlong(p.route)
            relay.kmToGo = Int(max(0, a.totalKm - a.alongKm(s.position)))
        }
    }

    /// In the background only location callbacks run: use them as the keep-alive.
    private func keepAlive() {
        if Date().timeIntervalSince(lastHello) >= 30 { Task { await hello() } }
    }

    private func hello() async {
        lastHello = Date()
        _ = await link.send(PhoneMessage.hello(relay: relay.isOn))
    }

    /// Auto relay is armed from 2 hours before departure until 2 hours after the expected landing.
    private func updateArming() {
        guard autoRelay, let t = store.current else { relay.disarm(); return }
        let minutes = (store.pack(for: t.id).map { ViewPlanner.minutes(atKm: Geo.lengthKm(Geo.routeLine($0.route))) }) ?? 120
        let from = t.departure.addingTimeInterval(-2 * 3600), to = t.departure.addingTimeInterval(minutes * 60 + 2 * 3600)
        if (from...to).contains(Date()) { relay.arm() } else { relay.disarm() }
        relay.routeLabel = t.route
    }

    // MARK: messages from the watch

    private func received(_ any: Any) {
        guard let m = WatchMessage.parse(any) else { return }
        switch m {
        case .status(let s):
            status = s
            relay.watchStatus(s)
            if s.tracking && s.hasPosition {
                if let last = flown.last, Geo.distanceKm(last, s.position) < 1 {} else { flown.append(s.position) }
                if flown.count > 3000 { flown.removeFirst(flown.count - 3000) }
            }
            if s.tracking { sourceCounts[s.source.isEstimate ? .deadReckoning : s.source, default: 0] += 1 }
            if !s.tracking { flown.removeAll(); sourceCounts.removeAll() }
            autoRelayCheck(s)
        case .ack(let part, let ok, let msg):
            if let w = ackWaiter, w.part == part {
                ackWaiter = nil
                w.cont.resume(returning: (ok, msg))
            }
        case .packRequest(let o, let d):
            if let t = store.trip(origin: o, dest: d) ?? store.current {
                Task { await sendPack(t) }
            } else {
                banner = "The watch asked for a pack, but there's no trip for \(o)–\(d)"
            }
        case .relayRequest(let on):
            if on { relay.start() } else { relay.stop() }
        case .tripChunk(let c):
            if let rec = assembler.add(c) { importTrip(rec) }
        }
    }

    /// The watch has had no fix of its own for 2 minutes while tracking: start the relay.
    private func autoRelayCheck(_ s: WatchStatus) {
        guard autoRelay, s.tracking, !relay.isOn else { noOwnGPSSince = nil; return }
        if s.watchHasOwnGPS { noOwnGPSSince = nil; return }
        if s.ownFixAgeS >= 120 { relay.start(automatic: true); return }
        if noOwnGPSSince == nil { noOwnGPSSince = Date() }
        if let t = noOwnGPSSince, Date().timeIntervalSince(t) >= 120 { relay.start(automatic: true) }
    }

    // MARK: trips from the watch

    private func importTrip(_ rec: TripRecord) {
        var r = rec
        if let t = store.trip(origin: r.header.origin, dest: r.header.dest) {
            r.seat = t.seat
            r.windowSide = t.windowSide
            if let p = store.pack(for: t.id) {
                r.passed = Passing.places(p.places, track: r.samples)
                r.plannedRoute = Geo.routeLine(p.route, stepKm: 25)
                r.countryNames = p.countries
            }
        }
        r.originName = airports?.find(r.header.origin)?.shortName ?? r.header.origin
        r.destName = airports?.find(r.header.dest)?.shortName ?? r.header.dest
        store.addPast(r)
        lastImported = r
        banner = "Trip \(r.header.origin) → \(r.header.dest) saved from the watch"
    }

    // MARK: packs

    func builder() -> PackBuilder { PackBuilder(repo: repo, token: token, packURL: packURL) }

    /// Build (on the phone, or on GitHub if the trip says so), then send to the watch.
    func buildAndSend(_ trip: PlannedTrip) async {
        if !usesGitHub(trip) {
            await buildOnPhone(trip)
            return
        }
        var job = PackJob()
        jobs[trip.id] = job
        do {
            let run = try await builder().runWorkflow(trip: trip) { [weak self] s in self?.setStatus(trip.id, s) }
            job.step = .download
            jobs[trip.id] = job
            let started = Date().addingTimeInterval(-Double(run.seconds))
            let (ix, parts, map) = try await builder().download(trip: trip, notBefore: started) { [weak self] s in self?.setStatus(trip.id, s) }
            try saveDownloaded(trip, ix, parts, map, run: run)
        } catch {
            jobs[trip.id]?.error = error.localizedDescription
            return
        }
        await sendPack(trip)
    }

    /// Download only (the pack was built elsewhere, e.g. from the GitHub app).
    func downloadOnly(_ trip: PlannedTrip) async {
        jobs[trip.id] = PackJob(step: .download)
        do {
            let (ix, parts, map) = try await builder().download(trip: trip, notBefore: nil) { [weak self] s in self?.setStatus(trip.id, s) }
            try saveDownloaded(trip, ix, parts, map, run: nil)
            jobs[trip.id]?.step = .send
            jobs[trip.id]?.status = "Saved on the phone"
        } catch {
            jobs[trip.id]?.error = error.localizedDescription
        }
    }

    func setStatus(_ id: UUID, _ s: String) { jobs[id]?.status = s }

    func saveDownloaded(_ trip: PlannedTrip, _ ix: Data, _ parts: [Data], _ map: Data?, run: PackBuilder.Run?,
                        onPhone: Bool = false, advisoriesNote: String? = nil, stale: Bool = false,
                        restricted: Int? = nil, leftOut: Int? = nil) throws {
        try store.savePack(index: ix, parts: parts, map: map, for: trip.id)
        guard let p = store.pack(for: trip.id) else { throw BuildError.download("The saved pack can't be read") }
        var t = store.trips.first { $0.id == trip.id } ?? trip
        t.pack = PackSummary(builtAt: Date(), runNumber: run?.number, buildSeconds: run?.seconds, dataDate: p.date,
                             sizeBytes: p.sizeBytes, parts: p.partData.count, zones: p.zoneIds.count, cities: p.cities.count,
                             landmarks: p.landmarks.count, countries: p.countries, mapBytes: map?.count ?? 0,
                             onPhone: onPhone ? true : nil, advisoriesNote: advisoriesNote, advisoriesStale: stale ? true : nil,
                             restrictedAreas: restricted, restrictedLeftOut: leftOut)
        store.upsert(t)
    }

    /// Sends the saved pack to the watch: the index, then each part, waiting for the watch to confirm each.
    func sendPack(_ trip: PlannedTrip) async {
        guard let pack = store.pack(for: trip.id) else {
            jobs[trip.id] = PackJob(step: .send, error: "No pack on the phone yet: build it first")
            return
        }
        var job = jobs[trip.id] ?? PackJob()
        job.step = .send
        job.error = nil
        job.totalBytes = pack.sizeBytes
        job.sentBytes = 0
        job.status = "Opening Flight Tracker on the watch"
        jobs[trip.id] = job
        guard linkState == .connected || demoMode else {
            jobs[trip.id]?.error = "Watch not connected. Check Bluetooth and Garmin Connect."
            return
        }
        _ = await link.openAppOnWatch()
        func kb(_ b: Int) -> String { String(format: "%.1f", Double(b) / 1024) }
        let n = pack.partData.count
        guard await link.send(PhoneMessage.packIndex(pack.indexObject(), parts: n)),
              let a0 = await waitAck(0), a0.0 else {
            jobs[trip.id]?.error = "The watch didn't accept the pack. Is Flight Tracker open on the watch?"
            return
        }
        var sent = pack.indexData.count
        for i in 0..<n {
            let size = pack.partData[i].count
            let progress = "\(kb(sent + size)) of \(kb(pack.sizeBytes)) KB"
            jobs[trip.id]?.status = "Part \(i + 1) of \(n) · \(kb(sent)) of \(kb(pack.sizeBytes)) KB"
            jobs[trip.id]?.sentBytes = sent
            guard await link.send(PhoneMessage.packPart(i + 1, pack.partObject(i), progress: progress)) else {
                jobs[trip.id]?.error = "Sending part \(i + 1) failed. The watch keeps its old pack."
                return
            }
            jobs[trip.id]?.step = .confirm
            guard let ack = await waitAck(i + 1) else {
                jobs[trip.id]?.error = "No answer from the watch for part \(i + 1). The watch keeps its old pack."
                return
            }
            guard ack.0 else { jobs[trip.id]?.error = "The watch said: \(ack.1)"; return }
            sent += size
            jobs[trip.id]?.step = .send
        }
        jobs[trip.id]?.sentBytes = pack.sizeBytes
        jobs[trip.id]?.step = .done
        jobs[trip.id]?.status = "On the watch"
        var t = store.trips.first { $0.id == trip.id } ?? trip
        t.sentToWatch = Date()
        t.packDateOnWatch = pack.date
        store.upsert(t)
    }

    private func waitAck(_ part: Int, timeout: Double = 30) async -> (Bool, String)? {
        await withCheckedContinuation { c in
            if let old = ackWaiter { old.cont.resume(returning: nil) }
            ackWaiter = (part, c)
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if let w = self.ackWaiter, w.part == part {
                    self.ackWaiter = nil
                    w.cont.resume(returning: nil)
                }
            }
        }
    }

    func cancelSend(_ trip: PlannedTrip) {
        Task { _ = await link.send(PhoneMessage.packCancel) }
        if let w = ackWaiter { ackWaiter = nil; w.cont.resume(returning: (false, "Cancelled")) }
    }

    // MARK: live map

    /// Best position: the phone's own GPS while relaying, otherwise the watch's report.
    var livePosition: LivePosition? {
        if relay.isOn, relay.hasFix, let l = relay.last {
            return LivePosition(point: LatLon(l.coordinate.latitude, l.coordinate.longitude),
                                trackDeg: l.course >= 0 ? l.course : status?.trackDeg ?? 0,
                                gsMps: l.speed >= 0 ? l.speed : status?.gsMps ?? 0,
                                altFt: l.verticalAccuracy > 0 ? l.altitude * Geo.ftPerM : nil, source: .phone,
                                accuracyM: Int(l.horizontalAccuracy), updated: l.timestamp)
        }
        guard let s = status, s.hasPosition else { return nil }
        return LivePosition(point: s.position, trackDeg: s.trackDeg, gsMps: s.gsMps, altFt: s.altM.map { $0 * Geo.ftPerM },
                            source: s.source, accuracyM: nil, updated: s.received)
    }

    // MARK: demo

    func addDemoTrip() {
        var cal = Calendar.current
        cal.timeZone = TimeZone(identifier: "Australia/Sydney")!
        let tomorrow = cal.date(byAdding: .day, value: 1, to: Date())!
        let dep = cal.date(bySettingHour: 7, minute: 30, second: 0, of: tomorrow)!
        let t = PlannedTrip(origin: "YSCB", dest: "YMML", departure: dep, seat: "23A", aircraft: "Airbus A220")
        store.upsert(t)
        let back = PlannedTrip(origin: "YMML", dest: "YSCB", departure: dep.addingTimeInterval(4 * 86400), seat: "12C",
                               aircraft: "Airbus A220")
        store.upsert(back)
        if store.past.isEmpty { store.addPast(DemoData.pastTrip(airports: airports)) }
    }

    private func demoBuild(_ trip: PlannedTrip) async {
        jobs[trip.id] = PackJob(step: .build, status: "Demo: using the bundled Canberra–Melbourne pack")
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        jobs[trip.id]?.step = .download
        guard let ix = DemoData.file("demo-index"), let part = DemoData.file("demo-part1") else { return }
        try? saveDownloaded(trip, ix, [part], DemoData.file("demo-map"), run: PackBuilder.Run(number: 14, seconds: 108))
    }
}
