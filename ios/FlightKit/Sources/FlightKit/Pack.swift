import Foundation

/// A city or landmark from the pack (tools/zonepack/src/zonepack/places.py).
public struct Place: Codable, Hashable, Sendable {
    public var name: String
    /// "c" city, "C" capital, "m" mountain, "r" river, "l" lake, "i" island,
    /// "k" cape, "w" waterfall, "g" region
    public var kind: String
    public var lat: Double
    public var lon: Double
    public var extra: Int
    public var isCity: Bool { kind == "c" || kind == "C" }
    public var point: LatLon { LatLon(lat, lon) }

    public init(name: String, kind: String, lat: Double, lon: Double, extra: Int = 0) {
        self.name = name; self.kind = kind; self.lat = lat; self.lon = lon; self.extra = extra
    }

    public var kindLabel: String {
        switch kind {
        case "c": return "city"
        case "C": return "capital"
        case "m": return extra > 0 ? "\(extra.formatted()) m" : "mountain"
        case "r": return "river"
        case "l": return "lake"
        case "i": return "island"
        case "k": return "cape"
        case "w": return "waterfall"
        default: return "landmark"
        }
    }
}

/// One zone from the pack.
public struct Zone: Codable, Hashable, Sendable {
    public var id: String
    public var type: String       // C advisory, R restricted, P prohibited, D danger
    public var name: String
    public var source: String
    public var floorFt: Int, floorRef: Int, ceilFt: Int, ceilRef: Int
    public var ring: [LatLon]

    public var isAdvisory: Bool { type == "C" }

    public init(id: String, type: String, name: String, source: String, floorFt: Int, floorRef: Int, ceilFt: Int, ceilRef: Int, ring: [LatLon]) {
        self.id = id; self.type = type; self.name = name; self.source = source
        self.floorFt = floorFt; self.floorRef = floorRef; self.ceilFt = ceilFt; self.ceilRef = ceilRef
        self.ring = ring
    }

    /// A zone entry as written in packs and in zones.json; nil if it isn't valid.
    public init?(entry z: [String: Any]) {
        guard let id = z["id"] as? String, let pts = z["p"] as? [Int], pts.count >= 6 else { return nil }
        self.init(id: id, type: z["t"] as? String ?? "C", name: z["n"] as? String ?? "", source: z["s"] as? String ?? "",
                  floorFt: z["f"] as? Int ?? 0, floorRef: z["fr"] as? Int ?? 0,
                  ceilFt: z["c"] as? Int ?? 99999, ceilRef: z["cr"] as? Int ?? 2,
                  ring: stride(from: 0, to: pts.count - 1, by: 2).map { LatLon(Double(pts[$0]) / 1000, Double(pts[$0 + 1]) / 1000) })
    }

    public var band: String {
        if floorFt == 0 && floorRef == 0 && ceilFt >= 99999 { return "all levels" }
        return Zone.level(floorFt, floorRef) + "–" + Zone.level(ceilFt, ceilRef)
    }

    static func level(_ ft: Int, _ ref: Int) -> String {
        if ft >= 99999 { return "UNL" }
        if ft == 0 && ref == 0 { return "SFC" }
        if ref == 2 { return "FL\(ft / 100)" }
        return "\(ft.formatted()) ft" + (ref == 0 ? " AGL" : "")
    }

    /// Calm wording, as on the watch.
    public var title: String {
        switch type {
        case "C": return "Area covered by \(source) \(id)"
        case "R": return "Restricted area \(name)"
        case "P": return "Prohibited area \(name)"
        default: return "Danger area \(name)"
        }
    }
}

public enum PackError: Error, LocalizedError, Equatable {
    case invalid(String)
    public var errorDescription: String? {
        switch self { case .invalid(let s): return "Not a valid pack: \(s)" }
    }
}

/// A complete zone pack as downloaded: the index, its parts and the optional map.
/// The raw JSON is kept so it can be sent to the watch unchanged.
public struct Pack: Sendable {
    public let indexData: Data
    public let partData: [Data]
    public let mapData: Data?

    public let date: String
    public let built: String
    public let origin: String
    public let dest: String
    public let route: [LatLon]
    public let border: [(km: Double, country: String)]
    public let tz: [(km: Double, minutes: Int)]
    public let destOffsetMin: Int
    public let zones: [Zone]
    public let places: [Place]
    public let partNames: [String]
    public let mapName: String?

