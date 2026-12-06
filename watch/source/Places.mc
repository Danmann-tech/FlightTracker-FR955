import Toybox.Lang;
import Toybox.Math;

// Cities and landmarks from the pack: [name, kind, latM, lonM, extra] rows,
// kept as parallel arrays (far less memory than one object per place).
// kind: c city, C capital, m mountain, r river point, l lake, i island,
// k cape, w waterfall, g region.
class Places {
    var names as Array<String> = [] as Array<String>;
    var kinds as Array<String> = [] as Array<String>;
    var lat as Array<Float> = [] as Array<Float>;
    var lon as Array<Float> = [] as Array<Float>;

    function initialize() {
    }

    function addRows(rows as Array) as Void {
        for (var i = 0; i < rows.size(); i++) {
            var r = rows[i] as Array;
            names.add(r[0] as String);
            kinds.add(r[1] as String);
            lat.add((r[2] as Number) / 1000.0);
            lon.add((r[3] as Number) / 1000.0);
        }
    }

    function size() as Number {
        return names.size();
    }

    function isCity(i as Number) as Boolean {
        var k = kinds[i];
        return k.equals("c") || k.equals("C");
    }
}

// One row of the cities or landmarks list.
class NearItem {
    var name as String;
    var km as Number;
    var bearing as Number;   // true, degrees
    var rel as Number;       // relative to track, -180..180 (negative = left)

    function initialize(n as String, k as Number, b as Number, r as Number) {
        name = n;
        km = k;
        bearing = b;
        rel = r;
    }
}

const AHEAD_DEG = 30;        // "ahead" = within ±30° of the track
const AHEAD_MAX_KM = 1500;

function relBearing(bearing as Numeric, trackDeg as Numeric) as Number {
    var r = (bearing - trackDeg).toNumber() % 360;
    if (r > 180) { r -= 360; }
    if (r < -180) { r += 360; }
    return r;
}

function compass16(deg as Numeric) as String {
    var names = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"];
    var i = ((deg.toFloat() + 11.25) / 22.5).toNumber() % 16;
    if (i < 0) { i += 16; }
    return names[i];
}

// The n nearest places of one group (cities or landmarks), one per name (river
// points share a name), plus the nearest one ahead. Returns [list, ahead or null].
function nearestPlaces(p as Places, wantCities as Boolean, lat as Float, lon as Float,
                       trackDeg as Float, n as Number) as Array {
    var bestIdx = [] as Array<Number>;
    var bestKm = [] as Array<Float>;
    var aheadIdx = -1;
    var aheadKm = 1.0e9;
    var count = p.size();
    for (var i = 0; i < count; i++) {
        if (p.isCity(i) != wantCities) { continue; }
        var d = Geo.distanceKm(lat, lon, p.lat[i], Geo.nearLon(p.lon[i], lon)).toFloat();
        // Insert into the sorted top list, one entry per name.
        var dup = -1;
        for (var k = 0; k < bestIdx.size(); k++) {
            if (p.names[bestIdx[k]].equals(p.names[i])) { dup = k; break; }
        }
        if (dup >= 0) {
            if (d >= bestKm[dup]) { continue; }
            bestIdx.remove(bestIdx[dup]);
            bestKm = removeAt(bestKm, dup);
        }
        var pos = bestKm.size();
        while (pos > 0 && bestKm[pos - 1] > d) { pos--; }
        if (pos < n + 4) {   // keep a few spare so duplicates don't empty the list
            bestIdx = insertAt(bestIdx, pos, i) as Array<Number>;
            bestKm = insertAtF(bestKm, pos, d);
            if (bestIdx.size() > n + 4) {
                bestIdx = bestIdx.slice(0, n + 4);
                bestKm = bestKm.slice(0, n + 4);
            }
        }
        if (d < aheadKm && d <= AHEAD_MAX_KM) {
            var b = Geo.bearing(lat, lon, p.lat[i], p.lon[i]);
            var r = relBearing(b, trackDeg);
            if (r <= AHEAD_DEG && r >= -AHEAD_DEG && d > 20) {
                aheadIdx = i;
                aheadKm = d;
            }
        }
    }
    var out = [] as Array<NearItem>;
    for (var k = 0; k < bestIdx.size() && out.size() < n; k++) {
        var i = bestIdx[k];
        var b = Geo.bearing(lat, lon, p.lat[i], p.lon[i]);
        out.add(new NearItem(p.names[i], bestKm[k].toNumber(), b.toNumber(), relBearing(b, trackDeg)));
    }
    var ahead = null;
    if (aheadIdx >= 0) {
        var b = Geo.bearing(lat, lon, p.lat[aheadIdx], p.lon[aheadIdx]);
        ahead = new NearItem(p.names[aheadIdx], aheadKm.toNumber(), b.toNumber(), relBearing(b, trackDeg));
    }
    return [out, ahead];
}

function insertAt(a as Array<Number>, pos as Number, v as Number) as Array<Number> {
    var out = a.slice(0, pos);
    out.add(v);
    out.addAll(a.slice(pos, null));
    return out;
}

function insertAtF(a as Array<Float>, pos as Number, v as Float) as Array<Float> {
    var out = a.slice(0, pos);
    out.add(v);
    out.addAll(a.slice(pos, null));
    return out;
}

function removeAt(a as Array<Float>, pos as Number) as Array<Float> {
    var out = a.slice(0, pos);
    out.addAll(a.slice(pos + 1, null));
    return out;
}
