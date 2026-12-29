import FlightKit
import Foundation
import Observation

/// A flight you plan to take.
struct PlannedTrip: Codable, Identifiable, Hashable {
    var id = UUID()
    var origin: String            // ICAO
    var dest: String
    var via: [String] = []        // airport codes or "lat,lon"
    var departure: Date           // local departure time
    var seat: String = ""
    var aircraft: String = ""
    var flipSide = false          // the seat map got the side wrong for this airline
    var corridorKm = 400
    /// Build the pack with the GitHub workflow instead of on the phone (nil = on the phone).
    var buildOnGitHub: Bool?
    /// Detailed map with 40 m imagery along the whole route (nil or false = only at the airports).
    var sharpMap: Bool?
    /// When the detailed map (NASA imagery) finished downloading.
    var detailMapDone: Date?
    var pack: PackSummary?
    var sentToWatch: Date?
    var packDateOnWatch: String?

    var route: String { "\(origin) → \(dest)" }

    var seatInfo: SeatInfo? { SeatInfo.parse(seat, aircraft: aircraft.isEmpty ? nil : aircraft) }

    /// Window side after the manual flip.
    var windowSide: Side? {
        guard let s = seatInfo?.side else { return nil }
        return flipSide ? s.opposite : s
    }

    /// Aisle and middle seats rarely see GPS: auto relay is on for them.
    var wantsAutoRelay: Bool { seatInfo.map { $0.position != .window } ?? false }

    enum PackState { case notBuilt, ready, onWatch }
    var packState: PackState {
        guard pack != nil else { return .notBuilt }
        return sentToWatch != nil && packDateOnWatch == pack?.dataDate ? .onWatch : .ready
    }
}

struct PackSummary: Codable, Hashable {
    var builtAt: Date
    var runNumber: Int?
    var buildSeconds: Int?
    var dataDate: String
    var sizeBytes: Int
    var parts: Int
    var zones: Int
    var cities: Int
    var landmarks: Int
    var countries: [String]
    var mapBytes: Int
    /// Built on the phone (nil = on GitHub, packs saved before this existed).
    var onPhone: Bool?
    /// Where the advisories came from, e.g. "Flight Tracker list · reviewed 20 Dec · 0 on this route".
    var advisoriesNote: String?
    var advisoriesStale: Bool?
    /// OpenAIP restricted areas in the pack, and how many near the route were left out (size limit).
    var restrictedAreas: Int?
    var restrictedLeftOut: Int?
}

/// Everything the app keeps: planned trips, their packs (as downloaded) and past trips.
/// Plain JSON files in Application Support; nothing leaves the phone.
@Observable
final class Store {
    var trips: [PlannedTrip] = []
    var past: [TripRecord] = []

    private let root: URL
    var rootURL: URL { root }
    private var packCache: [UUID: Pack] = [:]

    init(root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FlightTracker", isDirectory: true)
        self.root = base
        try? FileManager.default.createDirectory(at: base.appendingPathComponent("packs"), withIntermediateDirectories: true)
        trips = load("trips.json") ?? []
        past = load("past.json") ?? []
    }

    private func load<T: Decodable>(_ name: String) -> T? {
        guard let d = try? Data(contentsOf: root.appendingPathComponent(name)) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(T.self, from: d)
    }

    func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(trips) { try? d.write(to: root.appendingPathComponent("trips.json"), options: .atomic) }
        if let d = try? enc.encode(past) { try? d.write(to: root.appendingPathComponent("past.json"), options: .atomic) }
    }

    // MARK: trips

    var upcoming: [PlannedTrip] {
        let cutoff = Date().addingTimeInterval(-12 * 3600)
        return trips.filter { $0.departure > cutoff }.sorted { $0.departure < $1.departure }
    }

    func upsert(_ t: PlannedTrip) {
        if let i = trips.firstIndex(where: { $0.id == t.id }) { trips[i] = t } else { trips.append(t) }
        save()
    }

    func delete(_ t: PlannedTrip) {
        trips.removeAll { $0.id == t.id }
        try? FileManager.default.removeItem(at: packDir(t.id))
        packCache[t.id] = nil
        save()
    }

    /// The trip whose departure is nearest now (within a day), for the live map and auto relay.
    var current: PlannedTrip? {
        let now = Date()
        return trips.filter { abs($0.departure.timeIntervalSince(now)) < 24 * 3600 }
            .min { abs($0.departure.timeIntervalSince(now)) < abs($1.departure.timeIntervalSince(now)) }
    }

    func trip(origin: String, dest: String) -> PlannedTrip? {
        trips.filter { $0.origin == origin && $0.dest == dest }
            .min { abs($0.departure.timeIntervalSinceNow) < abs($1.departure.timeIntervalSinceNow) }
    }

    // MARK: packs

    func packDir(_ id: UUID) -> URL { root.appendingPathComponent("packs/\(id.uuidString)", isDirectory: true) }

    func savePack(index: Data, parts: [Data], map: Data?, for id: UUID) throws {
        let dir = packDir(id)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try index.write(to: dir.appendingPathComponent("index.json"))
        for (i, p) in parts.enumerated() { try p.write(to: dir.appendingPathComponent("part-\(i + 1).json")) }
        if let m = map { try m.write(to: dir.appendingPathComponent("map.json")) }
        packCache[id] = nil
    }

    func pack(for id: UUID) -> Pack? {
        if let p = packCache[id] { return p }
        let dir = packDir(id)
        guard let index = try? Data(contentsOf: dir.appendingPathComponent("index.json")),
              let ix = try? Pack.parseIndex(index), let names = ix["parts"] as? [String] else { return nil }
        let parts = names.indices.compactMap { try? Data(contentsOf: dir.appendingPathComponent("part-\($0 + 1).json")) }
        let map = try? Data(contentsOf: dir.appendingPathComponent("map.json"))
        guard let p = try? Pack(index: index, parts: parts, map: map) else { return nil }
        packCache[id] = p
        return p
    }

    // MARK: past trips

    func addPast(_ r: TripRecord) {
        past.removeAll { $0.id == r.id }
        past.append(r)
        past.sort { $0.header.start > $1.header.start }
        save()
    }

    func deletePast(_ r: TripRecord) {
        past.removeAll { $0.id == r.id }
        save()
    }
}