    public var cities: [Place] { places.filter(\.isCity) }
    public var landmarks: [Place] { places.filter { !$0.isCity } }
    /// Unique zone ids (a zone may be split into several entries).
    public var zoneIds: [String] { var seen = Set<String>(); return zones.map(\.id).filter { seen.insert($0).inserted } }
    public var countries: [String] {
        var seen = Set<String>()
        return border.map(\.country).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    public var sizeBytes: Int { indexData.count + partData.reduce(0) { $0 + $1.count } }

    /// Parses an index only (to read part names before downloading them).
    public static func parseIndex(_ data: Data) throws -> [String: Any] {
        guard let d = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw PackError.invalid("index is not an object") }
        guard d["v"] as? Int == 1 else { throw PackError.invalid("unknown version") }
        guard d["date"] is String else { throw PackError.invalid("missing data date") }
        guard let r = d["route"] as? [String: Any], let p = r["p"] as? [Int], p.count >= 4, p.count % 2 == 0 else {
            throw PackError.invalid("missing route")
        }
        guard d["parts"] is [String] else { throw PackError.invalid("missing parts") }
        return d
    }

    public init(index: Data, parts: [Data], map: Data?) throws {
        let d = try Pack.parseIndex(index)
        indexData = index
        partData = parts
        mapData = map
        date = d["date"] as! String
        built = d["built"] as? String ?? ""
        let r = d["route"] as! [String: Any]
        origin = r["o"] as? String ?? ""
        dest = r["d"] as? String ?? ""
        let p = r["p"] as! [Int]
        route = stride(from: 0, to: p.count - 1, by: 2).map { LatLon(Double(p[$0]) / 1000, Double(p[$0 + 1]) / 1000) }
        border = (d["border"] as? [[Any]] ?? []).compactMap { row in
            guard row.count == 2, let km = (row[0] as? NSNumber)?.doubleValue, let c = row[1] as? String else { return nil }
            return (km, c)
        }
        tz = (d["tz"] as? [[Any]] ?? []).compactMap { row in
            guard row.count == 2, let km = (row[0] as? NSNumber)?.doubleValue, let m = row[1] as? Int else { return nil }
            return (km, m)
        }
        destOffsetMin = d["dtz"] as? Int ?? 0
        partNames = d["parts"] as! [String]
        mapName = d["map"] as? String
        guard parts.count == partNames.count else { throw PackError.invalid("expected \(partNames.count) parts, got \(parts.count)") }
        var zs: [Zone] = [], ps: [Place] = []
        for (i, pd) in parts.enumerated() {
            guard let part = try JSONSerialization.jsonObject(with: pd) as? [String: Any] else { throw PackError.invalid("part \(i + 1)") }
            guard part["part"] as? Int == i + 1 else { throw PackError.invalid("wrong part \(i + 1)") }
            for z in part["zones"] as? [[String: Any]] ?? [] {
                guard let zone = Zone(entry: z) else { throw PackError.invalid("zone in part \(i + 1)") }
                zs.append(zone)
            }
            for row in part["places"] as? [[Any]] ?? [] {
                guard row.count == 5, let n = row[0] as? String, let k = row[1] as? String,
                      let la = row[2] as? Int, let lo = row[3] as? Int else { continue }
                ps.append(Place(name: n, kind: k, lat: Double(la) / 1000, lon: Double(lo) / 1000, extra: row[4] as? Int ?? 0))
            }
        }
        zones = zs
        places = ps
    }

    /// The index as a dictionary for the watch message.
    public func indexObject() -> [String: Any] { (try? JSONSerialization.jsonObject(with: indexData)) as? [String: Any] ?? [:] }
    public func partObject(_ i: Int) -> [String: Any] { (try? JSONSerialization.jsonObject(with: partData[i])) as? [String: Any] ?? [:] }

    public func country(atKm km: Double) -> String? {
        var c: String?
        for b in border where b.km <= km { c = b.country }
        return c
    }

    public func tzOffset(atKm km: Double) -> Int? {
        var c: Int?
        for t in tz where t.km <= km { c = t.minutes }
        return c
    }
}

/// The offline base map (tools/zonepack/src/zonepack/mapdata.py).
public struct BaseMap: Sendable {
    public var land: [[LatLon]] = []
    public var lakes: [[LatLon]] = []
    public var rivers: [[LatLon]] = []
    public var states: [[LatLon]] = []

    public init() {}

    public init(data: Data) throws {
        guard let d = try JSONSerialization.jsonObject(with: data) as? [String: Any], d["v"] as? Int == 1 else {
            throw PackError.invalid("map")
        }
        func layer(_ k: String) -> [[LatLon]] {
            (d[k] as? [[Int]] ?? []).map { a in
                stride(from: 0, to: a.count - 1, by: 2).map { LatLon(Double(a[$0]) / 1000, Double(a[$0 + 1]) / 1000) }
            }
        }
        land = layer("land"); lakes = layer("lakes"); rivers = layer("rivers"); states = layer("states")
    }
}
