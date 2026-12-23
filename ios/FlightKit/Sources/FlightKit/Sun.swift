import Foundation

/// Sun position (NOAA approximation, good to a fraction of a degree).
public enum Sun {
    /// Elevation and true azimuth in degrees.
    public static func position(at date: Date, _ p: LatLon) -> (elevation: Double, azimuth: Double) {
        let jd = date.timeIntervalSince1970 / 86400 + 2440587.5
        let n = jd - 2451545.0
        let L = (280.460 + 0.9856474 * n).truncatingRemainder(dividingBy: 360)
        let g = Geo.rad((357.528 + 0.9856003 * n).truncatingRemainder(dividingBy: 360))
        let lambda = Geo.rad(L + 1.915 * sin(g) + 0.020 * sin(2 * g))
        let eps = Geo.rad(23.439 - 0.0000004 * n)
        let ra = atan2(cos(eps) * sin(lambda), cos(lambda))
        let dec = asin(sin(eps) * sin(lambda))
        let gmst = (18.697374558 + 24.06570982441908 * n).truncatingRemainder(dividingBy: 24)
        let lst = Geo.rad(gmst * 15 + Geo.normLon(p.lon))
        let ha = lst - ra
        let lat = Geo.rad(p.lat)
        let el = asin(sin(lat) * sin(dec) + cos(lat) * cos(dec) * cos(ha))
        let az = atan2(-sin(ha), tan(dec) * cos(lat) - sin(lat) * cos(ha))
        return (Geo.deg(el), (Geo.deg(az) + 360).truncatingRemainder(dividingBy: 360))
    }
}

public extension Sun {
    /// The point where the sun is overhead (latitude = declination), for drawing day and night.
    static func subsolar(at date: Date) -> LatLon {
        let jd = date.timeIntervalSince1970 / 86400 + 2440587.5
        let n = jd - 2451545.0
        let L = (280.460 + 0.9856474 * n).truncatingRemainder(dividingBy: 360)
        let g = Geo.rad((357.528 + 0.9856003 * n).truncatingRemainder(dividingBy: 360))
        let lambda = Geo.rad(L + 1.915 * sin(g) + 0.020 * sin(2 * g))
        let eps = Geo.rad(23.439 - 0.0000004 * n)
        let ra = atan2(cos(eps) * sin(lambda), cos(lambda))
        let dec = asin(sin(eps) * sin(lambda))
        let gmst = (18.697374558 + 24.06570982441908 * n).truncatingRemainder(dividingBy: 24)
        return LatLon(Geo.deg(dec), Geo.normLon(Geo.deg(ra) - gmst * 15))
    }
}
