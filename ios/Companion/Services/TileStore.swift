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
        // Paths relative to the folder. (Full URLs can come back as /private/var/... on a
        // phone while `dir` is /var/..., so trimming the prefix off them isn't safe.)
        if let e = FileManager.default.enumerator(atPath: dir.path) {
            for case let p as String in e where p.hasSuffix(".jpg") { present.insert(p) }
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

    /// Moves a downloaded file into place; `path` is a Key's path.
    func adopt(_ file: URL, path: String) throws {
        let url = dir.appendingPathComponent(path)
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: url)
        try fm.moveItem(at: file, to: url)
        lock.lock(); present.insert(path); lock.unlock()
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
