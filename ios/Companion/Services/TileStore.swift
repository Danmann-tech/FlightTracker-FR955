import FlightKit
import Foundation
import ImageIO
import Observation
import UIKit

/// Detailed map imagery for a trip, downloaded from NASA GIBS before the flight and kept on
/// the phone for flight mode: Blue Marble along the route (about 500 m per pixel, zoom 4–8) and
/// Landsat around the two airports (about 40 m per pixel, zoom 9–12). Web Mercator tiles,
/// 256 px, shared between trips (a return flight reuses them).
///
/// "Sharp" trips add Landsat along the whole route, as 1024 px blocks (TileMath.Block): one
/// file per zoom-10 tile, shrunk when it's read for the zoomed-out views.
final class TileStore: @unchecked Sendable {
    enum Layer: String, CaseIterable { case route = "bm", airport = "ls", sharp = "sh" }

    struct Key: Hashable, Sendable {
        var layer: Layer, z: Int, x: Int, y: Int
        var path: String { "\(layer.rawValue)/\(z)/\(x)/\(y).jpg" }
    }

    static let shared = TileStore()
    static let routeZooms = 4...8
    static let airportZooms = 9...12
    static let airportKm = 100.0   // covers most of the climb and descent
    static let sharpKm = 100.0
    /// Average block size, and seconds per block on good Wi-Fi (measured on four routes).
    static let sharpMB = 0.17, sharpSeconds = 0.45
    static let land = Bundle.main.url(forResource: "land", withExtension: "bin")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(LandMask.init(data:))
    static let credit = "Imagery: NASA GIBS"

    let dir: URL
    private let cache = NSCache<NSString, UIImage>()
    private let blockCache = NSCache<NSString, UIImage>()
    private var loading = Set<String>()
    private let loader = DispatchQueue(label: "tiles.blocks", qos: .userInitiated)
    private var present: [String: Int] = [:]      // path: bytes
    private let lock = NSLock()

    private init() {
        dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FlightTracker/tiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        cache.countLimit = 300
        blockCache.totalCostLimit = 200 << 20
        // Paths relative to the folder. (Full URLs can come back as /private/var/... on a
        // phone while `dir` is /var/..., so trimming the prefix off them isn't safe.)
        if let e = FileManager.default.enumerator(atPath: dir.path) {
            for case let p as String in e where p.hasSuffix(".jpg") { present[p] = (e.fileAttributes?[.size] as? NSNumber)?.intValue ?? 0 }
        }
    }

    var isEmpty: Bool { lock.lock(); defer { lock.unlock() }; return present.isEmpty }

    func has(_ k: Key) -> Bool { lock.lock(); defer { lock.unlock() }; return present[k.path] != nil }

    func image(_ k: Key) -> UIImage? {
        if let i = cache.object(forKey: k.path as NSString) { return i }
        guard has(k), let i = UIImage(contentsOfFile: dir.appendingPathComponent(k.path).path) else { return nil }
        cache.setObject(i, forKey: k.path as NSString)
        return i
    }

    /// Whether there is a sharp block over this tile (zoom 10 or more).
    func hasBlock(z: Int, x: Int, y: Int) -> Bool {
        z >= TileMath.blockZoom && has(Key(layer: .sharp, z: TileMath.blockZoom, x: x >> (z - TileMath.blockZoom), y: y >> (z - TileMath.blockZoom)))
    }

    /// The part of a sharp block that covers a tile of zoom 10–12. Blocks are read off the main
    /// thread: until the right size is ready this returns a smaller one, or nil, and
    /// BlockTick tells the map to draw again.
    func blockPiece(z: Int, x: Int, y: Int) -> CGImage? {
        guard hasBlock(z: z, x: x, y: y) else { return nil }
        let d = 1 << (z - TileMath.blockZoom)
        let k = Key(layer: .sharp, z: TileMath.blockZoom, x: x / d, y: y / d)
        var best: UIImage?
        for px in [256 * d, 512, 256, 1024] {
            if let i = blockCache.object(forKey: "\(k.path)@\(px)" as NSString) { best = i; break }
        }
        if best?.cgImage?.width ?? 0 < 256 * d { loadBlock(k, px: 256 * d) }
        guard let cg = best?.cgImage else { return nil }
        let w = Double(cg.width) / Double(d)
        return cg.cropping(to: CGRect(x: Double(x % d) * w, y: Double(y % d) * w, width: w, height: w).integral)
    }

