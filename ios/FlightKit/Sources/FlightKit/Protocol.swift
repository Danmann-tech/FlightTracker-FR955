import Foundation

/// Where a position came from (same numbers as the watch's PosSource and the
/// FIT field position_source).
public enum PosSource: Int, Codable, Sendable, CaseIterable {
    case watch = 0, phone = 1, deadReckoning = 2, route = 3

    public var label: String {
        switch self {
        case .watch: return "Watch GPS"
        case .phone: return "Phone GPS"
        case .deadReckoning: return "Estimate"
        case .route: return "Route estimate"
        }
    }
    public var isEstimate: Bool { self == .deadReckoning || self == .route }
}

public enum Phase: Int, Codable, Sendable {
    case ground = 0, climb, cruise, descent
}

/// Messages to the watch (docs/phone-protocol.md). Plain dictionaries of
/// strings and integers, which the Connect IQ SDK passes through as they are.
public enum PhoneMessage {
    public static func hello(relay: Bool) -> [String: Any] { ["t": "hi", "relay": relay] }

    /// One GPS fix. Integers keep the message small: 1e-5 degree, m, 0.1 m/s, 0.1°.
    /// `time` is when the fix was taken; it goes as milliseconds since UTC midnight
    /// ("tm"), which fits the watch's 32-bit numbers, so the watch can move the fix
    /// forward by however long it spent in Bluetooth and Garmin Connect.
    public static func fix(lat: Double, lon: Double, altM: Double?, vAccM: Double?, speedMps: Double?,
                           courseDeg: Double?, hAccM: Double, time: Date? = nil) -> [String: Any] {
        var m: [String: Any] = ["t": "fx", "la": Int((lat * 100_000).rounded()), "lo": Int((Geo.normLon(lon) * 100_000).rounded()),
                                "ac": max(1, Int(hAccM.rounded()))]
        if let t = time { m["tm"] = msOfUTCDay(t) }
        if let s = speedMps, s >= 0 { m["sp"] = Int((s * 10).rounded()) }
        if let c = courseDeg, c >= 0 { m["hd"] = Int((c * 10).rounded()) }
        if let a = altM, let v = vAccM, v > 0 {
            m["al"] = Int(a.rounded())
            m["va"] = max(1, Int(v.rounded()))
        }
        return m
    }

    public static func packIndex(_ index: [String: Any], parts: Int) -> [String: Any] { ["t": "p0", "n": parts, "ix": index] }
    public static func packPart(_ i: Int, _ part: [String: Any], progress: String) -> [String: Any] {
        ["t": "pp", "i": i, "d": part, "kb": progress]
    }
    public static let packCancel: [String: Any] = ["t": "px"]

    /// Milliseconds since midnight UTC, 0 ..< 86,400,000.
    public static func msOfUTCDay(_ d: Date) -> Int {
        let ms = Int64((d.timeIntervalSince1970 * 1000).rounded(.down))
        return Int(((ms % 86_400_000) + 86_400_000) % 86_400_000)
    }
}

/// How the watch chooses between its own GPS and the phone's.
public enum SourceMode: Int, Codable, Sendable {
    case best = 0, watchFirst = 1, phoneFirst = 2

    public var label: String {
        switch self {
        case .best: return "Best fix"
        case .watchFirst: return "Watch first"
        case .phoneFirst: return "Phone first"
        }
    }
}

/// What the watch reports every 10 s.
public struct WatchStatus: Codable, Equatable, Sendable {
    public var hasPosition: Bool
    public var lat: Double, lon: Double
    public var altM: Double?
    public var gsMps: Double
    public var trackDeg: Double
    public var quality: Int
    public var source: PosSource
    /// Seconds since the watch's own last GPS fix; -1 = none since the app started.
    public var ownFixAgeS: Int
    /// How the watch picks a source, and its current error estimates in metres (nil = no fix
    /// from that source). Older watch builds don't send these.
    public var sourceMode: SourceMode?
    public var watchErrM: Int?
    public var phoneErrM: Int?
    /// The watch has turned its own GPS off because the phone is clearly better.
    public var watchGPSPaused: Bool
    /// The watch wants phone fixes right now (nil = older build: decide from ownFixAgeS).
    public var needsPhone: Bool?
    public var tracking: Bool
    public var phase: Phase
    public var cabinFt: Double?
    public var heartRate: Int
    public var origin: String, dest: String
    public var packDate: String
    public var zones: Int
    public var battery: Int
    public var received: Date

