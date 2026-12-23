import FlightKit
import Foundation
import UIKit

/// Detailed map imagery for a trip, downloaded from NASA GIBS before the flight and kept on
/// the phone for flight mode: Blue Marble along the route (about 500 m per pixel, zoom 4–8) and
/// Landsat around the two airports (about 30 m per pixel, zoom 9–12). Web Mercator tiles,
/// 256 px, shared between trips (a return flight reuses them).
final class TileStore: @unchecked Sendable {
    enum Layer: String, CaseIterable { case route = "bm", airport = "ls" }

    struct Key: Hashable, Sendable {
        var layer: Layer, z: Int, x: Int, y: Int
        var path: String { "\(layer.rawValue)/\(z)/\(x)/\(y).jpg" }
    }

    static let shared = TileStore()
    static let routeZooms = 4...8
    static let airportZooms = 9...12
    static let airportKm = 100.0   // covers most of the climb and descent
    static let credit = "Imagery: NASA GIBS"

    let dir: URL
    private let cache = NSCache<NSString, UIImage>()
    private var present = Set<String>()
    private let lock = NSLock()

    private init() {
        dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FlightTracker/tiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        cache.countLimit = 300
        if let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) {
            for case let u as URL in e where u.pathExtension == "jpg" {
                present.insert(String(u.path.dropFirst(dir.path.count + 1)))
            }
        }
    }

    var isEmpty: Bool { lock.lock(); defer { lock.unlock() }; return present.isEmpty }

    func has(_ k: Key) -> Bool { lock.lock(); defer { lock.unlock() }; return present.contains(k.path) }

    func image(_ k: Key) -> UIImage? {
        if let i = cache.object(forKey: k.path as NSString) { return i }
        guard has(k), let i = UIImage(contentsOfFile: dir.appendingPathComponent(k.path).path) else { return nil }
        cache.setObject(i, forKey: k.path as NSString)
        return i
    }

    func save(_ data: Data, _ k: Key) throws {
        let url = dir.appendingPathComponent(k.path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        lock.lock(); present.insert(k.path); lock.unlock()
    }

    func delete(_ keys: [Key]) {
        for k in keys {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(k.path))
            cache.removeObject(forKey: k.path as NSString)
            lock.lock(); present.remove(k.path); lock.unlock()
        }
    }

    func bytes(_ keys: [Key]) -> Int {
        keys.reduce(0) { $0 + ((try? dir.appendingPathComponent($1.path).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    static func url(_ k: Key) -> URL {
        let base = "https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/"
        switch k.layer {
        case .route: return URL(string: base + "BlueMarble_NextGeneration/default/default/GoogleMapsCompatible_Level8/\(k.z)/\(k.y)/\(k.x).jpeg")!
        case .airport: return URL(string: base + "Landsat_WELD_CorrectedReflectance_TrueColor_Global_Annual/default/2000-12-01/GoogleMapsCompatible_Level12/\(k.z)/\(k.y)/\(k.x).jpeg")!
        }
    }

    static func tileXY(_ p: LatLon, _ z: Int) -> (Double, Double) { TileMath.tileXY(p, z) }
    static func latLon(x: Double, y: Double, z: Int) -> LatLon { TileMath.latLon(x: x, y: y, z: z) }

    /// Every tile a trip needs: the route corridor at zoom 4–8, the airports at zoom 9–12.
    static func tiles(route points: [LatLon], corridorKm: Double, airports: [LatLon]) -> [Key] {
        TileMath.tiles(route: points, corridorKm: corridorKm, airports: airports,
                       routeZooms: routeZooms, airportZooms: airportZooms, airportKm: airportKm)
            .map { Key(layer: $0.airport ? .airport : .route, z: $0.z, x: $0.x, y: $0.y) }
    }
}

/// Downloads a trip's tiles one at a time (politely, skipping ones already on the phone).
@MainActor
final class TileDownload {
    var done = 0, total = 0
    var failed = 0
    private(set) var running = false
    private var cancelled = false

    func run(_ keys: [TileStore.Key], cellular: Bool, progress: @escaping @MainActor (Int, Int) -> Void) async -> Bool {
        running = true; cancelled = false; done = 0; failed = 0
        let todo = keys.filter { !TileStore.shared.has($0) }
        total = todo.count
        let cfg = URLSessionConfiguration.default
        cfg.allowsExpensiveNetworkAccess = cellular
        cfg.allowsCellularAccess = cellular
        cfg.timeoutIntervalForRequest = 30
        cfg.httpAdditionalHeaders = ["User-Agent": "FlightTracker-iOS"]
        let session = URLSession(configuration: cfg)
        for k in todo {
            if cancelled { break }
            do {
                let (data, resp) = try await session.data(from: TileStore.url(k))
                if (resp as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty { try TileStore.shared.save(data, k) } else { failed += 1 }
            } catch {
                failed += 1
                if (error as? URLError)?.code == .notConnectedToInternet || (error as? URLError)?.networkUnavailableReason != nil { break }
            }
            done += 1
            progress(done, total)
        }
        running = false
        return !cancelled && done == total && failed * 20 < max(1, total)
    }

    func cancel() { cancelled = true }
}
