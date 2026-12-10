import Toybox.Lang;
import Toybox.Math;
import Toybox.System;

// ---------------------------------------------------------------- along the route
// Position measured as km along the pack's route (the same measure the tool
// uses for borders and time zones).
class RouteAlong {
    var pts as Array<Float> = [] as Array<Float>;   // [lat, lon, ...] degrees, unwrapped
    var cum as Array<Float> = [] as Array<Float>;   // km at each point
    var totalKm as Float = 0.0;

    function initialize() {
    }

    function setRoute(p as Array<Float>) as Void {
        pts = p;
        var n = p.size() / 2;
        cum = new [n] as Array<Float>;
        var acc = 0.0;
        for (var i = 0; i < n; i++) {
            if (i > 0) { acc += Geo.distanceKm(p[2 * i - 2], p[2 * i - 1], p[2 * i], p[2 * i + 1]).toFloat(); }
            cum[i] = acc;
        }
        totalKm = acc;
    }

    // km along the route of the point nearest to (lat, lon) (flat projection
    // on the nearest segment; good to a few km, which is all we need).
    function alongKm(lat as Float, lon as Float) as Float {
        var n = pts.size() / 2;
        if (n < 2) { return 0.0; }
        var best = 1.0e12;
        var bestKm = 0.0;
        var kx = Math.cos(Math.toRadians(lat)).toFloat();
        for (var i = 0; i + 1 < n; i++) {
            var ay = pts[2 * i];
            var ax = Geo.nearLon(pts[2 * i + 1], lon).toFloat();
            var by = pts[2 * i + 2];
            var bx = Geo.nearLon(pts[2 * i + 3], ax).toFloat();
            var dx = (bx - ax) * kx;
            var dy = by - ay;
            var px = (lon - ax) * kx;
            var py = lat - ay;
            var l2 = dx * dx + dy * dy;
            var t = l2 > 0 ? (px * dx + py * dy) / l2 : 0.0;
            if (t < 0) { t = 0.0; } else if (t > 1) { t = 1.0; }
            var ex = px - t * dx;
            var ey = py - t * dy;
            var d2 = ex * ex + ey * ey;
            if (d2 < best) {
                best = d2;
                bestKm = cum[i] + t * (cum[i + 1] - cum[i]);
            }
        }
        return bestKm;
    }
}

// Point at km along the route: [lat, lon, true bearing of that segment].
function routePointAt(r as RouteAlong, km as Float) as Array<Float> {
    var n = r.pts.size() / 2;
    if (n < 2) { return [0.0, 0.0, 0.0] as Array<Float>; }
    if (km <= 0) { km = 0.0; }
    if (km >= r.totalKm) { km = r.totalKm; }
    var i = 0;
    while (i + 2 < n && r.cum[i + 1] < km) { i++; }
    var seg = r.cum[i + 1] - r.cum[i];
    var f = seg > 0 ? (km - r.cum[i]) / seg : 0.0;
    var la = r.pts[2 * i];
    var lo = r.pts[2 * i + 1];
    var lb = r.pts[2 * i + 2];
    var ob = Geo.nearLon(r.pts[2 * i + 3], lo).toFloat();
    var brg = Geo.bearing(la, lo, lb, ob).toFloat();
    return [la + f * (lb - la), Geo.normLon((lo + f * (ob - lo)).toDouble()).toFloat(), brg] as Array<Float>;
}

// Position along the planned route when there has never been a GPS fix.
// Takeoff = the cabin-pressure phase leaving "ground" (minus the 30 s the
// phase needs to settle). Speed: 160 kt at takeoff rising to 450 kt after
// 20 min; when the cabin starts its descent, the estimate jumps forward to at
// least DESCENT_KM before the destination and slows from 300 to 150 kt over
// 25 min; back on the ground it is the destination. Unit-tested.
class RouteEstimator {
    const DESCENT_KM = 230.0;
    const MIN_FLIGHT_S = 900;     // ignore "descent"/"ground" in the first 15 min
    var takeoffS as Number = -1;
    var descentS as Number = -1;
    var landedS as Number = -1;
    var alongKm as Float = 0.0;
    var gsKt as Float = 0.0;
    hidden var _lastS as Number = -1;

