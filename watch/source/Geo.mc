import Toybox.Lang;
import Toybox.Math;

// Spherical geometry (same model as tools/zonepack/geo.py). Degrees in,
// km out. Doubles inside: Float alone loses metres over long distances.
module Geo {
    const R_KM = 6371.0088d;
    const KT_PER_MPS = 1.943844;
    const FT_PER_M = 3.28084;

    function distanceKm(lat1 as Numeric, lon1 as Numeric, lat2 as Numeric, lon2 as Numeric) as Double {
        var p1 = Math.toRadians(lat1.toDouble());
        var p2 = Math.toRadians(lat2.toDouble());
        var dp = p2 - p1;
        var dl = Math.toRadians((lon2 - lon1).toDouble());
        var s1 = Math.sin(dp / 2);
        var s2 = Math.sin(dl / 2);
        var h = s1 * s1 + Math.cos(p1) * Math.cos(p2) * s2 * s2;
        if (h > 1.0d) { h = 1.0d; }
        return 2 * R_KM * Math.asin(Math.sqrt(h));
    }

    // Initial true bearing, degrees [0, 360).
    function bearing(lat1 as Numeric, lon1 as Numeric, lat2 as Numeric, lon2 as Numeric) as Double {
        var p1 = Math.toRadians(lat1.toDouble());
        var p2 = Math.toRadians(lat2.toDouble());
        var dl = Math.toRadians((lon2 - lon1).toDouble());
        var y = Math.sin(dl) * Math.cos(p2);
        var x = Math.cos(p1) * Math.sin(p2) - Math.sin(p1) * Math.cos(p2) * Math.cos(dl);
        var b = Math.toDegrees(Math.atan2(y, x));
        return b < 0 ? b + 360.0d : b;
    }

    // Point reached after distKm along bearingDeg. Returns [lat, lon] (lon in ±180).
    function destination(lat as Numeric, lon as Numeric, bearingDeg as Numeric, distKm as Numeric) as Array<Double> {
        var p1 = Math.toRadians(lat.toDouble());
        var l1 = Math.toRadians(lon.toDouble());
        var b = Math.toRadians(bearingDeg.toDouble());
        var d = distKm.toDouble() / R_KM;
        var p2 = Math.asin(Math.sin(p1) * Math.cos(d) + Math.cos(p1) * Math.sin(d) * Math.cos(b));
        var l2 = l1 + Math.atan2(Math.sin(b) * Math.sin(d) * Math.cos(p1), Math.cos(d) - Math.sin(p1) * Math.sin(p2));
        return [Math.toDegrees(p2), normLon(Math.toDegrees(l2))] as Array<Double>;
    }

    function normLon(lon as Double) as Double {
        while (lon > 180.0d) { lon -= 360.0d; }
        while (lon < -180.0d) { lon += 360.0d; }
        return lon;
    }

    // lon shifted by a multiple of 360 to lie within 180 of ref (pack longitudes are unwrapped).
    function nearLon(lon as Numeric, ref as Numeric) as Double {
        var l = lon.toDouble();
        var r = ref.toDouble();
        while (l - r > 180.0d) { l -= 360.0d; }
        while (r - l > 180.0d) { l += 360.0d; }
        return l;
    }

    // ISA pressure altitude in feet from static pressure in Pa.
    function pressureAltFt(pa as Numeric) as Float {
        return (145366.45d * (1.0d - Math.pow(pa.toDouble() / 101325.0d, 0.190284d))).toFloat();
    }
}
