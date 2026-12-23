import Foundation
import simd

/// Makes a trip pack on the phone from the built-in world data and the published zone list,
/// in the same format as the Python builder (tools/zonepack): an index plus parts of at most
/// 8 KB, and an offline map. Same rules and defaults; see docs/phone-protocol.md.
public struct PackMaker: Sendable {
    public struct Options: Sendable {
        public var corridorKm = 300.0      // zones within half of this of the route
        public var placesKm = 500.0
        public var maxCities = 250, maxLandmarks = 200, maxRiverPoints = 150
        public var mapKm = 400.0
        public var partBytes = 8000
        /// Time-zone stretches shorter than this are ignored. The grid's 28 km cells make small
        /// islands near the route (Auckland Islands, Macquarie Island) look bigger than they are;
        /// the Python builder samples exact points and uses 40 km.
        public var tzMinKm = 80.0
        /// Zone entries plus the route must stay within this (the Python builder's 30 KB budget).
        public var zoneBudget = 30_000
        public init() {}
    }

    public struct Result: Sendable {
        public var index: Data
        public var parts: [Data]
        public var map: Data
        public var zoneCount: Int, cities: Int, landmarks: Int
        /// Restricted areas near the route left out to keep within the budget.
        public var droppedAreas = 0
        public var restrictedAreas = 0
        public var countries: [String]
        public var seconds: Double
    }

    public let world: WorldData
    public var options = Options()

    public init(world: WorldData, options: Options = Options()) { self.world = world; self.options = options }

    static let partOverhead = #"{"v":1,"part":999,"zones":[]}"#.utf8.count
    static let placesOverhead = #"{"v":1,"part":999,"zones":[],"places":[]}"#.utf8.count