    function initialize() {
    }

    function active() as Boolean {
        return takeoffS >= 0;
    }

    function update(nowS as Number, phase as Phase, totalKm as Float) as Void {
        var dt = _lastS < 0 ? 0 : nowS - _lastS;
        _lastS = nowS;
        if (takeoffS < 0) {
            if (phase == PHASE_CLIMB || phase == PHASE_CRUISE) {
                takeoffS = nowS - 30;
                dt = 30;
            } else {
                gsKt = 0.0;
                return;
            }
        }
        if (landedS >= 0) {
            gsKt = 0.0;
            alongKm = totalKm;
            return;
        }
        var t = nowS - takeoffS;
        if (t > MIN_FLIGHT_S && phase == PHASE_GROUND) {
            landedS = nowS;
            alongKm = totalKm;
            gsKt = 0.0;
            return;
        }
        if (descentS < 0 && t > MIN_FLIGHT_S && phase == PHASE_DESCENT) {
            descentS = nowS;
            if (alongKm < totalKm - DESCENT_KM) { alongKm = totalKm - DESCENT_KM; }
        }
        if (descentS >= 0) {
            var f = (nowS - descentS) / 1500.0;
            gsKt = (300.0 - 150.0 * (f > 1 ? 1.0 : f)).toFloat();
        } else {
            gsKt = t < 1200 ? (160.0 + 290.0 * t / 1200.0).toFloat() : 450.0;
        }
        alongKm += (gsKt * 1.852 * dt / 3600.0).toFloat();
        if (alongKm > totalKm) { alongKm = totalKm; }
    }
}

// Value of a [[km, v], ...] segment list at km (the last entry starting at or before km).
function segmentAt(segs as Array, km as Float) as Object? {
    var v = null;
    for (var i = 0; i < segs.size(); i++) {
        var s = segs[i] as Array;
        if ((s[0] as Number) <= km) { v = s[1]; } else { break; }
    }
    return v;
}

// First entry after km whose value differs from the value at km: [km, value] or null.
function nextChange(segs as Array, km as Float) as Array? {
    var cur = segmentAt(segs, km);
    for (var i = 0; i < segs.size(); i++) {
        var s = segs[i] as Array;
        if ((s[0] as Number) > km && !(s[1] as Object).equals(cur)) { return s; }
    }
    return null;
}

// ---------------------------------------------------------------- sun
// Solar elevation (NOAA low-precision formulas, ~0.01°) for a UTC epoch time.
function sunElevation(latDeg as Float, lonDeg as Float, epochS as Number) as Float {
    var n = epochS / 86400.0d + 2440587.5d - 2451545.0d;
    var L = 280.460d + 0.9856474d * n;
    var g = Math.toRadians(357.528d + 0.9856003d * n);
    var lam = Math.toRadians(L + 1.915d * Math.sin(g) + 0.020d * Math.sin(2 * g));
    var eps = Math.toRadians(23.439d - 0.0000004d * n);
    var ra = Math.atan2(Math.cos(eps) * Math.sin(lam), Math.cos(lam));
    var dec = Math.asin(Math.sin(eps) * Math.sin(lam));
    var gmst = 18.697374558d + 24.06570982441908d * n;            // hours
    var lha = Math.toRadians(gmst * 15.0d + lonDeg) - ra;
    var lat = Math.toRadians(latDeg.toDouble());
    var s = Math.sin(lat) * Math.sin(dec) + Math.cos(lat) * Math.cos(dec) * Math.cos(lha);
    return Math.toDegrees(Math.asin(s)).toFloat();
}

// Elevation at which the sun's upper edge touches the horizon, seen from
// altM: refraction and semi-diameter (-0.833°) plus the dip of the horizon.
function sunHorizon(altM as Float) as Float {
    var a = altM > 0 ? altM : 0.0;
    return (-0.833 - 1.76 * Math.sqrt(a) / 60.0).toFloat();
}

