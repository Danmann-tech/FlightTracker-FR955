import Foundation

/// Summary the watch sends with the first chunk of a trip record.
public struct TripHeader: Codable, Equatable, Sendable {
    public var origin: String, dest: String
    public var start: Int, end: Int             // epoch seconds
    public var takeoff: Int?, landing: Int?
    public var km: Int, maxFt: Int, maxKt: Int, maxCabinFt: Int
    public var zones: Int, cities: Int, countries: Int
    public var packDate: String
    public var everyS: Int

    public init(origin: String, dest: String, start: Int, end: Int, takeoff: Int? = nil, landing: Int? = nil,
                km: Int = 0, maxFt: Int = 0, maxKt: Int = 0, maxCabinFt: Int = 0, zones: Int = 0, cities: Int = 0,
                countries: Int = 0, packDate: String = "", everyS: Int = 60) {
        self.origin = origin; self.dest = dest; self.start = start; self.end = end; self.takeoff = takeoff
        self.landing = landing; self.km = km; self.maxFt = maxFt; self.maxKt = maxKt; self.maxCabinFt = maxCabinFt
        self.zones = zones; self.cities = cities; self.countries = countries; self.packDate = packDate; self.everyS = everyS
    }

    public init(dict d: [String: Any]) {
        func int(_ k: String) -> Int? { (d[k] as? NSNumber)?.intValue }
        func pos(_ k: String) -> Int? { int(k).flatMap { $0 > 0 ? $0 : nil } }
        self.init(origin: d["o"] as? String ?? "", dest: d["d"] as? String ?? "", start: int("start") ?? 0,
                  end: int("end") ?? 0, takeoff: pos("to"), landing: pos("ld"), km: int("km") ?? 0,
                  maxFt: int("maxFt") ?? 0, maxKt: int("maxKt") ?? 0, maxCabinFt: int("maxCab") ?? 0,
                  zones: int("zones") ?? 0, cities: int("cities") ?? 0, countries: int("countries") ?? 0,
                  packDate: d["pd"] as? String ?? "", everyS: int("every") ?? 60)
    }
}

public struct TripChunk: Sendable {
    public var id: Int
    public var index: Int
    public var count: Int
    public var header: TripHeader?
    public var rows: [Int]
}

/// One sample of the trip record (one a minute, fewer on long flights).
public struct TripSample: Codable, Equatable, Sendable {
    public var minute: Int
    public var lat: Double, lon: Double
    public var altFt: Int, cabinFt: Int
    public var source: PosSource
    public var phase: Phase
    public var heartRate: Int, spo2: Int

    public var point: LatLon { LatLon(lat, lon) }

    /// Decodes the watch's four-number row (watch/source/Phone.mc, encodeRow).
    public init(row r: ArraySlice<Int>) {
        let i = r.startIndex
        lat = Double(r[i]) / 10_000
        lon = Double(r[i + 1]) / 10_000
        let a = r[i + 2], b = r[i + 3]
        altFt = (a & 8191) * 10
        cabinFt = ((a >> 13) & 2047) * 10
        source = PosSource(rawValue: (a >> 24) & 3) ?? .watch
        phase = Phase(rawValue: (a >> 26) & 3) ?? .ground
        minute = b & 4095
        heartRate = (b >> 12) & 255
        spo2 = (b >> 20) & 127
    }

    public init(minute: Int, lat: Double, lon: Double, altFt: Int, cabinFt: Int, source: PosSource, phase: Phase,
                heartRate: Int, spo2: Int) {
        self.minute = minute; self.lat = lat; self.lon = lon; self.altFt = altFt; self.cabinFt = cabinFt
        self.source = source; self.phase = phase; self.heartRate = heartRate; self.spo2 = spo2
    }

    /// The watch's encoding, for tests and demo data.
    public var row: [Int] {
        let a = min(8191, altFt / 10) | (min(2047, cabinFt / 10) << 13) | (source.rawValue << 24) | (phase.rawValue << 26)
        let b = min(4095, minute) | (min(255, heartRate) << 12) | (min(127, spo2) << 20)
        return [Int((lat * 10_000).rounded()), Int((lon * 10_000).rounded()), a, b]
    }
}

/// Collects the chunks of one trip until all have arrived.
public struct TripAssembler {
    private var parts: [Int: [Int: TripChunk]] = [:]

    public init() {}

    /// Returns the finished record when the last missing chunk arrives.
    public mutating func add(_ c: TripChunk) -> TripRecord? {
        var p = parts[c.id] ?? [:]
        p[c.index] = c
        parts[c.id] = p
        guard p.count >= c.count, let header = p[0]?.header else { return nil }
        let rows = (0..<c.count).flatMap { p[$0]?.rows ?? [] }
        parts[c.id] = nil
        let samples = stride(from: 0, to: rows.count - 3, by: 4).map { TripSample(row: rows[$0..<($0 + 4)]) }
        return TripRecord(header: header, samples: samples)
    }
}