    /// points: origin, any waypoints, destination. date: the flight date (time zones, daylight saving).
    /// restricted: extra zone entries (OpenAIP R/D/P areas), kept within the size budget nearest first.
    public func make(origin: String, dest: String, points: [LatLon], date: Date, zones: ZoneList?,
                     restricted: [[String: Any]] = [], built: Date = Date()) throws -> Result {
        let t0 = Date()
        guard points.count >= 2 else { throw PackError.invalid("route needs two points") }
        // Route stored in the pack: 100 km steps, longitudes unwrapped, 1/1000 degree.
        let packRoute = Geo.unwrap(Geo.routeLine(points, stepKm: 100))
        let routeE3 = Self.encodeRing(packRoute)
        let routeQ = stride(from: 0, to: routeE3.count - 1, by: 2).map { LatLon(Double(routeE3[$0]) / 1000, Double(routeE3[$0 + 1]) / 1000) }

        // Cities and landmarks near the route.
        let near = NearRoute(Geo.routeLine(points, stepKm: 100), maxKm: options.placesKm)
        func pick(_ group: Int, _ limit: Int) -> [WorldData.Candidate] {
            Array(world.candidates.filter { $0.group == group && near.test($0.point) }.sorted { $0.rank < $1.rank }.prefix(limit))
        }
        let cities = pick(0, options.maxCities)
        let marks = pick(1, options.maxLandmarks) + pick(2, options.maxRiverPoints)
        let placeRows: [[Any]] = (cities + marks).map { [$0.name, $0.kind, $0.latE3, $0.lonE3, $0.extra] }

        // Countries and time zones along the pack's own route points (the watch measures km on them).
        let noon = Self.noonUTC(date)
        let border = Self.segments(Self.samples(routeQ, stepKm: 10).map { ($0.0, world.country(at: $0.1)) }, minKm: 40)
        let tz = Self.segments(Self.samples(routeQ, stepKm: 25).map { ($0.0, world.utcOffsetMinutes(at: $0.1, on: noon)) }, minKm: options.tzMinKm)
        let dtz = world.utcOffsetMinutes(at: routeQ.last!, on: noon)

        // Zones from the published list that come within the corridor.
        let corridor = NearRoute(Geo.routeLine(points, stepKm: 50), maxKm: options.corridorKm / 2)
        let advisory = (zones?.entries ?? []).compactMap { pickZone($0, corridor: corridor, frame: packRoute)?.0 }
        let nearAreas = restricted.compactMap { pickZone($0, corridor: corridor, frame: packRoute) }.sorted { $0.1 < $1.1 }
        let (areas, dropped) = fitBudget(advisory: advisory, areas: nearAreas.map { $0.0 }, routeBytes: (try? Self.json(routeE3).count) ?? 0)
        let zoneEntries = advisory + areas

        var index: [String: Any] = [
            "v": 1, "date": zones?.date ?? "none",
            "route": ["o": origin.uppercased(), "d": dest.uppercased(), "p": routeE3],
            "built": Self.iso(built),
            "src": (zones?.sources ?? []) + (restricted.isEmpty ? [] : [OpenAIP.attribution]) + ["Places and countries: Natural Earth, public domain",
                                             "Time zones: timezone-boundary-builder, ODbL, (c) OpenStreetMap contributors",
                                             "Built on the phone"],
            "border": border.map { [$0.0, $0.1] }, "tz": tz.map { [$0.0, $0.1] }, "dtz": dtz,
            "map": "pack-map.json",
        ]
        let zchunks = try Self.chunk(zoneEntries, options.partBytes, Self.partOverhead, "zone")
        let pchunks = try Self.chunk(placeRows, options.partBytes, Self.placesOverhead, "place")
        var parts: [Data] = []
        var names: [String] = []
        for c in zchunks { parts.append(try Self.json(["v": 1, "part": parts.count + 1, "zones": c])); names.append("pack-\(parts.count).json") }
        for c in pchunks { parts.append(try Self.json(["v": 1, "part": parts.count + 1, "zones": [], "places": c])); names.append("pack-\(parts.count).json") }
        index["nz"] = zoneEntries.count
        index["np"] = placeRows.count
        index["parts"] = names

        let map = try Self.json(cutMap(points: points))
        return Result(index: try Self.json(index), parts: parts, map: map, zoneCount: zoneEntries.count,
                      cities: cities.count, landmarks: marks.count, droppedAreas: dropped, restrictedAreas: areas.count,
                      countries: border.map { $0.1 }.filter { !$0.isEmpty }, seconds: Date().timeIntervalSince(t0))
    }

    // MARK: zones

    /// The entry with its longitudes moved next to the route, or nil if it isn't near the corridor.
    func pickZone(_ e: [String: Any], corridor: NearRoute, frame: [LatLon]) -> ([String: Any], Double)? {
        guard let p = (e["p"] as? [Any])?.compactMap({ ($0 as? NSNumber)?.intValue }), p.count >= 6 else { return nil }
        var ring = stride(from: 0, to: p.count - 1, by: 2).map { LatLon(Double(p[$0]) / 1000, Double(p[$0 + 1]) / 1000) }
        // Quick reject: nowhere near the route's latitudes.
        guard ring.contains(where: { $0.lat >= corridor.latLo - 5 && $0.lat <= corridor.latHi + 5 }) else { return nil }
        // Into the route's longitude frame: shift by whole turns towards the nearest route point.
        let first = ring[0]
        let ref = frame.min { Geo.distanceKm($0, first) < Geo.distanceKm($1, first) }!.lon
        let shifted = Geo.nearLon(first.lon, ref) - first.lon
        ring = Geo.unwrap(ring.map { LatLon($0.lat, $0.lon + shifted) })
        let dense = Self.densify(ring, stepKm: 50)
        let inside = frame.contains { Geo.inside($0, ring: ring) }
        guard inside || dense.contains(where: { corridor.test($0) }) else { return nil }
        let dist = inside ? 0 : dense.map { q in frame.map { Geo.distanceKm($0, q) }.min() ?? 1e9 }.min() ?? 1e9
        var out = e
        out["p"] = Self.encodeRing(ring)
        // Keep every entry within one part (it already is, unless a list zone is huge).
        var tol = 2.0
        while (try? Self.json(out))?.count ?? 0 > options.partBytes - Self.partOverhead - 10, tol < 200 {
            out["p"] = Self.encodeRing(Self.simplify(ring, tolKm: tol)); tol *= 1.5
        }
        return (out, dist)
    }

