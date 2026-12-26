import Foundation
import Network
import UIKit

/// Downloads map tiles with an iOS background session: iOS itself fetches them, so they keep
/// coming while the app is suspended or the phone is locked. Every tile is handed over at the
/// start, because a suspended app can't add more. (Swiping the app away in the app switcher
/// does cancel them; AppModel.resumeDetailMaps() picks up from there at the next launch.)
final class TileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = TileDownloader()
    static let sessionID = "com.danmanntech.flighttracker.tiles"

    /// Trip and number of tiles still to come (0 = all finished or failed). Main thread.
    var onProgress: (@MainActor (UUID, Int) -> Void)?
    /// Called when the network changes: (connected, on Wi-Fi or similar). Main thread.
    var onNetwork: (@MainActor (Bool, Bool) -> Void)?
    /// From the app delegate: tells iOS we've handled the events it woke the app for.
    var backgroundCompletion: (() -> Void)?

    private let lock = NSLock()
    private var pending: [UUID: Set<String>] = [:]
    private var lastNotified = Date.distantPast
    private let work = DispatchQueue(label: "tiles.enqueue")
    private let monitor = NWPathMonitor()
    private var session: URLSession!

    private override init() {
        super.init()
        let cfg = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        cfg.isDiscretionary = false            // start now, not when iOS finds it convenient
        cfg.sessionSendsLaunchEvents = true
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.httpAdditionalHeaders = ["User-Agent": "FlightTracker-iOS"]
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: q)
        monitor.pathUpdateHandler = { [weak self] p in
            let ok = p.status == .satisfied, cheap = !p.isExpensive
            Task { @MainActor [weak self] in self?.onNetwork?(ok, cheap) }
        }
        monitor.start(queue: work)
    }

    /// Hands the tiles to iOS, skipping any it is already fetching for this trip.
    @MainActor
    func enqueue(_ keys: [TileStore.Key], trip: UUID, cellular: Bool) {
        // Time to finish handing over the list if the user leaves the app right away.
        var bg = UIBackgroundTaskIdentifier.invalid
        let end = { @MainActor in
            if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid }
        }
        bg = UIApplication.shared.beginBackgroundTask(withName: "Map tiles") { MainActor.assumeIsolated { end() } }
        session.getAllTasks { [self] tasks in
            work.async { [self] in
                // Includes tiles that finished while the app was closed and are about to be delivered.
                let active = Set(tasks.filter { $0.state != .canceling }
                    .compactMap { Self.parse($0.taskDescription) }.filter { $0.0 == trip }.map(\.1))
                    .subtracting(keys.filter { TileStore.shared.has($0) }.map(\.path))
                let new = keys.filter { !active.contains($0.path) && !TileStore.shared.has($0) }
                // All of them count as pending before the first can finish.
                lock.withLock { pending[trip, default: []].formUnion(active.union(new.map(\.path))) }
                for k in new {
                    var r = URLRequest(url: TileStore.url(k))
                    r.allowsCellularAccess = cellular
                    r.allowsExpensiveNetworkAccess = cellular
                    let t = session.downloadTask(with: r)
                    t.taskDescription = "\(trip.uuidString)|\(k.path)"
                    t.resume()
                }
                notify(trip, force: true)
                Task { @MainActor in end() }
            }
        }
    }

    /// Stops a trip's downloads; tiles already on the phone stay.
    func cancel(trip: UUID, then: (@MainActor () -> Void)? = nil) {
        session.getAllTasks { [self] tasks in
            work.async { [self] in
                lock.withLock { pending[trip] = nil }
                for t in tasks where Self.parse(t.taskDescription)?.0 == trip { t.cancel() }
                if let then { Task { @MainActor in then() } }
            }
        }
    }

    static func parse(_ s: String?) -> (UUID, String)? {
        guard let p = s?.split(separator: "|", maxSplits: 1), p.count == 2, let id = UUID(uuidString: String(p[0])) else { return nil }
        return (id, String(p[1]))
    }

    private func notify(_ trip: UUID, force: Bool = false) {
        let left: Int? = lock.withLock {
            guard let n = pending[trip]?.count else { return nil }
            if n == 0 { pending[trip] = nil } else if !force && Date().timeIntervalSince(lastNotified) < 0.3 { return nil }
            lastNotified = Date()
            return n
        }
        if let left { Task { @MainActor in onProgress?(trip, left) } }
    }

    // MARK: URLSession

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        guard let (_, path) = Self.parse(t.taskDescription), let r = t.response as? HTTPURLResponse, r.statusCode == 200,
              r.mimeType?.hasPrefix("image/") == true else { return }
        try? TileStore.shared.adopt(file, path: path)
    }

    /// After every task, finished or failed; failed tiles are simply still missing.
    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard let (trip, path) = Self.parse(t.taskDescription) else { return }
        // Cancelled tasks (stopped, or being replaced) must not count as finished.
        if (error as? URLError)?.code == .cancelled { return }
        lock.withLock { _ = pending[trip]?.remove(path) }
        notify(trip)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) {
        DispatchQueue.main.async { [self] in
            backgroundCompletion?()
            backgroundCompletion = nil
        }
    }
}

/// iOS relaunches the app in the background when the tile downloads finish.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ app: UIApplication, handleEventsForBackgroundURLSession id: String, completionHandler: @escaping () -> Void) {
        guard id == TileDownloader.sessionID else { completionHandler(); return }
        TileDownloader.shared.backgroundCompletion = completionHandler
    }
}
