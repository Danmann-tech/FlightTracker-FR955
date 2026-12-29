import Foundation

public enum GPX {
    /// GPX 1.1 track of a trip record, one segment per position source run.
    public static func make(_ t: TripRecord) -> String {
        let iso = ISO8601DateFormatter()
        var s = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Flight Tracker companion" xmlns="http://www.topografix.com/GPX/1/1">
          <metadata><name>\(esc(t.header.origin)) to \(esc(t.header.dest))</name><time>\(iso.string(from: t.startDate))</time></metadata>
          <trk><name>\(esc(t.header.origin))–\(esc(t.header.dest))</name>

        """
        var current: PosSource?
        for smp in t.samples {
            if smp.source != current {
                if current != nil { s += "    </trkseg>\n" }
                s += "    <trkseg><!-- \(smp.source.label) -->\n"
                current = smp.source
            }
            let ele = String(format: "%.0f", Double(smp.altFt) / Geo.ftPerM)
            s += "      <trkpt lat=\"\(String(format: "%.4f", smp.lat))\" lon=\"\(String(format: "%.4f", Geo.normLon(smp.lon)))\">"
            s += "<ele>\(ele)</ele><time>\(iso.string(from: t.date(of: smp)))</time></trkpt>\n"
        }
        if current != nil { s += "    </trkseg>\n" }
        s += "  </trk>\n</gpx>\n"
        return s
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// The first zone ahead along the current track (same idea as the watch's alert engine,
/// but only for display: the phone never alerts).
public struct ZoneAhead: Equatable, Sendable {
    public var zone: Zone
    public var inside: Bool
    public var minutes: Int        // to entry (0 when inside)
    public var km: Int
    public var minutesInside: Int? // along the current track

    public static func find(zones: [Zone], from p: LatLon, trackDeg: Double, gsMps: Double,
                            lookaheadMin: Double = 60, stepKm: Double = 5) -> ZoneAhead? {
        guard !zones.isEmpty else { return nil }
        let speedKmMin = max(gsMps, 120) * 0.06
        let maxKm = speedKmMin * lookaheadMin
        func zoneAt(_ q: LatLon) -> Zone? { zones.first { Geo.inside(q, ring: $0.ring) } }
        if let z = zoneAt(p) {
            var km = stepKm
            while km <= maxKm * 3, let zz = zoneAt(Geo.destination(p, bearing: trackDeg, km: km)), zz.id == z.id { km += stepKm }
            return ZoneAhead(zone: z, inside: true, minutes: 0, km: 0, minutesInside: Int(km / speedKmMin))
        }
        var km = stepKm
        while km <= maxKm {
            if let z = zoneAt(Geo.destination(p, bearing: trackDeg, km: km)) {
                var exit = km
                while exit <= km + maxKm * 3, let zz = zoneAt(Geo.destination(p, bearing: trackDeg, km: exit)), zz.id == z.id { exit += stepKm }
                return ZoneAhead(zone: z, inside: false, minutes: Int((km / speedKmMin).rounded()), km: Int(km.rounded()),
                                 minutesInside: Int(((exit - km) / speedKmMin).rounded()))
            }
            km += stepKm
        }
        return nil
    }
}

public enum Fmt {
    /// "1:08"
    public static func hmm(_ seconds: Int) -> String { "\(seconds / 3600):" + String(format: "%02d", (seconds % 3600) / 60) }
    /// "37 min" or "1 h 05 min"
    public static func duration(_ seconds: Int) -> String {
        let m = max(0, seconds) / 60
        return m >= 60 ? "\(m / 60) h " + String(format: "%02d", m % 60) + " min" : "\(m) min"
    }
    /// "8.4 MB" or "108 MB"
    public static func megabytes(_ mb: Double) -> String { String(format: mb < 10 ? "%.1f MB" : "%.0f MB", mb) }
    public static func thousands(_ n: Int) -> String { n.formatted(.number.grouping(.automatic)) }
}