    /// Restricted areas within the budget: simplify them more and more, then leave out the
    /// furthest from the route. Advisory zones are always kept. Returns (kept, left out).
    func fitBudget(advisory: [[String: Any]], areas: [[String: Any]], routeBytes: Int) -> ([[String: Any]], Int) {
        func size(_ es: [[String: Any]]) -> Int { es.reduce(0) { $0 + ((try? Self.json($1).count) ?? 0) + 1 } }
        let room = options.zoneBudget - routeBytes - size(advisory) - 400
        var kept = areas
        for tol in [0.0, 1.0, 2.0, 4.0, 8.0] {
            if tol > 0 {
                kept = areas.map { e in
                    var o = e
                    let p = (e["p"] as? [Int]) ?? []
                    let ring = stride(from: 0, to: p.count - 1, by: 2).map { LatLon(Double(p[$0]) / 1000, Double(p[$0 + 1]) / 1000) }
                    let r = Self.simplify(ring, tolKm: tol)
                    if r.count >= 3 { o["p"] = Self.encodeRing(r) }
                    return o
                }
            }
            if size(kept) <= room { return (kept, 0) }
        }
        // Still too big at 8 km: nearest first until the budget is used.
        var out: [[String: Any]] = []
        var used = 0
        for e in kept {
            let b = ((try? Self.json(e).count) ?? 0) + 1
            if used + b > room { break }
            out.append(e); used += b
        }
        return (out, kept.count - out.count)
    }

    // MARK: map

    /// Base-map features near the route, from the world map, longitudes in the route's frame.
    func cutMap(points: [LatLon]) -> [String: Any] {
        let route = Geo.unwrap(Geo.routeLine(points, stepKm: 50))
        let near = CellMask(route: route, maxKm: options.mapKm, cellDeg: 1.0)
        let padLat = options.mapKm / 111 + 0.5
        let lats = route.map(\.lat), lons = route.map(\.lon)
        let south = lats.min()! - padLat, north = lats.max()! + padLat
        let maxK = 1 / max(0.15, cos(min(abs(south), abs(north), 80) * .pi / 180))
        let west = lons.min()! - padLat * maxK, east = lons.max()! + padLat * maxK
        func layer(_ items: [[LatLon]]) -> [[Int]] {
            var out: [[Int]] = []
            for f in items where !f.isEmpty {
                var bS = 90.0, bN = -90.0, bW = 360.0, bE = -360.0
                for q in f { bS = min(bS, q.lat); bN = max(bN, q.lat); bW = min(bW, q.lon); bE = max(bE, q.lon) }
                guard bN >= south, bS <= north else { continue }
                for shift in [-360.0, 0, 360] where bE + shift >= west && bW + shift <= east {
                    let g = f.map { LatLon($0.lat, $0.lon + shift) }
                    let probe = stride(from: 0, to: g.count, by: max(1, g.count / 40)).map { g[$0] }
                    if probe.contains(where: { near.contains($0) }) {
                        out.append(g.flatMap { [Int(($0.lat * 1000).rounded()), Int(($0.lon * 1000).rounded())] })
                    }
                }
            }
            return out
        }
        return ["v": 1, "bbox": [Int(south * 1000), Int(west * 1000), Int(north * 1000), Int(east * 1000)],
                "land": layer(world.map.land), "lakes": layer(world.map.lakes),
                "rivers": layer(world.map.rivers), "states": layer(world.map.states)]
    }

    // MARK: helpers (same rules as tools/zonepack)

    static func encodeRing(_ pts: [LatLon]) -> [Int] {
        var flat: [Int] = []
        for p in pts {
            let q = [Int((p.lat * 1000).rounded()), Int((p.lon * 1000).rounded())]
            if flat.suffix(2) != q[...] { flat += q }
        }
        if flat.count >= 4 && Array(flat.prefix(2)) == Array(flat.suffix(2)) { flat.removeLast(2) }
        return flat
    }

