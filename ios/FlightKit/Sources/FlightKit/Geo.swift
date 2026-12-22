import Foundation

/// A point in degrees. Longitudes may be "unwrapped" (beyond ±180) along a route.
public struct LatLon: Codable, Hashable, Sendable {
    public var lat: Double
    public var lon: Double
    public init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }
}

/// Spherical geometry on a mean-radius Earth (same model as the watch and the pack builder).
public enum Geo {
    public static let earthRadiusKm = 6371.0088
    public static let ftPerM = 3.28084
    public static let ktPerMps = 1.943844

    static func rad(_ d: Double) -> Double { d * .pi / 180 }
    static func deg(_ r: Double) -> Double { r * 180 / .pi }

    public static func distanceKm(_ a: LatLon, _ b: LatLon) -> Double {
        let la1 = rad(a.lat), la2 = rad(b.lat)
        let dla = la2 - la1, dlo = rad(b.lon - a.lon)
        let h = sin(dla / 2) * sin(dla / 2) + cos(la1) * cos(la2) * sin(dlo / 2) * sin(dlo / 2)
        return 2 * earthRadiusKm * asin(min(1, sqrt(h)))
    }

    /// True bearing from a to b, [0, 360).
    public static func bearing(_ a: LatLon, _ b: LatLon) -> Double {
        let la1 = rad(a.lat), la2 = rad(b.lat), dlo = rad(b.lon - a.lon)
        let y = sin(dlo) * cos(la2)
        let x = cos(la1) * sin(la2) - sin(la1) * cos(la2) * cos(dlo)
        return (deg(atan2(y, x)) + 360).truncatingRemainder(dividingBy: 360)
    }

    public static func destination(_ p: LatLon, bearing: Double, km: Double) -> LatLon {
        let d = km / earthRadiusKm, b = rad(bearing), la = rad(p.lat), lo = rad(p.lon)
        let la2 = asin(sin(la) * cos(d) + cos(la) * sin(d) * cos(b))
        let lo2 = lo + atan2(sin(b) * sin(d) * cos(la), cos(d) - sin(la) * sin(la2))
        return LatLon(deg(la2), p.lon + deg(lo2 - lo))
    }

    /// Point a fraction f of the way along the great circle a→b.
    public static func interpolate(_ a: LatLon, _ b: LatLon, _ f: Double) -> LatLon {
        let d = distanceKm(a, b)
        if d < 0.001 { return a }
        return destination(a, bearing: bearing(a, b), km: d * f)
    }

    /// Great-circle points every stepKm through all the given points.
    public static func routeLine(_ pts: [LatLon], stepKm: Double = 50) -> [LatLon] {
        guard var out = pts.first.map({ [$0] }) else { return [] }
        for (a, b) in zip(pts, pts.dropFirst()) {
            let n = max(1, Int(ceil(distanceKm(a, b) / stepKm)))
            for i in 1...n { out.append(interpolate(a, b, Double(i) / Double(n))) }
        }
        return unwrap(out)
    }

    /// Makes consecutive longitudes continuous (no jumps of more than 180°).
    public static func unwrap(_ pts: [LatLon]) -> [LatLon] {
        var out: [LatLon] = []
        for p in pts {
            if let last = out.last { out.append(LatLon(p.lat, nearLon(p.lon, last.lon))) } else { out.append(p) }
        }
        return out
    }

    public static func nearLon(_ lon: Double, _ ref: Double) -> Double {
        var l = lon
        while l - ref > 180 { l -= 360 }
        while l - ref < -180 { l += 360 }
        return l
    }

    public static func normLon(_ lon: Double) -> Double { nearLon(lon, 0) }

    public static func lengthKm(_ pts: [LatLon]) -> Double {
        zip(pts, pts.dropFirst()).reduce(0) { $0 + distanceKm($1.0, $1.1) }
    }

    /// Signed angle b - a in (-180, 180].
    public static func angleDiff(_ a: Double, _ b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    /// Ray-casting point-in-polygon in degrees (ring not closed). The point's
    /// longitude is moved next to the ring's first vertex first.
    public static func inside(_ p: LatLon, ring: [LatLon]) -> Bool {
        guard ring.count >= 3 else { return false }
        let lon = nearLon(p.lon, ring[0].lon)
        var c = false
        var j = ring.count - 1
        for i in 0..<ring.count {
            let a = ring[i], b = ring[j]
            if (a.lat > p.lat) != (b.lat > p.lat) {
                let x = (b.lon - a.lon) * (p.lat - a.lat) / (b.lat - a.lat) + a.lon
                if lon < x { c.toggle() }
            }
            j = i
        }
        return c
    }
}

/// Measures distance along a route and finds points on it.
public struct RouteAlong: Sendable {
    public let points: [LatLon]
    public let cumKm: [Double]
    public var totalKm: Double { cumKm.last ?? 0 }

    public init(_ pts: [LatLon]) {
        points = Geo.unwrap(pts)
        var c: [Double] = [0]
        for (a, b) in zip(points, points.dropFirst()) { c.append(c.last! + Geo.distanceKm(a, b)) }
        cumKm = c
    }

    /// km along the route of the point nearest p (projection onto the nearest segment).
    public func alongKm(_ p: LatLon) -> Double {
        guard points.count >= 2 else { return 0 }
        var best = Double.infinity, bestKm = 0.0
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let q = LatLon(p.lat, Geo.nearLon(p.lon, a.lon))
            let k = cos(Geo.rad((a.lat + b.lat) / 2))
            let ax = a.lon * k, ay = a.lat, bx = b.lon * k, by = b.lat, px = q.lon * k, py = q.lat
            let dx = bx - ax, dy = by - ay
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / len2)) : 0
            let x = ax + t * dx, y = ay + t * dy
            let d = (px - x) * (px - x) + (py - y) * (py - y)
            if d < best {
                best = d
                bestKm = cumKm[i] + t * (cumKm[i + 1] - cumKm[i])
            }
        }
        return bestKm
    }

    /// Point and track at km along the route.
    public func pointAt(_ km: Double) -> (LatLon, Double) {
        guard points.count >= 2 else { return (points.first ?? LatLon(0, 0), 0) }
        let k = max(0, min(totalKm, km))
        var i = 0
        while i < cumKm.count - 2 && cumKm[i + 1] < k { i += 1 }
        let seg = cumKm[i + 1] - cumKm[i]
        let f = seg > 0 ? (k - cumKm[i]) / seg : 0
        let p = Geo.interpolate(points[i], points[i + 1], f)
        return (LatLon(p.lat, Geo.nearLon(p.lon, points[i].lon)), Geo.bearing(points[i], points[i + 1]))
    }
}
