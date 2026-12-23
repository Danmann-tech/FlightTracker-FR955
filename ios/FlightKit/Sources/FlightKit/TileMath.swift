import Foundation

/// Web Mercator tile maths for the detailed maps (256 px tiles, zoom z has 2^z x 2^z tiles).
public enum TileMath {
    public struct Tile: Hashable, Sendable {
        public var airport: Bool, z: Int, x: Int, y: Int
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
}
