import XCTest
@testable import FlightKit

let cbr = LatLon(-35.3069, 149.195)
let mel = LatLon(-37.6707, 144.8379)

func samplePack(zones: Bool = true) throws -> Pack {
    let index = """
    {"v":1,"date":"2026-12-22","built":"2026-12-22T07:00Z","route":{"o":"YSCB","d":"YMML",
     "p":[-35307,149195,-36271,147484,-37671,144838]},"border":[[0,"Australia"]],"tz":[[0,660]],"dtz":660,
     "nz":1,"np":3,"parts":["pack-1.json"],"map":"pack-map.json"}
    """
    let z = zones ? """
    {"id":"CZIB-TEST","t":"C","n":"FIR TEST","s":"EASA","f":0,"fr":0,"c":99999,"cr":2,
     "p":[-37000,146000,-37000,147000,-36000,147000,-36000,146000]}
    """ : ""
    let part = """
    {"v":1,"part":1,"zones":[\(z)],"places":[["Albury","c",-36080,146916,0],["Mount Kosciuszko","m",-36456,148263,2228],
     ["Wagga Wagga","c",-35115,147367,0]]}
    """
    let map = """
    {"v":1,"bbox":[-40000,140000,-30000,155000],"land":[[-30000,140000,-30000,155000,-40000,155000,-40000,140000]],
     "lakes":[],"rivers":[[-36000,146000,-36100,147000]],"states":[]}
    """
    return try Pack(index: Data(index.utf8), parts: [Data(part.utf8)], map: Data(map.utf8))
}

final class GeoTests: XCTestCase {
    func testDistanceAndBearing() {
        XCTAssertEqual(Geo.distanceKm(cbr, mel), 467, accuracy: 3)
        XCTAssertEqual(Geo.bearing(cbr, mel), 235, accuracy: 3)
    }

    func testDestinationRoundTripAcrossAntimeridian() {
        let p = LatLon(-17.75, 179.5)
        let q = Geo.destination(p, bearing: 90, km: 200)
        XCTAssertGreaterThan(q.lon, 180)   // unwrapped
        XCTAssertEqual(Geo.distanceKm(p, q), 200, accuracy: 0.5)
        XCTAssertEqual(Geo.normLon(q.lon), q.lon - 360, accuracy: 1e-9)
    }

    func testInsideRingAndAlong() {
        let ring = [LatLon(0, 0), LatLon(0, 10), LatLon(10, 10), LatLon(10, 0)]
        XCTAssertTrue(Geo.inside(LatLon(5, 5), ring: ring))
        XCTAssertFalse(Geo.inside(LatLon(5, 15), ring: ring))
        let a = RouteAlong(Geo.routeLine([cbr, mel]))
        XCTAssertEqual(a.totalKm, 467, accuracy: 3)
        XCTAssertEqual(a.alongKm(Geo.interpolate(cbr, mel, 0.5)), a.totalKm / 2, accuracy: 3)
        let (p, trk) = a.pointAt(a.totalKm / 2)
        XCTAssertEqual(Geo.distanceKm(p, Geo.interpolate(cbr, mel, 0.5)), 0, accuracy: 3)
        XCTAssertEqual(trk, 233, accuracy: 4)
    }
}

final class PackTests: XCTestCase {
    func testParsesIndexPartsAndMap() throws {
        let p = try samplePack()
        XCTAssertEqual(p.origin, "YSCB")
        XCTAssertEqual(p.route.count, 3)
        XCTAssertEqual(p.zones.first?.band, "all levels")
        XCTAssertEqual(p.zones.first?.title, "Area covered by EASA CZIB-TEST")
        XCTAssertEqual(p.cities.map(\.name), ["Albury", "Wagga Wagga"])
        XCTAssertEqual(p.countries, ["Australia"])
        XCTAssertEqual(p.mapName, "pack-map.json")
        let m = try BaseMap(data: p.mapData!)
        XCTAssertEqual(m.land.first?.count, 4)
        XCTAssertEqual(m.rivers.count, 1)
        XCTAssertEqual(p.indexObject()["parts"] as? [String], ["pack-1.json"])
    }