/// A finished flight as the phone keeps it.
public struct TripRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: Int { header.start }
    public var header: TripHeader
    public var samples: [TripSample]
    /// Filled in by the app from the matching planned trip and its pack.
    public var seat: String = ""
    public var windowSide: Side? = nil
    public var passed: [PassedPlace] = []
    public var plannedRoute: [LatLon] = []
    public var originName: String = ""
    public var destName: String = ""
    public var countryNames: [String] = []

    public init(header: TripHeader, samples: [TripSample]) {
        self.header = header
        self.samples = samples
    }

    public var startDate: Date { Date(timeIntervalSince1970: TimeInterval(header.start)) }
    public var takeoffDate: Date { Date(timeIntervalSince1970: TimeInterval(header.takeoff ?? header.start)) }
    public var landingDate: Date { Date(timeIntervalSince1970: TimeInterval(header.landing ?? header.end)) }
    public var flightSeconds: Int { max(0, (header.landing ?? header.end) - (header.takeoff ?? header.start)) }

    public func date(of s: TripSample) -> Date { startDate.addingTimeInterval(TimeInterval(s.minute * 60)) }

    /// Track position at a moment (linear between samples), with the sample nearest in time.
    public func position(at t: Date) -> (LatLon, TripSample)? {
        guard let first = samples.first else { return nil }
        let m = t.timeIntervalSince(startDate) / 60
        if m <= Double(first.minute) { return (first.point, first) }
        for (a, b) in zip(samples, samples.dropFirst()) where Double(b.minute) >= m {
            let f = (m - Double(a.minute)) / Double(max(1, b.minute - a.minute))
            let p = LatLon(a.lat + (b.lat - a.lat) * f, a.lon + (Geo.nearLon(b.lon, a.lon) - a.lon) * f)
            return (p, f < 0.5 ? a : b)
        }
        return (samples.last!.point, samples.last!)
    }

    /// Share of samples from each source (for the small bar on the trips list).
    public var sourceShares: [(PosSource, Double)] {
        guard !samples.isEmpty else { return [] }
        return PosSource.allCases.map { s in (s, Double(samples.filter { $0.source == s }.count) / Double(samples.count)) }
            .filter { $0.1 > 0 }
    }

    /// Consecutive runs of the track with the same source (for colouring the map).
    public var sourceRuns: [(PosSource, [LatLon])] {
        var out: [(PosSource, [LatLon])] = []
        let pts = Geo.unwrap(samples.map(\.point))
        for (i, s) in samples.enumerated() {
            if let last = out.last, last.0 == s.source {
                out[out.count - 1].1.append(pts[i])
            } else {
                var run = [pts[i]]
                if i > 0 { run.insert(pts[i - 1], at: 0) }   // joined to the previous run
                out.append((s.source, run))
            }
        }
        return out
    }

    public static func == (a: TripRecord, b: TripRecord) -> Bool { a.header == b.header && a.samples == b.samples }
}

/// A city or landmark passed during the flight.
public struct PassedPlace: Codable, Equatable, Sendable, Identifiable {
    public var id: String { name + "\(minute)" }
    public var name: String
    public var kind: String
    public var minute: Int
    public var km: Int
    public var side: Side
}

public enum Side: String, Codable, Sendable {
    case left, right
    public var letter: String { self == .left ? "L" : "R" }
    public var opposite: Side { self == .left ? .right : .left }
}

public enum Passing {
    /// Cities within cityKm and landmarks within markKm of the flown track,
    /// at the moment they were nearest, with the side they were on.
    public static func places(_ places: [Place], track: [TripSample], cityKm: Double = 150, markKm: Double = 100,
                              limit: Int = 40) -> [PassedPlace] {
        guard track.count >= 2 else { return [] }
        let pts = Geo.unwrap(track.map(\.point))
        // Nearest approach of each place; rivers come as many points with one name,
        // so keep the nearest per name.
        var bestByName: [String: PassedPlace] = [:]
        for pl in places {
            let maxKm = pl.isCity ? cityKm : markKm
            var best = Double.infinity, bi = 0
            for (i, p) in pts.enumerated() {
                let d = Geo.distanceKm(p, pl.point)
                if d < best { best = d; bi = i }
            }
            guard best <= maxKm else { continue }
            // Nearest at the very start or end of the track: not passed, unless close by.
            if (bi == 0 || bi == pts.count - 1) && best > 30 { continue }
            let a = pts[max(0, bi - 1)], b = pts[min(pts.count - 1, bi + 1)]
            let trk = Geo.bearing(a, b)
            let rel = Geo.angleDiff(trk, Geo.bearing(pts[bi], pl.point))
            let pp = PassedPlace(name: pl.name, kind: pl.kind, minute: track[bi].minute, km: Int(best.rounded()),
                                 side: rel >= 0 ? .right : .left)
            if let old = bestByName[pl.name], old.km <= pp.km { continue }
            bestByName[pl.name] = pp
        }
        var out = Array(bestByName.values)
        out.sort { $0.minute < $1.minute }
        if out.count > limit {
            // Keep the closest ones, in time order.
            let keep = Set(out.sorted { $0.km < $1.km }.prefix(limit).map(\.id))
            out = out.filter { keep.contains($0.id) }
        }
        return out
    }
}
