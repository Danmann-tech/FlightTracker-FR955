import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.WatchUi;

function phaseName(p as Phase) as String {
    switch (p) {
        case PHASE_CLIMB: return "CLIMB";
        case PHASE_CRUISE: return "CRUISE";
        case PHASE_DESCENT: return "DESCENT";
    }
    return "GROUND";
}

function fixBars(q as Number) as Number {
    return q >= 2 ? q : 0;  // QUALITY_POOR=2 .. QUALITY_GOOD=4; LAST_KNOWN/NOT_AVAILABLE show none
}

function metricUnits() as Boolean {
    return getApp().units == 1;
}

// ---------------------------------------------------------------- Main data
class MainView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Dc) as Void {
        var s = getApp().state;
        var v = s.estimated ? Ui.O : Ui.W;
        var metric = metricUnits();
        Ui.clear(dc);

        if (s.estimated) {
            Ui.center(dc, 34, Graphics.FONT_XTINY, Ui.O, s.routeEstimate ? "ROUTE ESTIMATE" : "NO GPS · EST");
        } else if (s.source == SRC_PHONE) {
            Ui.phone(dc, 78, 21, 0x55FF55);
            Ui.text(dc, 93, 34, Graphics.FONT_XTINY, 0x55FF55, "PHONE ±" + s.phoneAccM + " m", Graphics.TEXT_JUSTIFY_LEFT);
        } else {
            Ui.text(dc, 124, 34, Graphics.FONT_XTINY, Ui.B, phaseName(s.phase), Graphics.TEXT_JUSTIFY_RIGHT);
            Ui.bars(dc, 132, 33, fixBars(s.fixQuality), Ui.W);
        }

        var ft = (s.gpsAltM * 3.28084).toNumber();
        var m = s.gpsAltM.toNumber();
        var label = (s.estimated ? "LAST GPS ALT · " : "GPS ALT · ") + (metric ? "M" : "FT");
        Ui.center(dc, 58, Graphics.FONT_XTINY, Ui.G, label);
        Ui.center(dc, 112, Graphics.FONT_NUMBER_HOT, v, s.hasAlt ? Ui.thousands(metric ? m : ft) : "---");
        if (s.hasAlt) {
            Ui.center(dc, 136, Graphics.FONT_TINY, Ui.G, metric ? Ui.thousands(ft) + " ft" : Ui.thousands(m) + " m");
        } else if (s.routeEstimate) {
            Ui.center(dc, 136, Graphics.FONT_XTINY, Ui.G, "needs a window seat");
        }

        dc.setColor(Ui.D, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(34, 148, 226, 148);
        dc.drawLine(130, 156, 130, 212);

        var kt = (s.gsMps / 0.514444).toNumber();
        var kmh = (s.gsMps * 3.6).toNumber();
        Ui.text(dc, 84, 166, Graphics.FONT_XTINY, Ui.G, s.estimated ? "GS · EST" : (metric ? "GS · KM/H" : "GS · KT"), Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 176, 166, Graphics.FONT_XTINY, Ui.G, s.estimated ? "TRK · EST" : "TRACK", Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 84, 198, Graphics.FONT_NUMBER_MILD, v, (metric ? kmh : kt).toString(), Graphics.TEXT_JUSTIFY_CENTER);
        var trk = s.trackDeg.toNumber().format("%03d");
        Ui.text(dc, 176, 198, Graphics.FONT_NUMBER_MILD, v, trk, Graphics.TEXT_JUSTIFY_CENTER);
        var w = dc.getTextWidthInPixels(trk, Graphics.FONT_NUMBER_MILD);
        Ui.degree(dc, 176 + w / 2 + 8, 198 - Graphics.getFontAscent(Graphics.FONT_NUMBER_MILD) + 10, v);
        Ui.text(dc, 84, 216, Graphics.FONT_XTINY, Ui.G, metric ? kt.toString() + " kt" : kmh.toString() + " km/h", Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 176, 216, Graphics.FONT_XTINY, Ui.G,
                s.routeEstimate ? "route" : s.estimated ? "fix " + Ui.hhmm(s.secsSinceFix * 60) + " ago" : "true", Graphics.TEXT_JUSTIFY_CENTER);

        // "CABIN 6,800 ft" with the value in white.
        var cab = s.hasCabin ? (metric ? Ui.thousands((s.cabinFt / 3.28084).toNumber()) + " m" : Ui.thousands(s.cabinFt.toNumber()) + " ft") : "---";
        var lab = "CABIN ";
        var lw = dc.getTextWidthInPixels(lab, Graphics.FONT_XTINY);
        var x0 = 130 - (lw + dc.getTextWidthInPixels(cab, Graphics.FONT_XTINY)) / 2;
        Ui.text(dc, x0, 240, Graphics.FONT_XTINY, Ui.G, lab, Graphics.TEXT_JUSTIFY_LEFT);
        Ui.text(dc, x0 + lw, 240, Graphics.FONT_XTINY, Ui.W, cab, Graphics.TEXT_JUSTIFY_LEFT);
    }
}

