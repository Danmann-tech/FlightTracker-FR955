import Foundation

/// The world data shipped inside the app (ios/tools/make_world.py), so packs and maps can be
/// made on the phone without internet.
public struct WorldData: Sendable {
    /// One city, landmark or river point, parsed and ranked like the pack builder does.
    public struct Candidate: Sendable {
        public var name: String, kind: String
        public var latE3: Int, lonE3: Int, extra: Int
        public var rank: Double
        public var group: Int            // 0 city, 1 landmark, 2 river point
        public var point: LatLon { LatLon(Double(latE3) / 1000, Double(lonE3) / 1000) }
    }

    public var candidates: [Candidate] = []
    public var step: Double = 0.25
    public var countries: [String] = [""]
    public var zoneNames: [String] = [""]
    var cGrid: [UInt16] = []
    var zGrid: [UInt16] = []
    var cols = 1440, rows = 720
    /// World base map (unclipped), same layers as a pack's map.
    public var map = BaseMap()

    public init() {}

    /// Loads places.json, grid.json and map.json from a folder (the app bundle's World folder).
    public init(folder: URL) throws {
        try self.init(places: Data(contentsOf: folder.appendingPathComponent("places.json")),
                      grid: Data(contentsOf: folder.appendingPathComponent("grid.json")),
                      map: try? Data(contentsOf: folder.appendingPathComponent("map.json")))
    }

    public init(places: Data, grid: Data, map: Data?) throws {
        guard let p = try JSONSerialization.jsonObject(with: places) as? [String: Any], let rows = p["p"] as? [[Any]] else {
            throw PackError.invalid("places.json")
        }
        candidates = rows.compactMap { r in
            guard r.count >= 7, let n = r[0] as? String, let k = r[1] as? String,
                  let la = (r[2] as? NSNumber)?.intValue, let lo = (r[3] as? NSNumber)?.intValue else { return nil }
            return Candidate(name: n, kind: k, latE3: la, lonE3: lo, extra: (r[4] as? NSNumber)?.intValue ?? 0,
                             rank: (r[5] as? NSNumber)?.doubleValue ?? 0, group: (r[6] as? NSNumber)?.intValue ?? 1)
        }
        guard let g = try JSONSerialization.jsonObject(with: grid) as? [String: Any],
              let c = g["c"] as? [[Int]], let z = g["z"] as? [[Int]] else { throw PackError.invalid("grid.json") }
        step = (g["step"] as? NSNumber)?.doubleValue ?? 0.25
        countries = g["countries"] as? [String] ?? [""]
        zoneNames = g["zones"] as? [String] ?? [""]
        self.rows = c.count
        cols = Int((360 / step).rounded())
        cGrid = Self.decode(c, cols: cols)
        zGrid = Self.decode(z, cols: cols)
        if let m = map { self.map = try BaseMap(data: m) }
    }

    static func decode(_ rows: [[Int]], cols: Int) -> [UInt16] {
        var out = [UInt16](); out.reserveCapacity(rows.count * cols)
        for r in rows {
            var n = 0
            for i in stride(from: 0, to: r.count - 1, by: 2) {
                out.append(contentsOf: repeatElement(UInt16(clamping: r[i]), count: r[i + 1])); n += r[i + 1]
            }
            if n < cols { out.append(contentsOf: repeatElement(0, count: cols - n)) }
        }
        return out
    }

    private func cell(_ lat: Double, _ lon: Double) -> Int {
        let r = min(rows - 1, max(0, Int((90 - lat) / step)))
        let c = min(cols - 1, max(0, Int((Geo.normLon(lon) + 180) / step)))
        return r * cols + c
    }

    /// Country name at a point, "" over water.
    public func country(at p: LatLon) -> String {
        guard !cGrid.isEmpty else { return "" }
        return countries[Int(cGrid[cell(p.lat, p.lon)])]
    }

    /// IANA time zone name at a point ("" if unknown).
    public func timeZoneName(at p: LatLon) -> String {
        guard !zGrid.isEmpty else { return "" }
        return zoneNames[Int(zGrid[cell(p.lat, p.lon)])]
    }

    /// UTC offset in minutes at a point on a date (daylight saving included); falls back to
    /// the nautical zone from the longitude.
    public func utcOffsetMinutes(at p: LatLon, on when: Date) -> Int {
        if let tz = TimeZone(identifier: timeZoneName(at: p)) { return tz.secondsFromGMT(for: when) / 60 }
        return Int((Geo.normLon(p.lon) / 15).rounded()) * 60
    }
}

/// Zones published by the GitHub Action for the phone to pick from (zones.json).
public struct ZoneList: Sendable {
    public var date: String
    public var built: String
    public var sources: [String]
    /// Zone entries exactly as in a pack ("p" in 1/1000 degree, longitudes within ±180).
    public var entries: [[String: Any]] { (try? JSONSerialization.jsonObject(with: raw)) .flatMap { ($0 as? [String: Any])?["zones"] as? [[String: Any]] } ?? [] }
    public let raw: Data
    /// The same entries, ready to draw.
    public let zones: [Zone]

    /// Zones to show for a trip: the pack's, plus every listed zone the pack left out
    /// (packs only carry zones near the route).
    public static func toShow(pack: [Zone], list: ZoneList?) -> [Zone] {
        let have = Set(pack.map(\.id))
        return pack + (list?.zones ?? []).filter { !have.contains($0.id) }
    }

    public init(data: Data) throws {
        guard let d = try JSONSerialization.jsonObject(with: data) as? [String: Any], d["v"] as? Int == 1,
              let date = d["date"] as? String, let zs = d["zones"] as? [Any] else { throw PackError.invalid("zones.json") }
        zones = zs.compactMap { ($0 as? [String: Any]).flatMap(Zone.init(entry:)) }
        self.date = date
        built = d["built"] as? String ?? ""
        sources = d["src"] as? [String] ?? []
        raw = data
    }

    /// Days since the list was last reviewed.
    public func ageDays(now: Date = Date()) -> Int? {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC")
        guard let d = f.date(from: date) else { return nil }
        return Int(now.timeIntervalSince(d) / 86_400)
    }
}