    public var position: LatLon { LatLon(lat, lon) }
    /// The watch has a good fix of its own right now.
    public var watchHasOwnGPS: Bool { ownFixAgeS >= 0 && ownFixAgeS < 10 }
    /// The phone may pause its relay: the watch doesn't need its fixes.
    public var phoneMayPause: Bool { needsPhone.map { !$0 } ?? watchHasOwnGPS }

    public init(hasPosition: Bool = false, lat: Double = 0, lon: Double = 0, altM: Double? = nil, gsMps: Double = 0,
                trackDeg: Double = 0, quality: Int = 0, source: PosSource = .watch, ownFixAgeS: Int = -1,
                sourceMode: SourceMode? = nil, watchErrM: Int? = nil, phoneErrM: Int? = nil,
                watchGPSPaused: Bool = false, needsPhone: Bool? = nil,
                tracking: Bool = false, phase: Phase = .ground, cabinFt: Double? = nil, heartRate: Int = 0,
                origin: String = "", dest: String = "", packDate: String = "", zones: Int = 0, battery: Int = 0,
                received: Date = Date()) {
        self.hasPosition = hasPosition; self.lat = lat; self.lon = lon; self.altM = altM; self.gsMps = gsMps
        self.trackDeg = trackDeg; self.quality = quality; self.source = source; self.ownFixAgeS = ownFixAgeS
        self.sourceMode = sourceMode; self.watchErrM = watchErrM; self.phoneErrM = phoneErrM
        self.watchGPSPaused = watchGPSPaused; self.needsPhone = needsPhone
        self.tracking = tracking; self.phase = phase; self.cabinFt = cabinFt; self.heartRate = heartRate
        self.origin = origin; self.dest = dest; self.packDate = packDate; self.zones = zones; self.battery = battery
        self.received = received
    }
}

/// Messages from the watch.
public enum WatchMessage: Sendable {
    case status(WatchStatus)
    case ack(part: Int, ok: Bool, message: String)
    case packRequest(origin: String, dest: String)
    case relayRequest(on: Bool)
    case tripChunk(TripChunk)

    public static func parse(_ any: Any, now: Date = Date()) -> WatchMessage? {
        guard let d = any as? [String: Any], let t = d["t"] as? String else { return nil }
        func int(_ k: String) -> Int? { (d[k] as? NSNumber)?.intValue }
        func str(_ k: String) -> String { d[k] as? String ?? "" }
        switch t {
        case "st":
            return .status(WatchStatus(
                hasPosition: int("pos") == 1,
                lat: Double(int("la") ?? 0) / 100_000, lon: Double(int("lo") ?? 0) / 100_000,
                altM: int("al").map(Double.init), gsMps: Double(int("sp") ?? 0) / 10,
                trackDeg: Double(int("hd") ?? 0) / 10, quality: int("q") ?? 0,
                source: PosSource(rawValue: int("src") ?? 0) ?? .watch, ownFixAgeS: int("own") ?? -1,
                sourceMode: int("sm").flatMap(SourceMode.init(rawValue:)),
                watchErrM: int("we").flatMap { $0 >= 0 ? $0 : nil }, phoneErrM: int("pe").flatMap { $0 >= 0 ? $0 : nil },
                watchGPSPaused: int("gp") == 1, needsPhone: int("np").map { $0 == 1 },
                tracking: int("trk") == 1, phase: Phase(rawValue: int("ph") ?? 0) ?? .ground,
                cabinFt: int("cab").map(Double.init), heartRate: int("hr") ?? 0,
                origin: str("o"), dest: str("d"), packDate: str("pd"), zones: int("nz") ?? 0,
                battery: int("bat") ?? 0, received: now))
        case "ak":
            return .ack(part: int("i") ?? 0, ok: int("ok") == 1, message: str("m"))
        case "rq":
            return .packRequest(origin: str("o"), dest: str("d"))
        case "rl":
            return .relayRequest(on: int("on") == 1)
        case "tr":
            guard let id = int("id"), let k = int("k"), let n = int("n") else { return nil }
            let rows = (d["r"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }
            let header = (d["h"] as? [String: Any]).map(TripHeader.init(dict:))
            return .tripChunk(TripChunk(id: id, index: k, count: n, header: header, rows: rows))
        default:
            return nil
        }
    }
}