// ---------------------------------------------------------------- Next zone
function zoneTitle(s as FlightState) as String {
    switch (s.nzType) {
        case ZONE_RESTRICTED: return "Restricted area";
        case ZONE_PROHIBITED: return "Prohibited area";
        case ZONE_DANGER: return "Danger area";
    }
    return s.nzSource + " " + s.nzId;
}

// Big number + small "min", centred together. minutes < 0: beyond the 2 h look-ahead.
function drawMinutes(dc as Dc, y as Number, minutes as Number) as Void {
    if (minutes < 0) {
        Ui.center(dc, y, Graphics.FONT_TINY, Ui.W, "over 2 h");
        return;
    }
    var n = minutes.toString();
    var wn = dc.getTextWidthInPixels(n, Graphics.FONT_NUMBER_HOT);
    var wm = dc.getTextWidthInPixels("min", Graphics.FONT_TINY);
    var x0 = 130 - (wn + 4 + wm) / 2;
    Ui.text(dc, x0, y, Graphics.FONT_NUMBER_HOT, Ui.W, n, Graphics.TEXT_JUSTIFY_LEFT);
    Ui.text(dc, x0 + wn + 4, y, Graphics.FONT_TINY, Ui.W, "min", Graphics.TEXT_JUSTIFY_LEFT);
}

class NextZoneView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Dc) as Void {
        var s = getApp().state;
        Ui.clear(dc);
        var date = s.hasPack ? "Data " + s.packDate : "";

        if (!s.nzValid) {
            Ui.center(dc, 36, Graphics.FONT_XTINY, Ui.G, "NEXT ZONE");
            Ui.center(dc, 112, Graphics.FONT_TINY, Ui.W, s.hasPack ? "None ahead" : "No zone pack");
            Ui.center(dc, 136, Graphics.FONT_XTINY, Ui.G, s.hasPack ? "on current track (next 2 h)" : "Tracking only, alerts off");
            if (s.hasPack) {
                Ui.center(dc, 180, Graphics.FONT_XTINY, Ui.G, s.zoneCount + " zones in pack");
            }
            Ui.center(dc, 238, Graphics.FONT_XTINY, Ui.G, date);
            return;
        }

        var line2 = s.nzName + " · " + s.nzBand;
        if (s.nzInside) {
            Ui.center(dc, 36, Graphics.FONT_XTINY, Ui.G, "CURRENT ZONE");
            dc.setColor(Ui.O, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(82, 46, 96, 30, 4);
            Ui.center(dc, 69, Graphics.FONT_TINY, Ui.K, "INSIDE");
            Ui.center(dc, 104, Graphics.FONT_TINY, Ui.O, zoneTitle(s));
            Ui.center(dc, 126, Graphics.FONT_XTINY, Ui.W, line2);
            drawMinutes(dc, 186, s.nzMinutes);
            Ui.center(dc, 208, Graphics.FONT_XTINY, Ui.G, s.nzMinutes >= 0 ? "TO EXIT · " + Ui.thousands(s.nzKm) + " km" : "TO EXIT");
        } else {
            Ui.center(dc, 36, Graphics.FONT_XTINY, s.routeEstimate ? Ui.O : Ui.G,
                      s.routeEstimate ? "NEXT · ROUTE EST." : "NEXT ZONE · " + s.nzIndex + " of " + s.nzOnRoute);
            Ui.center(dc, 68, Graphics.FONT_TINY, Ui.O, zoneTitle(s));
            Ui.center(dc, 90, Graphics.FONT_XTINY, Ui.W, line2);
            drawMinutes(dc, 152, s.nzMinutes);
            Ui.center(dc, 176, Graphics.FONT_XTINY, Ui.G, "TO ENTRY · " + Ui.thousands(s.nzKm) + " km");
            Ui.center(dc, 206, Graphics.FONT_TINY, Ui.W, s.nzInBand ? "Outside" : "Outside band");
        }
        Ui.center(dc, s.routeEstimate ? 228 : 238, Graphics.FONT_XTINY, Ui.G, s.routeEstimate ? "no notices: no GPS" : date);
    }
}