    func testRejectsBadIndex() {
        XCTAssertThrowsError(try Pack.parseIndex(Data(#"{"v":2}"#.utf8)))
        XCTAssertThrowsError(try Pack(index: Data(#"{"v":1,"date":"x","route":{"p":[1,2,3,4]},"parts":["a"]}"#.utf8), parts: [], map: nil))
    }
}

final class ProtocolTests: XCTestCase {
    func testFixMessageIsCompactIntegers() {
        let m = PhoneMessage.fix(lat: -35.30691, lon: 149.19504, altM: 11272.4, vAccM: 8, speedMps: 224.3, courseDeg: 231.06, hAccM: 14.2)
        XCTAssertEqual(m["t"] as? String, "fx")
        XCTAssertEqual(m["la"] as? Int, -3530691)
        XCTAssertEqual(m["lo"] as? Int, 14919504)
        XCTAssertEqual(m["al"] as? Int, 11272)
        XCTAssertEqual(m["sp"] as? Int, 2243)
        XCTAssertEqual(m["hd"] as? Int, 2311)
        XCTAssertEqual(m["ac"] as? Int, 14)
        let noAlt = PhoneMessage.fix(lat: 0, lon: 190, altM: 100, vAccM: -1, speedMps: -1, courseDeg: -1, hAccM: 30)
        XCTAssertNil(noAlt["al"]); XCTAssertNil(noAlt["sp"]); XCTAssertNil(noAlt["hd"])
        XCTAssertEqual(noAlt["lo"] as? Int, -17_000_000)
    }

    func testParsesStatus() {
        let d: [String: Any] = ["t": "st", "pos": 1, "la": -3600000, "lo": 14700000, "al": 11270, "sp": 2243, "hd": 2310,
                                "q": 4, "src": 1, "own": -1, "trk": 1, "ph": 2, "cab": 6400, "hr": 72, "o": "YSCB", "d": "YMML",
                                "pd": "2026-12-22", "nz": 0, "bat": 77]
        guard case .status(let s)? = WatchMessage.parse(d) else { return XCTFail() }
        XCTAssertEqual(s.lat, -36); XCTAssertEqual(s.source, .phone); XCTAssertEqual(s.altM, 11270)
        XCTAssertEqual(s.gsMps, 224.3, accuracy: 0.01); XCTAssertFalse(s.watchHasOwnGPS); XCTAssertEqual(s.phase, .cruise)
        XCTAssertTrue(s.tracking)
        // An older watch build sends no source fields: fall back to its own-fix age.
        XCTAssertNil(s.sourceMode); XCTAssertNil(s.needsPhone); XCTAssertFalse(s.phoneMayPause)
    }

    func testFixCarriesTimeOfDay() {
        // 2027-01-10 06:01:02.345 UTC
        let t = Date(timeIntervalSince1970: 1_799_560_862.345)
        let m = PhoneMessage.fix(lat: -60, lon: -150, altM: nil, vAccM: nil, speedMps: 250, courseDeg: 118, hAccM: 12, time: t)
        XCTAssertEqual(m["tm"] as? Int, (6 * 3600 + 62) * 1000 + 345)
        XCTAssertNil(PhoneMessage.fix(lat: 0, lon: 0, altM: nil, vAccM: nil, speedMps: nil, courseDeg: nil, hAccM: 5)["tm"])
        XCTAssertEqual(PhoneMessage.msOfUTCDay(Date(timeIntervalSince1970: 86_400 * 3)), 0)
    }

    func testParsesSourceChoice() {
        let d: [String: Any] = ["t": "st", "src": 1, "own": 3, "sm": 0, "we": 80, "pe": 12, "gp": 0, "np": 1]
        guard case .status(let s)? = WatchMessage.parse(d) else { return XCTFail() }
        XCTAssertEqual(s.sourceMode, .best); XCTAssertEqual(s.watchErrM, 80); XCTAssertEqual(s.phoneErrM, 12)
        XCTAssertFalse(s.watchGPSPaused)
        // The watch has its own fix but still wants the phone's: don't pause the relay.
        XCTAssertTrue(s.watchHasOwnGPS); XCTAssertFalse(s.phoneMayPause)
        guard case .status(let p)? = WatchMessage.parse(["t": "st", "own": -1, "we": -1, "pe": 9, "gp": 1, "np": 1]) else { return XCTFail() }
        XCTAssertNil(p.watchErrM); XCTAssertTrue(p.watchGPSPaused)
        guard case .status(let q)? = WatchMessage.parse(["t": "st", "own": 0, "np": 0]) else { return XCTFail() }
        XCTAssertTrue(q.phoneMayPause)
    }

    func testParsesOtherMessages() {
        guard case .ack(1, false, "Bad pack")? = WatchMessage.parse(["t": "ak", "i": 1, "ok": 0, "m": "Bad pack"]) else { return XCTFail() }
        guard case .relayRequest(true)? = WatchMessage.parse(["t": "rl", "on": 1]) else { return XCTFail() }
        guard case .packRequest("YSCB", "YMML")? = WatchMessage.parse(["t": "rq", "o": "YSCB", "d": "YMML"]) else { return XCTFail() }
        XCTAssertNil(WatchMessage.parse(["t": "zz"]))
        XCTAssertNil(WatchMessage.parse("hello"))
    }
}

final class TripTests: XCTestCase {
    func sample(_ m: Int, _ p: LatLon, _ src: PosSource) -> TripSample {
        TripSample(minute: m, lat: p.lat, lon: p.lon, altFt: m < 3 ? 0 : 36980, cabinFt: 6400, source: src,
                   phase: m < 3 ? .ground : .cruise, heartRate: 70 + m % 5, spo2: 94)
    }

    func testRowRoundTripMatchesWatchEncoding() {
        // Same values as the watch's testTripRowPacking.
        let s = TripSample(row: [-353069, 1491950, 3700 | (640 << 13) | (1 << 24) | (2 << 26), 37 | (72 << 12) | (94 << 20)][0..<4])
        XCTAssertEqual(s.altFt, 37000); XCTAssertEqual(s.cabinFt, 6400); XCTAssertEqual(s.source, .phone)
        XCTAssertEqual(s.phase, .cruise); XCTAssertEqual(s.minute, 37); XCTAssertEqual(s.heartRate, 72); XCTAssertEqual(s.spo2, 94)
        XCTAssertEqual(s.lat, -35.3069, accuracy: 1e-9)
        XCTAssertEqual(TripSample(row: s.row[0..<4]), s)
    }

    func testAssemblesChunksInAnyOrder() {
        let header = TripHeader(origin: "YSCB", dest: "YMML", start: 1_766_000_000, end: 1_766_004_000)
        let rows = (0..<5).flatMap { sample($0, Geo.interpolate(cbr, mel, Double($0) / 4), .watch).row }
        var asm = TripAssembler()
        XCTAssertNil(asm.add(TripChunk(id: header.start, index: 1, count: 2, header: nil, rows: Array(rows[12...]))))
        let rec = asm.add(TripChunk(id: header.start, index: 0, count: 2, header: header, rows: Array(rows[..<12])))
        XCTAssertEqual(rec?.samples.count, 5)
        XCTAssertEqual(rec?.header.origin, "YSCB")
        XCTAssertEqual(rec?.samples[4].minute, 4)
    }

    func testSourceRunsAndPassedPlacesWithSides() throws {
        let pack = try samplePack()
        let n = 40
        let samples = (0...n).map { i in sample(i, Geo.interpolate(cbr, mel, Double(i) / Double(n)), i < 10 ? .route : .phone) }
        var rec = TripRecord(header: TripHeader(origin: "YSCB", dest: "YMML", start: 0, end: 2400), samples: samples)
        XCTAssertEqual(rec.sourceRuns.map(\.0), [.route, .phone])
        rec.passed = Passing.places(pack.places, track: samples)
        let byName = Dictionary(uniqueKeysWithValues: rec.passed.map { ($0.name, $0) })
        // Flying south-west from Canberra: Kosciuszko is on the left, Wagga Wagga and Albury on the right.
        XCTAssertEqual(byName["Mount Kosciuszko"]?.side, .left)
        XCTAssertEqual(byName["Wagga Wagga"]?.side, .right)
        XCTAssertEqual(byName["Albury"]?.side, .right)
        XCTAssertEqual(rec.passed.map(\.minute), rec.passed.map(\.minute).sorted())
        let gpx = GPX.make(rec)
        XCTAssertTrue(gpx.contains("<trkseg><!-- Route estimate -->"))
        XCTAssertEqual(gpx.components(separatedBy: "<trkpt").count - 1, n + 1)
    }
}

final class SeatAndViewTests: XCTestCase {
    func testSeatLetters() {
        XCTAssertEqual(SeatInfo.parse("23A", aircraft: "Airbus A220")?.position, .window)
        XCTAssertEqual(SeatInfo.parse("23C", aircraft: "Airbus A220")?.position, .aisle)
        XCTAssertEqual(SeatInfo.parse("23F", aircraft: "Airbus A220")?.side, .right)
        XCTAssertEqual(SeatInfo.parse("23E", aircraft: "Airbus A220")?.position, .middle)
        XCTAssertEqual(SeatInfo.parse("41K", aircraft: "Boeing 777")?.position, .window)
        XCTAssertNil(SeatInfo.parse("41E", aircraft: "Boeing 777")?.side)
        XCTAssertEqual(SeatInfo.parse("12f")?.position, .window)     // narrow-body guess
        XCTAssertEqual(SeatInfo.parse("12K")?.side, .right)          // wide-body guess
        XCTAssertNil(SeatInfo.parse("12"))
    }

    func testViewPlanSides() throws {
        let pack = try samplePack()
        let dep = ISO8601DateFormatter().date(from: "2026-12-23T20:30:00Z")!   // 07:30 in Canberra
        let plan = ViewPlanner.plan(route: pack.route, places: pack.places, departure: dep, seatSide: .left)
        XCTAssertEqual(plan.on(.left).map(\.name), ["Mount Kosciuszko"])
        XCTAssertEqual(Set(plan.on(.right).map(\.name)), ["Wagga Wagga", "Albury"])
        XCTAssertTrue(plan.items.allSatisfy { $0.time > dep })
        XCTAssertGreaterThan(plan.flightMinutes, 40)
        XCTAssertFalse(plan.sunNote.isEmpty)
    }

    func testSunNoonAndNight() {
        // Equinox noon at the equator, Greenwich: sun nearly overhead.
        let noon = ISO8601DateFormatter().date(from: "2026-03-20T12:07:00Z")!
        XCTAssertGreaterThan(Sun.position(at: noon, LatLon(0, 0)).elevation, 85)
        XCTAssertLessThan(Sun.position(at: noon, LatLon(0, 180)).elevation, -80)
    }
}

final class ZoneAheadTests: XCTestCase {
    func testFindsZoneAheadAndInside() throws {
        let zones = try samplePack().zones
        // West along 36.5 S towards the zone (146–147 E).
        let p = LatLon(-36.5, 148.5)
        let ahead = ZoneAhead.find(zones: zones, from: p, trackDeg: 270, gsMps: 230)
        XCTAssertNotNil(ahead)
        XCTAssertEqual(Double(ahead!.km), 134, accuracy: 6)
        XCTAssertEqual(ahead!.minutes, 10)
        XCTAssertEqual(Double(ahead!.minutesInside ?? 0), 6.5, accuracy: 1.5)
        let inside = ZoneAhead.find(zones: zones, from: LatLon(-36.5, 146.5), trackDeg: 270, gsMps: 230)
        XCTAssertEqual(inside?.inside, true)
        XCTAssertNil(ZoneAhead.find(zones: zones, from: p, trackDeg: 90, gsMps: 230))
    }

    func testAirportSearch() throws {
        let json = #"[["YMML","MEL","Melbourne Airport","Melbourne","AU",-37.67,144.84],["YSCB","CBR","Canberra Airport","Canberra","AU",-35.31,149.2]]"#
        let list = try AirportList(json: Data(json.utf8))
        XCTAssertEqual(list.find("cbr")?.icao, "YSCB")
        XCTAssertEqual(list.search("melb").first?.icao, "YMML")
        XCTAssertEqual(list.search("YSCB").first?.city, "Canberra")
    }
}

/// The phone's pack maker against packs from the Python builder (Fixtures/python-packs.json,
/// same routes, date and advisories) and the app's built-in world data.
final class PackMakerTests: XCTestCase {
    static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    static let world: WorldData? = try? WorldData(folder: ios.appendingPathComponent("Companion/Resources/World"))

    struct Ref: Decodable { let o, d: String; let points: [[Double]]; let border: [[Mixed]]; let tz: [[Int]]; let dtz: Int; let places: [String] }
    enum Mixed: Decodable {
        case i(Int), s(String)
        init(from d: Decoder) throws { let c = try d.singleValueContainer(); if let v = try? c.decode(Int.self) { self = .i(v) } else { self = .s(try c.decode(String.self)) } }
        var int: Int { if case .i(let v) = self { return v }; return 0 }
        var str: String { if case .s(let v) = self { return v }; return "" }
    }

    func refs() throws -> [Ref] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/python-packs.json")
        return try JSONDecoder().decode([Ref].self, from: Data(contentsOf: url))
    }

    let jan10 = Date(timeIntervalSince1970: 1_799_539_200)   // 2027-01-10 00:00 UTC

    func testMatchesPythonBuilder() throws {
        let world = try XCTUnwrap(Self.world, "run ios/tools/make_world.py first")
        for r in try refs() {
            let m = PackMaker(world: world)
            let res = try m.make(origin: r.o, dest: r.d, points: r.points.map { LatLon($0[0], $0[1]) }, date: jan10, zones: nil)
            let ix = try XCTUnwrap(JSONSerialization.jsonObject(with: res.index) as? [String: Any])
            // Compare kilometre by kilometre: the grid moves changes by up to a cell (28 km) and
            // ignores tiny islands, so whole lists can differ by a short stretch.
            func at<T>(_ segs: [(Int, T)], _ km: Int) -> T { segs.last { $0.0 <= km }?.1 ?? segs[0].1 }
            let border = (ix["border"] as? [[Any]] ?? []).map { (($0[0] as? NSNumber)?.intValue ?? 0, $0[1] as? String ?? "") }
            let refBorder = r.border.map { ($0[0].int, $0[1].str) }
            let tz = (ix["tz"] as? [[Any]] ?? []).map { (($0[0] as? NSNumber)?.intValue ?? 0, ($0[1] as? NSNumber)?.intValue ?? 0) }
            let refTz = r.tz.map { ($0[0], $0[1]) }
            let total = max(refBorder.last!.0, refTz.last!.0) + 200
            let kms = Array(stride(from: 0, through: total, by: 10))
            let bOK = kms.filter { at(border, $0) == at(refBorder, $0) }.count
            let tOK = kms.filter { at(tz, $0) == at(refTz, $0) }.count
            XCTAssertGreaterThanOrEqual(Double(bOK), Double(kms.count) * 0.97, "\(r.o)-\(r.d) countries \(border) vs \(refBorder)")
            XCTAssertGreaterThanOrEqual(Double(tOK), Double(kms.count) * 0.95, "\(r.o)-\(r.d) time zones \(tz) vs \(refTz)")
            XCTAssertEqual(Set(border.map(\.1)), Set(refBorder.map(\.1)), "\(r.o)-\(r.d) the same countries")
            XCTAssertEqual(ix["dtz"] as? Int, r.dtz)
            var names: [String] = []
            for p in res.parts {
                XCTAssertLessThanOrEqual(p.count, 8000)
                let part = try XCTUnwrap(JSONSerialization.jsonObject(with: p) as? [String: Any])
                names += (part["places"] as? [[Any]] ?? []).compactMap { $0.first as? String }
            }
            let common = Set(names).intersection(r.places).count
            XCTAssertGreaterThanOrEqual(Double(common), Double(Set(r.places).count) * 0.9, "\(r.o)-\(r.d) places")
            // The app reads it like a downloaded pack.
            let pack = try Pack(index: res.index, parts: res.parts, map: res.map)
            XCTAssertEqual(pack.places.count, names.count)
            XCTAssertFalse((try? BaseMap(data: res.map))?.land.isEmpty ?? true, "\(r.o)-\(r.d) map")
            print("\(r.o)-\(r.d): \(res.cities) cities, \(res.landmarks) landmarks, \(res.parts.count) parts, map \(res.map.count / 1000) KB, \(String(format: "%.2f", res.seconds)) s")
        }
    }

    func testPicksZonesNearTheRouteOnly() throws {
        let world = try XCTUnwrap(Self.world)
        // Sydney–Santiago crosses the antimeridian near 55°S, 178°W.
        func square(_ id: String, _ lat: Double, _ lon: Double) -> [String: Any] {
            let p = [(lat - 1, lon - 1), (lat - 1, lon + 1), (lat + 1, lon + 1), (lat + 1, lon - 1)]
                .flatMap { [Int($0.0 * 1000), Int(Geo.normLon($0.1) * 1000)] }
            return ["id": id, "t": "C", "n": "FIR \(id)", "s": "TEST", "f": 0, "fr": 0, "c": 99999, "cr": 2, "p": p]
        }
        let list = try ZoneList(data: JSONSerialization.data(withJSONObject: [
            "v": 1, "date": "2027-01-05", "src": ["test"],
            "zones": [square("ON-ROUTE", -55.8, -177.7), square("FAR", 10, 0), square("NEAR-SYD", -36.2, 153.0)]]))
        let res = try PackMaker(world: world).make(origin: "YSSY", dest: "SCEL",
            points: [LatLon(-33.946, 151.177), LatLon(-33.393, -70.786)], date: jan10, zones: list)
        let pack = try Pack(index: res.index, parts: res.parts, map: res.map)
        XCTAssertEqual(Set(pack.zones.map(\.id)), ["ON-ROUTE", "NEAR-SYD"])
        XCTAssertEqual(pack.date, "2027-01-05")
        // The antimeridian zone sits in the route's frame (west longitudes as > 180).
        let z = try XCTUnwrap(pack.zones.first { $0.id == "ON-ROUTE" })
        XCTAssertGreaterThan(z.ring.map(\.lon).min() ?? 0, 170)
        // The phone's map also shows the listed zones the pack left out, each once.
        XCTAssertEqual(list.zones.count, 3)
        XCTAssertEqual(ZoneList.toShow(pack: pack.zones, list: list).map(\.id).sorted(), ["FAR", "NEAR-SYD", "ON-ROUTE"])
        XCTAssertEqual(ZoneList.toShow(pack: pack.zones, list: nil).count, pack.zones.count)
    }
}

final class SubsolarTests: XCTestCase {
    func testSubsolarPoint() {
        // At the subsolar point the sun is overhead.
        for t in [1_799_560_862.0, 1_781_000_000.0, 1_765_000_000.0] {
            let d = Date(timeIntervalSince1970: t)
            let s = Sun.subsolar(at: d)
            XCTAssertGreaterThan(Sun.position(at: d, s).elevation, 89.5)
        }
    }
}

final class TileMathTests: XCTestCase {
    func testTileXYRoundTrip() {
        let p = LatLon(-33.946, 151.177)
        let (x, y) = TileMath.tileXY(p, 11)
        XCTAssertEqual(Int(x), 1884); XCTAssertEqual(Int(y), 1229)   // Sydney airport (checked against NASA's tile)
        let q = TileMath.latLon(x: x, y: y, z: 11)
        XCTAssertEqual(q.lat, p.lat, accuracy: 1e-6); XCTAssertEqual(q.lon, p.lon, accuracy: 1e-6)
    }

    func testTripTileCounts() {
        let syd = LatLon(-33.946, 151.177), scl = LatLon(-33.393, -70.786)
        let t = TileMath.tiles(route: [syd, scl], corridorKm: 400, airports: [syd, scl],
                               routeZooms: 4...8, airportZooms: 9...12, airportKm: 100)
        let route = t.filter { !$0.airport }.count, air = t.filter(\.airport).count
        print("SYD-SCL tiles: route \(route), airports \(air)")
        XCTAssertTrue((1500...3200).contains(route), "\(route)")   // independent estimate: about 2,200
        XCTAssertTrue((1000...2200).contains(air), "\(air)")      // 100 km around each airport plus edge tiles
        XCTAssertTrue(t.allSatisfy { $0.x >= 0 && $0.x < 1 << $0.z && $0.y >= 0 && $0.y < 1 << $0.z })
        // The corridor crosses the antimeridian: tiles at both ends of the x range.
        let z8 = t.filter { !$0.airport && $0.z == 8 }.map(\.x)
        XCTAssertTrue(z8.contains { $0 < 5 } && z8.contains { $0 > 250 })
    }

    func testSharpBlocks() throws {
        let world = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Companion/Resources/World")
        let land = try XCTUnwrap(LandMask(data: Data(contentsOf: world.appendingPathComponent("land.bin"))))
        let syd = LatLon(-33.95, 151.18), scl = LatLon(-33.39, -70.79)
        // Expected counts from an independent Python count (shapely land outlines), before leaving
        // out the blocks the airport tiles cover.
        for (name, a, b, expected) in [("SYD-MEL", syd, LatLon(-37.67, 144.84), 201), ("SYD-SIN", syd, LatLon(1.36, 103.99), 825),
                                       ("LHR-HKG", LatLon(51.47, -0.45), LatLon(22.31, 113.91), 3378), ("SYD-SCL", syd, scl, 147)] {
            let t0 = Date()
            let all = TileMath.sharpBlocks(route: [a, b], km: 100, land: land, airportTiles: [])
            let secs = Date().timeIntervalSince(t0)
            let air = TileMath.tiles(route: [a, b], corridorKm: 400, airports: [a, b],
                                     routeZooms: 4...4, airportZooms: 12...12, airportKm: 100).filter(\.airport)
            let some = TileMath.sharpBlocks(route: [a, b], km: 100, land: land, airportTiles: air)
            print("\(name): \(all.count) blocks (expected about \(expected)), \(some.count) without the airports', \(String(format: "%.2f", secs)) s")
            XCTAssertEqual(Double(all.count), Double(expected), accuracy: Double(expected) * 0.2, name)
            XCTAssertLessThan(some.count, all.count)
            XCTAssertEqual(Set(all.map { [$0.x, $0.y] }).count, all.count)
            XCTAssertTrue(zip(all, all.dropFirst()).allSatisfy { $0.alongKm <= $1.alongKm })
            // No gaps: every point on the route over land is in a block.
            let have = Set(all.map { [$0.x, $0.y] })
            for p in Geo.routeLine([a, b], stepKm: 10) {
                let (x, y) = TileMath.tileXY(p, 10)
                let t = TileMath.Tile(airport: false, z: 10, x: Int(x), y: Int(y))
                if land.nearLand(t) { XCTAssertTrue(have.contains([t.x, t.y]), "\(name) \(p)") }
            }
        }
        let mid = TileMath.tileXY(LatLon(-55, -170), 10)
        XCTAssertFalse(land.nearLand(.init(airport: false, z: 10, x: Int(mid.0), y: Int(mid.1))))
        // Same area as zoom-10 tile 940/614 (Sydney), in Web Mercator metres.
        let u = TileMath.blockURL(x: 942, y: 614).absoluteString
        XCTAssertTrue(u.contains("WIDTH=1024") && u.contains("BBOX=16828376"), u)
    }
}

final class OpenAIPTests: XCTestCase {
    func item(_ id: String, type: Int, lat: Double, lon: Double, size: Double = 0.2, vertices: Int = 4) -> [String: Any] {
        let ring = (0...vertices).map { i -> [Double] in
            let a = Double(i % vertices) / Double(vertices) * 2 * .pi
            return [lon + size * cos(a), lat + size * sin(a)]
        }
        return ["_id": "0000000000\(id)", "name": "AREA \(id)", "type": type,
                "lowerLimit": ["value": 0, "unit": 1, "referenceDatum": 0],
                "upperLimit": ["value": 95, "unit": 6, "referenceDatum": 2],
                "geometry": ["type": "Polygon", "coordinates": [ring]]]
    }

    func testEntriesLikeThePythonBuilder() {
        var m = item("12345678", type: 3, lat: -35.3, lon: 149.1)
        m["upperLimit"] = ["value": 1500, "unit": 0, "referenceDatum": 1]   // metres MSL
        let e = OpenAIP.entries([m, item("x", type: 7, lat: 0, lon: 0)])     // type 7 isn't R/D/P
        XCTAssertEqual(e.count, 1)
        XCTAssertEqual(e[0]["id"] as? String, "OA-12345678")
        XCTAssertEqual(e[0]["t"] as? String, "P")
        XCTAssertEqual(e[0]["c"] as? Int, 4921); XCTAssertEqual(e[0]["cr"] as? Int, 1)
        XCTAssertEqual(e[0]["f"] as? Int, 0); XCTAssertEqual(e[0]["fr"] as? Int, 0)
        let fl = OpenAIP.entries([item("1", type: 1, lat: 0, lon: 0)])
        XCTAssertEqual(fl[0]["c"] as? Int, 9500); XCTAssertEqual(fl[0]["cr"] as? Int, 2)
    }

    func testRestrictedAreasStayWithinBudget() throws {
        let world = try XCTUnwrap(PackMakerTests.world)
        // 400 detailed areas along Canberra–Melbourne: far more than 30 KB.
        let cbr = LatLon(-35.307, 149.195), mel = LatLon(-37.673, 144.843)
        let items = (0..<400).map { i -> [String: Any] in
            let p = Geo.interpolate(cbr, mel, Double(i) / 400)
            return item(String(format: "%08d", i), type: 2, lat: p.lat + 0.3, lon: p.lon, size: 0.05, vertices: 40)
        } + [item("FARAWAY1", type: 1, lat: 10, lon: 10)]
        let res = try PackMaker(world: world).make(origin: "YSCB", dest: "YMML", points: [cbr, mel],
                                                   date: Date(timeIntervalSince1970: 1_799_539_200), zones: nil,
                                                   restricted: OpenAIP.entries(items))
        let pack = try Pack(index: res.index, parts: res.parts, map: res.map)
        let zoneBytes = pack.zones.count * 0 + res.parts.reduce(0) { total, d in
            total + ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["zones"] as? [Any] ?? [])
                .reduce(0) { $0 + ((try? JSONSerialization.data(withJSONObject: $1).count) ?? 0) }
        }
        print("areas kept \(res.restrictedAreas), left out \(res.droppedAreas), zone bytes \(zoneBytes)")
        XCTAssertLessThanOrEqual(zoneBytes, 30_000)
        XCTAssertGreaterThan(res.restrictedAreas, 50)
        XCTAssertFalse(pack.zones.contains { $0.id == "OA-FARAWAY1" })
        XCTAssertTrue(res.parts.allSatisfy { $0.count <= 8000 })
    }
}