// Next sunrise or sunset along the current track (dead reckoning), within
// maxS seconds. Returns [isSunrise, secondsFromNow] or null.
function nextSunEvent(lat as Float, lon as Float, trackDeg as Float, gsMps as Float, altM as Float,
                      nowS as Number, maxS as Number) as Array? {
    var h0 = sunHorizon(altM);
    var step = 300;
    var prevUp = sunElevation(lat, lon, nowS) > h0;
    for (var t = step; t <= maxS; t += step) {
        var p = deadReckon(lat, lon, trackDeg, gsMps, t);
        var up = sunElevation(p[0].toFloat(), p[1].toFloat(), nowS + t) > h0;
        if (up != prevUp) {
            var lo = t - step;
            var hi = t;
            while (hi - lo > 30) {
                var mid = (lo + hi) / 2;
                var q = deadReckon(lat, lon, trackDeg, gsMps, mid);
                if ((sunElevation(q[0].toFloat(), q[1].toFloat(), nowS + mid) > h0) == up) { hi = mid; } else { lo = mid; }
            }
            return [up, hi];
        }
        prevUp = up;
    }
    return null;
}

// ---------------------------------------------------------------- battery
// Forecast from the drain over the last hour (samples every 5 minutes).
class BatteryForecast {
    const EVERY_S = 300;
    const KEEP = 13;   // one hour of samples
    hidden var _t as Array<Number> = [] as Array<Number>;
    hidden var _b as Array<Float> = [] as Array<Float>;
    var percent as Float = 0.0;
    var hoursLeft as Float = -1.0;   // -1 = not known yet

    function initialize() {
    }

    function sample(nowS as Number, battery as Float) as Void {
        percent = battery;
        if (_t.size() > 0 && nowS - _t[_t.size() - 1] < EVERY_S) { return; }
        _t.add(nowS);
        _b.add(battery);
        if (_t.size() > KEEP) {
            _t = _t.slice(1, null);
            _b = _b.slice(1, null);
        }
        hoursLeft = forecast(_t, _b, battery);
    }
}

// Hours left at the drain between the first and last sample, or -1 if fewer
// than 10 minutes of data or no measurable drain.
function forecast(t as Array<Number>, b as Array<Float>, now as Float) as Float {
    var n = t.size();
    if (n < 2) { return -1.0; }
    var dtH = (t[n - 1] - t[0]) / 3600.0;
    var used = b[0] - b[n - 1];
    if (dtH < 10.0 / 60.0 || used <= 0.05) { return -1.0; }
    return (now / (used / dtH)).toFloat();
}

// ---------------------------------------------------------------- formatting
// format: 0 = degrees + decimal minutes, 1 = degrees minutes seconds, 2 = decimal degrees
function formatCoord(v as Float, isLat as Boolean, format as Number) as String {
    var hemi = isLat ? (v >= 0 ? "N" : "S") : (v >= 0 ? "E" : "W");
    var a = v < 0 ? -v : v;
    var degW = isLat ? "%02d" : "%03d";
    if (format == 2) {
        return hemi + " " + a.format(isLat ? "%08.5f" : "%09.5f") + "°";
    }
    var d = a.toNumber();
    var m = (a - d) * 60.0;
    if (format == 1) {
        var mi = m.toNumber();
        var s = ((m - mi) * 60.0 + 0.5).toNumber();
        if (s >= 60) { s -= 60; mi += 1; }
        if (mi >= 60) { mi -= 60; d += 1; }
        return hemi + " " + d.format(degW) + "°" + mi.format("%02d") + "'" + s.format("%02d") + "\"";
    }
    var mr = (m * 100.0 + 0.5).toNumber();   // hundredths of a minute
    if (mr >= 6000) { mr -= 6000; d += 1; }
    return hemi + " " + d.format(degW) + "°" + (mr / 100).format("%02d") + "." + (mr % 100).format("%02d") + "'";
}

// UTC offset in minutes → "UTC+5:30", "UTC-3", "UTC+0"
function utcLabel(offMin as Number) as String {
    var sign = offMin < 0 ? "-" : "+";
    var a = offMin < 0 ? -offMin : offMin;
    var h = a / 60;
    var m = a % 60;
    return "UTC" + sign + h + (m != 0 ? ":" + m.format("%02d") : "");
}
