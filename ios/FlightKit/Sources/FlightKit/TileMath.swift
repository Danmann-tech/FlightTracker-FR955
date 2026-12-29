import Foundation

/// Web Mercator tile maths for the detailed maps (256 px tiles, zoom z has 2^z x 2^z tiles).
public enum TileMath {
    public struct Tile: Hashable, Sendable {
        public var airport: Bool, z: Int, x: Int, y: Int
        public init(airport: Bool, z: Int, x: Int, y: Int) { self.airport = airport; self.z = z; self.x = x; self.y = y }
    }

    public static func tileXY(_ p: LatLon, _ z: Int) -> (Double, Double) {
        let n = Double(1 << z)
        let lat = max(-85.05, min(85.05, p.lat)) * .pi / 180
        return ((Geo.normLon(p.lon) + 180) / 360 * n, (1 - asinh(tan(lat)) / .pi) / 2 * n)
    }

    public static func latLon(x: Double, y: Double, z: Int) -> LatLon {
        let n = Double(1 << z)
        return LatLon(atan(sinh(.pi * (1 - 2 * y / n))) * 180 / .pi, x / n * 360 - 180)
    }

    /// The route corridor's tiles at routeZooms and the airports' at airportZooms, no repeats.
    public static func tiles(route points: [LatLon], corridorKm: Double, airports: [LatLon],
                             routeZooms: ClosedRange<Int>, airportZooms: ClosedRange<Int>, airportKm: Double) -> [Tile] {
        var out: [Tile] = []
        let line = Geo.routeLine(points, stepKm: 50)
        for z in routeZooms { out += cover(line, km: corridorKm, z: z, airport: false) }
        for a in airports { for z in airportZooms { out += cover([a], km: airportKm, z: z, airport: true) } }
        var seen = Set<Tile>()
        return out.filter { seen.insert($0).inserted }
    }

    static func cover(_ line: [LatLon], km: Double, z: Int, airport: Bool) -> [Tile] {
        let n = 1 << z
        let tileKm = 40075.0 / Double(n)
        let near = NearRoute(line, maxKm: km + tileKm * 0.75)
        let un = Geo.unwrap(line)
        let pad = km / 111 + 1
        let lats = un.map(\.lat), lons = un.map(\.lon)
        let k = 1 / max(0.15, cos(min(80, max(abs(lats.min()! - pad), abs(lats.max()! + pad))) * .pi / 180))
        let yN = tileXY(LatLon(min(85, lats.max()! + pad), 0), z).1
        let yS = tileXY(LatLon(max(-85, lats.min()! - pad), 0), z).1
        let xW = Int(floor((lons.min()! - pad * k + 180) / 360 * Double(n)))
        let xE = Int(floor((lons.max()! + pad * k + 180) / 360 * Double(n)))
        var out: [Tile] = []
        for y in max(0, Int(yN))...min(n - 1, Int(yS)) {
            for xu in xW...xE {
                let c = latLon(x: Double(xu) + 0.5, y: Double(y) + 0.5, z: z)
                if near.test(c) { out.append(Tile(airport: airport, z: z, x: ((xu % n) + n) % n, y: y)) }
            }
        }
        return out
    }

    // MARK: sharp blocks

    /// A 1024 px block of Landsat imagery at zoom 12. It covers exactly one zoom-10 tile, so
    /// x and y are that tile's numbers.
    public struct Block: Hashable, Sendable {
        public var x: Int, y: Int
        /// Roughly how far along the route it is (blocks are listed in this order).
        public var alongKm: Double
    }

    public static let blockZoom = 10