    private func loadBlock(_ k: Key, px: Int) {
        let id = "\(k.path)@\(px)"
        guard lock.withLock({ loading.insert(id).inserted }) else { return }
        loader.async { [self] in
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: px,
                                         kCGImageSourceShouldCacheImmediately: true]
            if let src = CGImageSourceCreateWithURL(dir.appendingPathComponent(k.path) as CFURL, nil),
               let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                blockCache.setObject(UIImage(cgImage: cg), forKey: id as NSString, cost: cg.bytesPerRow * cg.height)
                lock.withLock { _ = loading.remove(id) }
                Task { @MainActor in BlockTick.shared.bump() }
            }
            // An unreadable file stays in `loading`, so it isn't tried on every redraw.
        }
    }

    /// Moves a downloaded file into place; `path` is a Key's path.
    func adopt(_ file: URL, path: String) throws {
        let url = dir.appendingPathComponent(path)
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: url)
        try fm.moveItem(at: file, to: url)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        lock.withLock { present[path] = size }
    }

    func delete(_ keys: [Key]) {
        for k in keys {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(k.path))
            cache.removeObject(forKey: k.path as NSString)
            for px in [256, 512, 1024] { blockCache.removeObject(forKey: "\(k.path)@\(px)" as NSString) }
            lock.withLock { present[k.path] = nil }
        }
    }

    /// Deletes every tile that isn't in `keep`: leftovers from deleted trips and stopped downloads.
    func prune(keep: Set<String>) {
        for p in lock.withLock({ present.keys.filter { !keep.contains($0) } }) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(p))
            lock.withLock { present[p] = nil }
        }
    }

    func bytes(_ keys: [Key]) -> Int {
        lock.withLock { keys.reduce(0) { $0 + (present[$1.path] ?? 0) } }
    }

    static func url(_ k: Key) -> URL {
        let base = "https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/"
        switch k.layer {
        case .route: return URL(string: base + "BlueMarble_NextGeneration/default/default/GoogleMapsCompatible_Level8/\(k.z)/\(k.y)/\(k.x).jpeg")!
        case .sharp: return TileMath.blockURL(x: k.x, y: k.y)
        case .airport: return URL(string: base + "Landsat_WELD_CorrectedReflectance_TrueColor_Global_Annual/default/2000-12-01/GoogleMapsCompatible_Level12/\(k.z)/\(k.y)/\(k.x).jpeg")!
        }
    }

    static func tileXY(_ p: LatLon, _ z: Int) -> (Double, Double) { TileMath.tileXY(p, z) }
    static func latLon(x: Double, y: Double, z: Int) -> LatLon { TileMath.latLon(x: x, y: y, z: z) }

    /// The standard map: the route corridor at zoom 4–8, the airports at zoom 9–12. (Landsat has
    /// no imagery over open sea, so those airport tiles are left out and Blue Marble shows.)
    static func tiles(route points: [LatLon], corridorKm: Double, airports: [LatLon]) -> [Key] {
        TileMath.tiles(route: points, corridorKm: corridorKm, airports: airports,
                       routeZooms: routeZooms, airportZooms: airportZooms, airportKm: airportKm)
            .filter { !$0.airport || land?.nearLand($0) ?? true }
            .map { Key(layer: $0.airport ? .airport : .route, z: $0.z, x: $0.x, y: $0.y) }
    }
}

/// Changes when a sharp block has been read, so the map draws again (at most 10 times a second).
@MainActor @Observable
final class BlockTick {
    static let shared = BlockTick()
    private(set) var count = 0
    @ObservationIgnored private var waiting = false

    func bump() {
        guard !waiting else { return }
        waiting = true
        Task { try? await Task.sleep(for: .milliseconds(100)); waiting = false; count += 1 }
    }
}