    static func samples(_ route: [LatLon], stepKm: Double) -> [(Double, LatLon)] {
        var out: [(Double, LatLon)] = []
        var cum = 0.0
        for (a, b) in zip(route, route.dropFirst()) {
            let seg = Geo.distanceKm(a, b)
            let n = max(1, Int(seg / stepKm))
            for k in 0..<n { out.append((cum + seg * Double(k) / Double(n), Geo.interpolate(a, b, Double(k) / Double(n)))) }
            cum += seg
        }
        out.append((cum, route.last!))
        return out
    }

    /// [(km, value)] -> the points where the value changes; stretches shorter than minKm merge
    /// into the one before (tools/zonepack places.segments).
    static func segments<T: Equatable>(_ values: [(Double, T)], minKm: Double) -> [(Int, T)] {
        var raw: [(Int, T)] = []
        for (km, v) in values where raw.last?.1 != v { raw.append((Int(km.rounded()), v)) }
        guard minKm > 0, raw.count >= 3 else { return raw }
        var out = [raw[0]]
        for i in 1..<raw.count {
            if i + 1 < raw.count, Double(raw[i + 1].0 - raw[i].0) < minKm { continue }
            if raw[i].1 == out.last!.1 { continue }
            out.append(raw[i])
        }
        return out
    }

    static func densify(_ ring: [LatLon], stepKm: Double) -> [LatLon] {
        var out: [LatLon] = []
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            let n = max(1, Int(Geo.distanceKm(a, b) / stepKm))
            for k in 0..<n { out.append(Geo.interpolate(a, b, Double(k) / Double(n))) }
        }
        return out
    }

    /// Douglas–Peucker on a closed ring (only used if a listed zone is too big for one part).
    static func simplify(_ ring: [LatLon], tolKm: Double) -> [LatLon] {
        guard ring.count > 4 else { return ring }
        var keep = [Bool](repeating: false, count: ring.count)
        keep[0] = true; keep[ring.count - 1] = true
        var stack = [(0, ring.count - 1)]
        while let (a, b) = stack.popLast() {
            var best = -1.0, bi = -1
            for i in (a + 1)..<b {
                let d = NearRoute.segmentKm(ring[i], ring[a], ring[b])
                if d > best { best = d; bi = i }
            }
            if bi > 0 && best > tolKm { keep[bi] = true; stack.append((a, bi)); stack.append((bi, b)) }
        }
        return ring.indices.filter { keep[$0] }.map { ring[$0] }
    }

    static func chunk(_ items: [Any], _ partBytes: Int, _ overhead: Int, _ what: String) throws -> [[Any]] {
        var chunks: [[Any]] = []
        var cur: [Any] = []
        var size = overhead
        for it in items {
            let b = try json(it).count + 1
            if b + overhead > partBytes { throw PackError.invalid("\(what) entry is \(b) bytes, more than one part") }
            if !cur.isEmpty && size + b > partBytes { chunks.append(cur); cur = []; size = overhead }
            cur.append(it); size += b
        }
        if !cur.isEmpty { chunks.append(cur) }
        return chunks
    }

    static func json(_ o: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
    }

    static func noonUTC(_ d: Date) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let day = c.dateComponents([.year, .month, .day], from: d)
        return c.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 12)) ?? d
    }

    static func iso(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm'Z'"
        return f.string(from: d)
    }
}

/// Fast "within maxKm of the route" test: latitude prefilter, then distance to each segment
/// (unit vectors and segment normals computed once).
public struct NearRoute: Sendable {
    public let route: [LatLon]
    let maxKm: Double
    let latLo: Double, latHi: Double
    let vecs: [SIMD3<Double>]
    let normals: [SIMD3<Double>]
    let sinMax: Double, cosMax: Double

