import Foundation

/// What you'll see from each side of the aircraft on a planned route, and where the sun is.
public struct ViewPlan: Sendable {
    public struct Item: Identifiable, Sendable, Equatable {
        public var id: String { name }
        public var name: String
        public var kind: String
        public var km: Int
        public var side: Side
        public var time: Date
    }

    public var items: [Item]
    public var sunNote: String
    public var flightMinutes: Int

    public func on(_ side: Side) -> [Item] { items.filter { $0.side == side } }
}

public enum ViewPlanner {
    public static let cruiseKmh = 780.0
    public static let taxiAndClimbMin = 15.0

    /// Estimated minutes after departure at km along the route.
    public static func minutes(atKm km: Double) -> Double { taxiAndClimbMin + km / cruiseKmh * 60 }

    public static func plan(route: [LatLon], places: [Place], departure: Date, seatSide: Side?,
                            cityKm: Double = 150, markKm: Double = 100, limit: Int = 8) -> ViewPlan {
        let line = Geo.routeLine(route, stepKm: 10)
        let along = RouteAlong(line)
        var items: [ViewPlan.Item] = []
        var best: [String: ViewPlan.Item] = [:]
        for pl in places {
            let maxKm = pl.isCity ? cityKm : markKm
            var d = Double.infinity, bi = 0
            for (i, p) in line.enumerated() {
                let x = Geo.distanceKm(p, pl.point)
                if x < d { d = x; bi = i }
            }
            guard d <= maxKm, bi > 0, bi < line.count - 1 else { continue }
            let trk = Geo.bearing(line[bi - 1], line[bi + 1])
            let rel = Geo.angleDiff(trk, Geo.bearing(line[bi], pl.point))
            let t = departure.addingTimeInterval(minutes(atKm: along.cumKm[bi]) * 60)
            let it = ViewPlan.Item(name: pl.name, kind: pl.kind, km: Int(d.rounded()), side: rel >= 0 ? .right : .left, time: t)
            if let old = best[pl.name], old.km <= it.km { continue }
            best[pl.name] = it
        }
        items = best.values.sorted { $0.time < $1.time }
        // Keep the nearest few on each side (landmarks first: they are what people look for).
        func pick(_ s: Side) -> [ViewPlan.Item] {
            let all = items.filter { $0.side == s }
            let keep = Set(all.sorted { ($0.kind.first == "c" || $0.kind.first == "C" ? 1 : 0, $0.km) < ($1.kind.first == "c" || $1.kind.first == "C" ? 1 : 0, $1.km) }
                .prefix(limit).map(\.name))
            return all.filter { keep.contains($0.name) }
        }
        items = (pick(.left) + pick(.right)).sorted { $0.time < $1.time }
        let total = Int(minutes(atKm: along.totalKm).rounded())
        return ViewPlan(items: items, sunNote: sunNote(line: line, along: along, departure: departure, seatSide: seatSide),
                        flightMinutes: total)
    }

    /// One sentence on the sun for the seat's side.
    public static func sunNote(line: [LatLon], along: RouteAlong, departure: Date, seatSide: Side?) -> String {
        var up = 0, mine = 0, other = 0, ahead = 0, behind = 0, n = 0
        var km = 0.0
        while km <= along.totalKm {
            let (p, trk) = along.pointAt(km)
            let t = departure.addingTimeInterval(minutes(atKm: km) * 60)
            let s = Sun.position(at: t, p)
            n += 1
            if s.elevation > -2 {
                up += 1
                let rel = Geo.angleDiff(trk, s.azimuth)
                if abs(rel) < 30 { ahead += 1 } else if abs(rel) > 150 { behind += 1 }
                else if let side = seatSide, (rel > 0) == (side == .right) { mine += 1 } else { other += 1 }
            }
            km += max(20, along.totalKm / 40)
        }
        if n == 0 || up == 0 { return "Night flight: the sun stays down. Good for city lights." }
        let minutes = Int(Double(mine) / Double(n) * minutes(atKm: along.totalKm))
        if seatSide == nil { return "Centre seat: no window. The sun is up for most of the flight." }
        if mine == 0 {
            if ahead + behind > other { return "Sun ahead of or behind the aircraft: little glare on either side." }
            return "Sun on the other side: little glare, good light on the ground your side."
        }
        if mine * 2 >= up { return "Sun on your side for about \(minutes) min: glare likely, keep the blind handy." }
        return "Sun on your side for about \(minutes) min, otherwise elsewhere. Little glare."
    }
}