// ---------------------------------------------------------------- Track view
// North-up, route scaled to fit. Screen coordinates are cached and only
// recomputed when the route or zones change (projVersion).
class TrackView extends WatchUi.View {
    hidden const BOX_L = 28;
    hidden const BOX_R = 232;
    hidden const BOX_T = 76;
    hidden const BOX_B = 210;

    hidden var _version as Number = -1;
    hidden var _scale as Float = 1.0;   // px per degree of latitude
    hidden var _cos as Float = 1.0;
    hidden var _lat0 as Float = 0.0;
    hidden var _lon0 as Float = 0.0;
    hidden var _route as Array<Number> = [] as Array<Number>;
    hidden var _zones as Array<Array<Number> > = [] as Array<Array<Number> >;
    var near as Boolean = false;   // BACK: whole route <-> nearby (about 500 km across)

    function initialize() { View.initialize(); }

    function toggleZoom() as Void {
        near = !near;
    }

    // ---- nearby: centred on the aircraft, north up, about 500 km across.
    hidden const NEAR_KM = 500.0;

    hidden function nearXY(lat as Float, lon as Float, s as FlightState, kx as Float, k as Float) as Array<Number> {
        var dLon = Geo.nearLon(lon, s.posLon).toFloat() - s.posLon;
        return [(130 + dLon * kx * k).toNumber(), (143 - (lat - s.posLat) * 111.2 * k).toNumber()] as Array<Number>;
    }