    /// The blocks within `km` of the route, in flying order. Skips open sea, and blocks the
    /// airports' own zoom-12 tiles already cover.
    public static func sharpBlocks(route points: [LatLon], km: Double, land: LandMask?, airportTiles: [Tile]) -> [Block] {
        let line = Geo.routeLine(points, stepKm: 50)
        guard line.count >= 2 else { return [] }
        // Down from zoom 4, keeping tiles near the route: far fewer tests than scanning zoom 10.
        // (Long segments are exact here: NearRoute measures to the great circle between points.)
        let coarse = Geo.routeLine(points, stepKm: 500)
        var tiles = Set(cover(line, km: km, z: 4, airport: false))
        for z in 5...blockZoom {
            let near = NearRoute(coarse, maxKm: km + 40075.0 / Double(1 << z) * (z == blockZoom ? 0.4 : 0.75))
            var next = Set<Tile>()
            for t in tiles {
                for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    let c = Tile(airport: false, z: z, x: t.x * 2 + dx, y: t.y * 2 + dy)
                    if near.test(latLon(x: Double(c.x) + 0.5, y: Double(c.y) + 0.5, z: z)) { next.insert(c) }
                }
            }
            tiles = next
        }
        var covered: [Tile: Int] = [:]
        for t in airportTiles where t.z == 12 { covered[Tile(airport: false, z: blockZoom, x: t.x >> 2, y: t.y >> 2), default: 0] += 1 }
        let vecs = line.map(NearRoute.vec)
        let kmEach = Geo.lengthKm(line) / Double(line.count - 1)
        return tiles.compactMap { t -> Block? in
            if covered[t] == 16 { return nil }
            if let land, !land.nearLand(t) { return nil }
            let v = NearRoute.vec(latLon(x: Double(t.x) + 0.5, y: Double(t.y) + 0.5, z: blockZoom))
            var best = 0, dot = -2.0
            for (i, q) in vecs.enumerated() {
                let d = (v * q).sum()
                if d > dot { dot = d; best = i }
            }
            return Block(x: t.x, y: t.y, alongKm: Double(best) * kmEach)
        }
        .sorted { ($0.alongKm, $0.y, $0.x) < ($1.alongKm, $1.y, $1.x) }
    }

    /// NASA's map service address for a block, as one 1024 px image.
    public static func blockURL(x: Int, y: Int) -> URL {
        let half = 20037508.342789244, size = 2 * half / Double(1 << blockZoom)
        let bbox = [-half + Double(x) * size, half - Double(y + 1) * size, -half + Double(x + 1) * size, half - Double(y) * size]
            .map { String($0) }.joined(separator: ",")
        return URL(string: "https://gibs.earthdata.nasa.gov/wms/epsg3857/best/wms.cgi?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetMap"
            + "&LAYERS=Landsat_WELD_CorrectedReflectance_TrueColor_Global_Annual&STYLES=&FORMAT=image/jpeg&CRS=EPSG:3857"
            + "&TIME=2000-12-01&WIDTH=1024&HEIGHT=1024&BBOX=" + bbox)!
    }
}

/// Where there is land or coast, on a 0.25° grid (land.bin from ios/tools/make_world.py).
public struct LandMask: Sendable {
    private let bits: [UInt8]
    private static let rows = 720, cols = 1440

    public init?(data: Data) {
        guard data.count == Self.rows * Self.cols / 8 else { return nil }
        bits = [UInt8](data)
    }

    private func cell(_ r: Int, _ c: Int) -> Bool {
        let i = r * Self.cols + ((c % Self.cols) + Self.cols) % Self.cols
        return bits[i / 8] & (0x80 >> UInt8(i % 8)) != 0
    }

    /// Whether any part of the tile is on or close to land.
    public func nearLand(_ t: TileMath.Tile) -> Bool {
        let nw = TileMath.latLon(x: Double(t.x), y: Double(t.y), z: t.z)
        let se = TileMath.latLon(x: Double(t.x + 1), y: Double(t.y + 1), z: t.z)
        let r0 = max(0, Int((90 - nw.lat) * 4)), r1 = min(Self.rows - 1, Int((90 - se.lat) * 4 - 1e-9))
        let c0 = Int(floor((nw.lon + 180) * 4)), c1 = max(c0, Int(floor((se.lon + 180) * 4 - 1e-9)))
        for r in r0...max(r0, r1) { for c in c0...c1 where cell(r, c) { return true } }
        return false
    }
}
