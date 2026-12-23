import ActivityKit
import CoreLocation
import FlightKit
import Foundation
import Observation
import UIKit
import UserNotifications

/// The GPS relay: sends the iPhone's GPS to the watch every few seconds.
///
/// States: off → searching (GPS on, no usable fix yet) → relaying → paused
/// (the watch has its own GPS; the phone keeps its GPS on so it can take over
/// at once). "Armed" is auto relay waiting: low-power location only, which keeps
/// the app alive in the background so it can hear the watch say it has no GPS.
@MainActor
@Observable
final class Relay: NSObject, CLLocationManagerDelegate {
    enum Mode: Equatable { case off, armed, searching, relaying, paused }

    private(set) var mode: Mode = .off
    private(set) var last: CLLocation?
    private(set) var lastSent: Date?
    private(set) var fixesSent = 0
    private(set) var startedAt: Date?
    private(set) var startedAutomatically = false
    private(set) var batteryAtStart: Float?
    var authorization: CLAuthorizationStatus = .notDetermined

    var sendEvery: TimeInterval = 5
    var pauseWhenWatchHasGPS = true
    var liveActivityOn = true
    var routeLabel = ""
    var kmToGo: Int?

    /// Sends a message to the watch (set by AppModel).
    var send: (([String: Any]) async -> Bool)?
    /// Called on every location update (also used as a keep-alive in the background).
    var onLocation: ((CLLocation) -> Void)?

    private let lm = CLLocationManager()
    private var activity: Activity<RelayActivityAttributes>?
    private var lastActivityUpdate = Date.distantPast
    private var watchHasGPS = false