    hidden function drawNear(dc as Dc, s as FlightState) as Void {
        var k = (BOX_R - BOX_L) / NEAR_KM;                      // px per km
        var kx = (111.2 * Math.cos(Math.toRadians(s.posLat))).toFloat();
        // Zones within reach, thinned to 2 px.
        dc.setColor(Ui.O, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        var zones = getApp().pack.zones;
        for (var z = 0; z < zones.size(); z++) {
            var zn = zones[z];
            if (Geo.distanceKm(s.posLat, s.posLon, zn.cLat, zn.cLon) - zn.radKm > NEAR_KM * 0.6) { continue; }
            var p = zn.pts;
            var fx = 0, fy = 0, lx = 0, ly = 0;
            for (var i = 0; i < p.size(); i += 2) {
                var q = nearXY(p[i] / 1000.0, (p[i + 1] / 1000.0).toFloat(), s, kx, k);
                if (i == 0) { fx = q[0]; fy = q[1]; lx = fx; ly = fy; continue; }
                var dx = q[0] - lx;
                var dy = q[1] - ly;
                if (dx * dx + dy * dy < 4 && i + 2 < p.size()) { continue; }
                dc.drawLine(lx, ly, q[0], q[1]);
                lx = q[0];
                ly = q[1];
            }
            dc.drawLine(lx, ly, fx, fy);
        }
        // Planned route, dashed.
        dc.setColor(Ui.G, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        var r = s.routePts;
        for (var i = 0; i + 3 < r.size(); i += 2) {
            var a = nearXY(r[i], r[i + 1], s, kx, k);
            var b = nearXY(r[i + 2], r[i + 3], s, kx, k);
            if ((a[0] < -200 && b[0] < -200) || (a[0] > 460 && b[0] > 460)) { continue; }
            dashed(dc, a[0], a[1], b[0], b[1]);
        }
        // Flown path: the last 200 points.
        var f = s.flownPts;
        dc.setColor(s.estimated ? Ui.O : Ui.W, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        var i0 = f.size() - 400;
        if (i0 < 0) { i0 = 0; }
        var px = 0, py = 0;
        for (var i = i0; i + 1 < f.size(); i += 2) {
            var q = nearXY(f[i], f[i + 1], s, kx, k);
            if (i > i0) { dc.drawLine(px, py, q[0], q[1]); }
            px = q[0];
            py = q[1];
        }
        dc.drawLine(px, py, 130, 143);
        dc.setPenWidth(1);
        // Nearest cities (from the cities page), by bearing and distance.
        var items = [] as Array<NearItem>;
        items.addAll(s.cities);
        if (s.cityAhead != null) { items.add(s.cityAhead as NearItem); }
        for (var i = 0; i < items.size(); i++) {
            var it = items[i];
            if (it.km > NEAR_KM / 2) { continue; }
            var a = Math.toRadians(it.bearing);
            var cx = (130 + Math.sin(a) * it.km * k).toNumber();
            var cy = (143 - Math.cos(a) * it.km * k).toNumber();
            dc.setColor(Ui.G, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(cx, cy, 4);
            var left = cx > 130;
            Ui.text(dc, left ? cx - 8 : cx + 8, cy + 6, Graphics.FONT_XTINY, Ui.G,
                    fitText(dc, it.name, Graphics.FONT_XTINY, 90), left ? Graphics.TEXT_JUSTIFY_RIGHT : Graphics.TEXT_JUSTIFY_LEFT);
        }
        Ui.plane(dc, 130, 143, s.trackDeg, s.estimated ? Ui.O : Ui.W);
        // Scale bar: 100 km.
        var len = (100 * k).toNumber();
        var x0 = 116 - len / 2;
        dc.setColor(Ui.W, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(x0, 222, x0 + len, 222);
        dc.drawLine(x0, 217, x0, 227);
        dc.drawLine(x0 + len, 217, x0 + len, 227);
        dc.setPenWidth(1);
        Ui.text(dc, x0 + len + 6, 228, Graphics.FONT_XTINY, Ui.G, "100 km", Graphics.TEXT_JUSTIFY_LEFT);
        Ui.text(dc, 126, 250, Graphics.FONT_XTINY, Ui.G, "N", Graphics.TEXT_JUSTIFY_RIGHT);
        dc.setColor(Ui.G, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([[136, 235], [131, 244], [141, 244]]);
        dc.fillRectangle(135, 243, 3, 7);
        Ui.hint(dc, Ui.BTN_BACK, Ui.W);
    }

    hidden function project(lat as Float, lon as Float) as Array<Number> {
        lon = Geo.nearLon(lon, _lon0).toFloat();  // pack longitudes are unwrapped
        return [(130 + (lon - _lon0) * _cos * _scale).toNumber(),
                ((BOX_T + BOX_B) / 2 - (lat - _lat0) * _scale).toNumber()] as Array<Number>;
    }

    hidden function rebuild(s as FlightState) as Void {
        var r = s.routePts;
        var n = r.size();
        if (n < 4) { _route = [] as Array<Number>; return; }
        var minLat = 90.0, maxLat = -90.0, minLon = 1000.0, maxLon = -1000.0;
        for (var i = 0; i < n; i += 2) {
            if (r[i] < minLat) { minLat = r[i]; }
            if (r[i] > maxLat) { maxLat = r[i]; }
            if (r[i + 1] < minLon) { minLon = r[i + 1]; }
            if (r[i + 1] > maxLon) { maxLon = r[i + 1]; }
        }
        _lat0 = (minLat + maxLat) / 2;
        _lon0 = (minLon + maxLon) / 2;
        _cos = Math.cos(Math.toRadians(_lat0)).toFloat();
        var dx = (maxLon - minLon) * _cos;
        var dy = maxLat - minLat;
        var sx = dx > 0 ? (BOX_R - BOX_L) / dx : 1000.0;
        var sy = dy > 0 ? (BOX_B - BOX_T) / dy : 1000.0;
        _scale = (sx < sy ? sx : sy).toFloat();

        _route = new [n] as Array<Number>;
        for (var i = 0; i < n; i += 2) {
            var p = project(r[i], r[i + 1]);
            _route[i] = p[0];
            _route[i + 1] = p[1];
        }
        // Zone outlines, thinned on screen: a vertex is kept only if it is
        // at least 2 px from the last kept one (thousands of vertices would
        // otherwise be drawn as thousands of lines).
        _zones = [] as Array<Array<Number> >;
        for (var z = 0; z < s.zonePolys.size(); z++) {
            var zp = s.zonePolys[z];
            var out = [] as Array<Number>;
            var lx = -1000;
            var ly = -1000;
            for (var i = 0; i < zp.size(); i += 2) {
                var p = project(zp[i] / 1000.0, (zp[i + 1] / 1000.0).toFloat());
                var ddx = p[0] - lx;
                var ddy = p[1] - ly;
                if (ddx * ddx + ddy * ddy >= 4) {
                    out.add(p[0]);
                    out.add(p[1]);
                    lx = p[0];
                    ly = p[1];
                }
            }
            if (out.size() >= 6) { _zones.add(out); }
        }
        _version = getApp().projVersion;
    }

    hidden function dashed(dc as Dc, x0 as Number, y0 as Number, x1 as Number, y1 as Number) as Void {
        var dx = x1 - x0;
        var dy = y1 - y0;
        var len = Math.sqrt(dx * dx + dy * dy);
        var steps = (len / 9).toNumber();
        for (var k = 0; k < steps; k++) {
            var a = k * 9.0 / len;
            var b = (k * 9.0 + 5.0) / len;
            dc.drawLine(x0 + dx * a, y0 + dy * a, x0 + dx * b, y0 + dy * b);
        }
    }

    function onUpdate(dc as Dc) as Void {
        var s = getApp().state;
        Ui.clear(dc);
        dc.setAntiAlias(true);
        Ui.center(dc, 36, Graphics.FONT_XTINY, Ui.G, (near ? "NEARBY · TO " : "TO ") + s.dest);
        Ui.center(dc, 60, Graphics.FONT_TINY, s.estimated ? Ui.O : Ui.W,
                  Ui.hhmm(s.timeLeftS) + " · " + Ui.thousands(s.distLeftKm.toNumber()) + " km");
        if (near) {
            if (s.routePts.size() >= 4 || s.flownPts.size() >= 2) { drawNear(dc, s); }
            return;
        }
        if (_version != getApp().projVersion) {
            // Projecting is heavy with big packs: do it in its own frame.
            rebuild(s);
            WatchUi.requestUpdate();
            return;
        }
        var n = _route.size();
        if (n < 4) {
            Ui.center(dc, 140, Graphics.FONT_XTINY, Ui.G, "No route");
            return;
        }

        // Zones
        dc.setColor(Ui.O, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        for (var z = 0; z < _zones.size(); z++) {
            var p = _zones[z];
            var m = p.size();
            for (var i = 0; i < m; i += 2) {
                var j = (i + 2) % m;
                dc.drawLine(p[i], p[i + 1], p[j], p[j + 1]);
            }
        }
        // Planned route, dashed
        dc.setColor(Ui.G, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i + 3 < n; i += 2) {
            dashed(dc, _route[i], _route[i + 1], _route[i + 2], _route[i + 3]);
        }
        // Flown path, solid
        var f = s.flownPts;
        dc.setColor(s.estimated ? Ui.O : Ui.W, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        var px = 0;
        var py = 0;
        for (var i = 0; i + 1 < f.size(); i += 2) {
            var p = project(f[i], f[i + 1]);
            if (i > 0) { dc.drawLine(px, py, p[0], p[1]); }
            px = p[0];
            py = p[1];
        }
        dc.setPenWidth(1);
        // End points and labels
        dc.setColor(Ui.G, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(_route[0], _route[1], 4);
        dc.fillCircle(_route[n - 2], _route[n - 1], 4);
        Ui.text(dc, _route[0] - 6, _route[1] + 22, Graphics.FONT_XTINY, Ui.G, s.origin, Graphics.TEXT_JUSTIFY_LEFT);
        Ui.text(dc, _route[n - 2] + 6, _route[n - 1] + 22, Graphics.FONT_XTINY, Ui.G, s.dest, Graphics.TEXT_JUSTIFY_RIGHT);
        // Aircraft
        var pos = project(s.posLat, s.posLon);
        Ui.plane(dc, pos[0], pos[1], s.trackDeg, s.estimated ? Ui.O : Ui.W);

        // Scale bar: pick a round distance that is 25–60 px long.
        var kmPerPx = 111.32 / _scale;
        var nice = [100, 200, 500, 1000, 2000, 5000];
        var km = nice[nice.size() - 1];
        for (var i = 0; i < nice.size(); i++) {
            var barPx = nice[i] / kmPerPx;
            if (barPx >= 25 && barPx <= 60) { km = nice[i]; break; }
        }
        var len = (km / kmPerPx).toNumber();
        var x0 = 116 - len / 2;
        dc.setColor(Ui.W, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(x0, 222, x0 + len, 222);
        dc.drawLine(x0, 217, x0, 227);
        dc.drawLine(x0 + len, 217, x0 + len, 227);
        dc.setPenWidth(1);
        Ui.text(dc, x0 + len + 6, 228, Graphics.FONT_XTINY, Ui.G, km + " km", Graphics.TEXT_JUSTIFY_LEFT);
        // North arrow
        Ui.text(dc, 126, 250, Graphics.FONT_XTINY, Ui.G, "N", Graphics.TEXT_JUSTIFY_RIGHT);
        dc.setColor(Ui.G, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon([[136, 235], [131, 244], [141, 244]]);
        dc.fillRectangle(135, 243, 3, 7);
    }
}
