import FlightKit
import Foundation

/// Bundled demo data: the Canberra–Melbourne pack and a past trip, so the app
/// can be tried without a watch or a GitHub setup.
enum DemoData {
    static func file(_ name: String) -> Data? {
        Bundle.main.url(forResource: name, withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }

    static var pack: Pack? {
        guard let ix = file("demo-index"), let p = file("demo-part1") else { return nil }
        return try? Pack(index: ix, parts: [p], map: file("demo-map"))
    }

    /// The aisle-seat field-test flight, as if the phone relay had been on.
    static func pastTrip(airports: AirportList?) -> TripRecord {
        let cbr = LatLon(-35.3069, 149.195), mel = LatLon(-37.6707, 144.8379)
        let along = RouteAlong(Geo.routeLine([cbr, mel], stepKm: 10))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Australia/Sydney")!
        let start = cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 7, minute: 31))!
        let total = 78
        var samples: [TripSample] = []
        for m in 0...total {
            // 10 min taxi, 68 min in the air.
            let f = max(0, min(1, Double(m - 10) / 68))
            let km = along.totalKm * f
            let (p, _) = along.pointAt(km)
            let climb = min(1, f / 0.3), desc = min(1, (1 - f) / 0.35)
            let alt = m < 10 ? 1900 : Int(37000 * min(climb, desc)) + 1900
            let cab = m < 10 ? 1900 : Int(6600 * min(climb, desc))
            let src: PosSource = m < 14 || m > 72 ? .route : .phone
            samples.append(TripSample(minute: m, lat: p.lat, lon: p.lon, altFt: min(alt, 37000), cabinFt: cab, source: src,
                                      phase: m < 10 || m == total ? .ground : f < 0.3 ? .climb : f > 0.65 ? .descent : .cruise,
                                      heartRate: 66 + (m * 7) % 11, spo2: m % 12 == 6 ? 93 + m % 3 : 0))
        }
        let s0 = Int(start.timeIntervalSince1970)
        var r = TripRecord(header: TripHeader(origin: "YSCB", dest: "YMML", start: s0, end: s0 + total * 60 + 60,
                                              takeoff: s0 + 10 * 60, landing: s0 + total * 60, km: 471, maxFt: 37000,
                                              maxKt: 462, maxCabinFt: 6600, zones: 0, cities: 6, countries: 1,
                                              packDate: "2026-12-04"), samples: samples)
        r.seat = "23C"
        r.windowSide = .left
        if let p = pack {
            r.passed = Passing.places(p.places, track: samples)
            r.countryNames = p.countries
        }
        r.plannedRoute = Geo.routeLine([cbr, mel], stepKm: 25)
        r.originName = airports?.find("YSCB")?.shortName ?? "Canberra"
        r.destName = airports?.find("YMML")?.shortName ?? "Melbourne"
        return r
    }
}