    override init() {
        super.init()
        lm.delegate = self
        lm.activityType = .airborne
        lm.pausesLocationUpdatesAutomatically = false
        authorization = lm.authorizationStatus
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    var isOn: Bool { mode != .off && mode != .armed }

    /// A usable fix in the last 10 s.
    var hasFix: Bool {
        guard let l = last else { return false }
        return Date().timeIntervalSince(l.timestamp) < 10 && l.horizontalAccuracy > 0 && l.horizontalAccuracy <= 2000
    }

    var batteryUsed: Int? {
        guard let b0 = batteryAtStart, UIDevice.current.batteryLevel >= 0 else { return nil }
        return max(0, Int(((b0 - UIDevice.current.batteryLevel) * 100).rounded()))
    }

    func requestPermission() {
        switch lm.authorizationStatus {
        case .notDetermined: lm.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: lm.requestAlwaysAuthorization()
        default: break
        }
    }

    // MARK: control

    func start(automatic: Bool = false) {
        guard !isOn else { return }
        requestPermission()
        startedAutomatically = automatic
        startedAt = Date()
        fixesSent = 0
        batteryAtStart = UIDevice.current.batteryLevel >= 0 ? UIDevice.current.batteryLevel : nil
        mode = .searching
        lm.desiredAccuracy = kCLLocationAccuracyBest
        lm.distanceFilter = kCLDistanceFilterNone
        enableBackground()
        lm.startUpdatingLocation()
        if automatic { notifyAutoStart() }
        startActivity()
    }

    func stop() {
        mode = .off
        lm.stopUpdatingLocation()
        Task { await endActivity() }
        Task { _ = await send?(PhoneMessage.hello(relay: false)) }
    }

    /// Auto relay waiting for the watch: coarse location only (little battery).
    func arm() {
        guard mode == .off else { return }
        requestPermission()
        mode = .armed
        lm.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        lm.distanceFilter = 1000
        enableBackground()
        lm.startUpdatingLocation()
    }

    func disarm() {
        if mode == .armed {
            mode = .off
            lm.stopUpdatingLocation()
        }
    }

    private func enableBackground() {
        // Only allowed with the location background mode, which the app has.
        lm.allowsBackgroundLocationUpdates = true
        lm.showsBackgroundLocationIndicator = true
    }

    /// The watch's latest status: pause while it has its own GPS.
    func watchStatus(_ s: WatchStatus) {
        watchHasGPS = s.watchHasOwnGPS
        guard isOn else { return }
        if pauseWhenWatchHasGPS && s.phoneMayPause {
            if mode != .paused { mode = .paused; updateActivity(force: true) }
        } else if mode == .paused {
            mode = hasFix ? .relaying : .searching
            updateActivity(force: true)
        }
    }

    // MARK: location

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in self.handle(loc) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let st = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = st
            if st == .authorizedWhenInUse && self.mode != .off { manager.requestAlwaysAuthorization() }
        }
    }

    private func handle(_ loc: CLLocation) {
        onLocation?(loc)
        guard isOn else { return }
        last = loc
        guard loc.horizontalAccuracy > 0, loc.horizontalAccuracy <= 2000 else { return }
        if mode == .searching { mode = .relaying; updateActivity(force: true) }
        guard mode == .relaying else { updateActivity(); return }
        if let t = lastSent, Date().timeIntervalSince(t) < sendEvery - 0.5 { updateActivity(); return }
        lastSent = Date()
        let msg = PhoneMessage.fix(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                                   altM: loc.verticalAccuracy > 0 ? loc.altitude : nil, vAccM: loc.verticalAccuracy,
                                   speedMps: loc.speed, courseDeg: loc.course, hAccM: loc.horizontalAccuracy,
                                   time: loc.timestamp)
        Task {
            if await send?(msg) == true { fixesSent += 1 }
        }
        updateActivity()
    }

    /// Called every few seconds by the app: notices when fixes stop.
    func tick() {
        guard mode == .relaying, let l = last else { return }
        if Date().timeIntervalSince(l.timestamp) > 30 { mode = .searching; updateActivity(force: true) }
    }

    // MARK: Live Activity and notification

    private func activityState() -> RelayActivityAttributes.ContentState {
        let acc = Int(last?.horizontalAccuracy ?? 0)
        switch mode {
        case .relaying:
            return .init(mode: .relaying, accuracyM: acc, lastSent: lastSent, kmToGo: kmToGo, detail: "\(fixesSent) fixes sent")
        case .paused:
            return .init(mode: .paused, accuracyM: acc, lastSent: lastSent, kmToGo: kmToGo, detail: "Watch has its own GPS")
        case .searching where fixesSent > 0:
            return .init(mode: .lost, accuracyM: acc, lastSent: lastSent, kmToGo: kmToGo, detail: "Hold the phone at the window")
        default:
            return .init(mode: fixesSent == 0 && startedAt.map { Date().timeIntervalSince($0) < 20 } == true ? .starting : .searching,
                         accuracyM: acc, lastSent: nil, kmToGo: kmToGo, detail: "Watch is using its route estimate")
        }
    }

    private func startActivity() {
        guard liveActivityOn, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        Task { await endActivity() }
        activity = try? Activity.request(attributes: RelayActivityAttributes(route: routeLabel),
                                         content: .init(state: activityState(), staleDate: nil))
    }

    private func updateActivity(force: Bool = false) {
        guard let a = activity, force || Date().timeIntervalSince(lastActivityUpdate) > 15 else { return }
        lastActivityUpdate = Date()
        let st = activityState()
        Task { await a.update(.init(state: st, staleDate: Date().addingTimeInterval(60))) }
    }

    private func endActivity() async {
        await activity?.end(nil, dismissalPolicy: .immediate)
        activity = nil
    }

    private func notifyAutoStart() {
        let c = UNUserNotificationCenter.current()
        c.requestAuthorization(options: [.alert]) { ok, _ in
            guard ok else { return }
            let n = UNMutableNotificationContent()
            n.title = "Watch has no GPS"
            n.body = "Phone GPS relay started. Hold your phone against the window."
            c.add(UNNotificationRequest(identifier: "autorelay", content: n, trigger: nil))
        }
    }
}