    public init(_ route: [LatLon], maxKm: Double) {
        self.route = route
        self.maxKm = maxKm
        let pad = maxKm / 111 + 0.5
        latLo = (route.map(\.lat).min() ?? 0) - pad
        latHi = (route.map(\.lat).max() ?? 0) + pad
        vecs = route.map(Self.vec)
        normals = zip(vecs, vecs.dropFirst()).map { a, b in
            let n = simd_cross(a, b); let l = simd_length(n); return l > 1e-12 ? n / l : .zero
        }
        let ang = maxKm / 6371.0
        sinMax = sin(ang); cosMax = cos(ang)
    }

    static func vec(_ q: LatLon) -> SIMD3<Double> {
        let la = q.lat * .pi / 180, lo = q.lon * .pi / 180
        return SIMD3(cos(la) * cos(lo), cos(la) * sin(lo), sin(la))
    }

    public func test(_ p: LatLon) -> Bool {
        guard p.lat >= latLo, p.lat <= latHi else { return false }
        let P = Self.vec(p)
        for v in vecs where simd_dot(P, v) >= cosMax { return true }          // near a route point
        for (i, n) in normals.enumerated() where n != .zero {
            let s = simd_dot(P, n)
            guard abs(s) <= sinMax else { continue }                            // too far from this great circle
            let a = vecs[i], b = vecs[i + 1]
            // Between the ends: the projection lies on the short arc a-b.
            let c = P - s * n
            if simd_dot(simd_cross(a, c), n) >= 0 && simd_dot(simd_cross(c, b), n) >= 0 { return true }
        }
        return false
    }

    /// Distance from p to the great-circle segment a–b, in km.
    static func segmentKm(_ p: LatLon, _ a: LatLon, _ b: LatLon) -> Double {
        let A = vec(a), B = vec(b), P = vec(p)
        var n = simd_cross(A, B)
        let nl = simd_length(n)
        guard nl > 1e-12 else { return Geo.distanceKm(p, a) }
        n /= nl
        let s = simd_dot(P, n)
        let c = P - s * n
        if simd_dot(simd_cross(A, c), n) >= 0 && simd_dot(simd_cross(c, B), n) >= 0 {
            return abs(asin(max(-1, min(1, s)))) * 6371.0
        }
        return min(Geo.distanceKm(p, a), Geo.distanceKm(p, b))
    }
}

/// Cells of a lat/lon grid (route frame, longitudes unwrapped) that come within maxKm of the
/// route: a quick, slightly generous "near the route" test for map features.
struct CellMask: Sendable {
    let cellDeg: Double
    let cells: Set<Int>

    init(route: [LatLon], maxKm: Double, cellDeg: Double) {
        self.cellDeg = cellDeg
        let near = NearRoute(route, maxKm: maxKm + cellDeg * 111 * 0.75)
        let lats = route.map(\.lat), lons = route.map(\.lon)
        let pad = maxKm / 111 + 1
        let s = Int(floor((lats.min()! - pad) / cellDeg)), n = Int(floor((lats.max()! + pad) / cellDeg))
        let k = 1 / max(0.15, cos(min(80, max(abs(lats.min()! - pad), abs(lats.max()! + pad))) * .pi / 180))
        let w = Int(floor((lons.min()! - pad * k) / cellDeg)), e = Int(floor((lons.max()! + pad * k) / cellDeg))
        var set = Set<Int>()
        for r in s...n {
            let lat = (Double(r) + 0.5) * cellDeg
            guard abs(lat) <= 90 else { continue }
            for c in w...e where near.test(LatLon(lat, (Double(c) + 0.5) * cellDeg)) { set.insert(Self.key(r, c)) }
        }
        cells = set
    }

    static func key(_ r: Int, _ c: Int) -> Int { (r + 1000) * 100_000 + (c + 50_000) }

    func contains(_ p: LatLon) -> Bool {
        cells.contains(Self.key(Int(floor(p.lat / cellDeg)), Int(floor(p.lon / cellDeg))))
    }
}
