import Foundation

public struct Airport: Hashable, Sendable, Identifiable {
    public var id: String { icao }
    public var icao: String
    public var iata: String
    public var name: String
    public var city: String
    public var country: String
    public var lat: Double
    public var lon: Double
    public var point: LatLon { LatLon(lat, lon) }
    /// "Canberra", or the airport name when the city is unknown.
    public var shortName: String { city.isEmpty ? name : city }
}

/// The bundled OurAirports list (ios/tools/make_airports.py).
public struct AirportList: Sendable {
    public let all: [Airport]
    private let byCode: [String: Airport]

    public init(json: Data) throws {
        let rows = try JSONSerialization.jsonObject(with: json) as? [[Any]] ?? []
        all = rows.compactMap { r in
            guard r.count == 7, let icao = r[0] as? String, let la = (r[5] as? NSNumber)?.doubleValue,
                  let lo = (r[6] as? NSNumber)?.doubleValue else { return nil }
            return Airport(icao: icao, iata: r[1] as? String ?? "", name: r[2] as? String ?? "", city: r[3] as? String ?? "",
                           country: r[4] as? String ?? "", lat: la, lon: lo)
        }
        var m: [String: Airport] = [:]
        for a in all {
            m[a.icao] = a
            if !a.iata.isEmpty && m[a.iata] == nil { m[a.iata] = a }
        }
        byCode = m
    }

    /// ICAO or IATA code.
    public func find(_ code: String) -> Airport? { byCode[code.uppercased()] }

    /// Codes first, then city and name prefixes, then anything containing the text.
    public func search(_ text: String, limit: Int = 30) -> [Airport] {
        let q = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        var exact: [Airport] = [], prefix: [Airport] = [], contains: [Airport] = []
        for a in all {
            if a.icao.lowercased() == q || a.iata.lowercased() == q { exact.append(a) }
            else if a.city.lowercased().hasPrefix(q) || a.name.lowercased().hasPrefix(q) || a.icao.lowercased().hasPrefix(q) { prefix.append(a) }
            else if a.city.lowercased().contains(q) || a.name.lowercased().contains(q) { contains.append(a) }
        }
        return Array((exact + prefix + contains).prefix(limit))
    }
}
