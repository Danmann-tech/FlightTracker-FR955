import Foundation

/// Restricted (R), danger (D) and prohibited (P) areas from OpenAIP, turned into pack zone
/// entries the same way as the Python builder (tools/zonepack sources.py). The phone uses the
/// user's own free API key.
public enum OpenAIP {
    public static let url = URL(string: "https://api.core.openaip.net/api/airspaces")!
    public static let types: [Int: String] = [1: "R", 2: "D", 3: "P"]
    public static let attribution = "Restricted areas: OpenAIP, CC BY-NC 4.0"
    static let ftPerM = 3.28084

    /// Floor or ceiling in feet with its reference (0 GND, 1 MSL, 2 STD).
    static func limit(_ lim: [String: Any]?, floor: Bool) -> (Int, Int) {
        guard let lim else { return floor ? (0, 0) : (99999, 2) }
        let value = (lim["value"] as? NSNumber)?.doubleValue ?? 0
        let unit = (lim["unit"] as? NSNumber)?.intValue ?? 1
        let ref = [0: 0, 1: 1, 2: 2][(lim["referenceDatum"] as? NSNumber)?.intValue ?? 1] ?? 1
        if unit == 6 { return (Int((value * 100).rounded()), 2) }            // flight level
        let ft = unit == 0 ? value * ftPerM : value
        return (Int(ft.rounded()), ref)
    }

    /// Outer rings of a GeoJSON Polygon or MultiPolygon, as lat/lon.
    static func rings(_ geom: [String: Any]) -> [[LatLon]] {
        func ring(_ a: [Any]) -> [LatLon] {
            a.compactMap { p in
                guard let c = p as? [Any], c.count >= 2, let lon = (c[0] as? NSNumber)?.doubleValue,
                      let lat = (c[1] as? NSNumber)?.doubleValue else { return nil }
                return LatLon(lat, lon)
            }
        }
        switch geom["type"] as? String {
        case "Polygon": return ((geom["coordinates"] as? [[Any]])?.first).map { [ring($0)] } ?? []
        case "MultiPolygon": return (geom["coordinates"] as? [[[Any]]] ?? []).compactMap { $0.first.map(ring) }
        default: return []
        }
    }

    /// Pack zone entries ("p" in 1/1000 degree, longitudes within ±180), one per ring.
    public static func entries(_ items: [[String: Any]]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for it in items {
            guard let t = types[(it["type"] as? NSNumber)?.intValue ?? -1], let g = it["geometry"] as? [String: Any] else { continue }
            let (f, fr) = limit(it["lowerLimit"] as? [String: Any], floor: true)
            let (c, cr) = limit(it["upperLimit"] as? [String: Any], floor: false)
            let oid = String(describing: it["_id"] ?? it["id"] ?? it["name"] ?? "")
            for r in rings(g) {
                let p = PackMaker.encodeRing(r)
                guard p.count >= 6 else { continue }
                out.append(["id": "OA-" + String(oid.suffix(8)), "t": t, "n": String((it["name"] as? String ?? "").prefix(32)),
                            "s": "OpenAIP", "f": f, "fr": fr, "c": c, "cr": cr, "p": p])
            }
        }
        return out
    }

    /// Downloads every R, D and P area (the API has no area filter), page by page.
    public static func fetchAll(key: String, session: URLSession = .shared, progress: (Int, Int) -> Void = { _, _ in }) async throws -> Data {
        var all: [[String: Any]] = []
        var page = 1
        while true {
            var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            c.queryItems = types.keys.sorted().map { URLQueryItem(name: "type", value: "\($0)") }
                + [URLQueryItem(name: "limit", value: "1000"), URLQueryItem(name: "page", value: "\(page)")]
            var req = URLRequest(url: c.url!)
            req.setValue(key, forHTTPHeaderField: "x-openaip-api-key")
            req.timeoutInterval = 60
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 || code == 403 { throw PackError.invalid("OpenAIP refused the API key") }
            guard code == 200, let body = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw PackError.invalid("OpenAIP answered \(code)")
            }
            let batch = body["items"] as? [[String: Any]] ?? body["data"] as? [[String: Any]] ?? []
            all += batch
            let total = (body["totalPages"] as? NSNumber)?.intValue ?? page
            progress(page, total)
            if page >= total || batch.isEmpty { break }
            page += 1
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        return try JSONSerialization.data(withJSONObject: all)
    }
}
