import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

// Stage 7 pages (mock-up v5): cities, landmarks, position, local time,
// progress, you, and the flight summary.

// Small arrow pointing rel degrees from straight up.
function relArrow(dc as Dc, x as Number, y as Number, rel as Number, color as Number) as Void {
    var a = Math.toRadians(rel);
    var s = Math.sin(a);
    var c = Math.cos(a);
    var pts = [[0, -9], [6, 5], [0, 2], [-6, 5]];
    var poly = new [4];
    for (var i = 0; i < 4; i++) {
        poly[i] = [x + pts[i][0] * c - pts[i][1] * s, y + pts[i][0] * s + pts[i][1] * c];
    }
    dc.setColor(color, Graphics.COLOR_TRANSPARENT);
    dc.fillPolygon(poly);
}

// Text shortened with "." until it fits maxW pixels.
function fitText(dc as Dc, s as String, font as FontType, maxW as Number) as String {
    if (dc.getTextWidthInPixels(s, font) <= maxW) { return s; }
    var t = s;
    while (t.length() > 2 && dc.getTextWidthInPixels(t + ".", font) > maxW) {
        t = t.substring(0, t.length() - 1) as String;
    }
    return t + ".";
}

// ---------------------------------------------------------------- cities / landmarks
class NearView extends WatchUi.View {
    hidden var _cities as Boolean;

    function initialize(cities as Boolean) {
        View.initialize();
        _cities = cities;
    }

    function onUpdate(dc as Dc) as Void {
        var s = getApp().state;
        Ui.clear(dc);
        var est = s.estimated;
        var list = _cities ? s.cities : s.marks;
        var ahead = _cities ? s.cityAhead : s.markAhead;
        Ui.center(dc, 36, Graphics.FONT_XTINY, est ? Ui.O : Ui.G,
                  _cities ? (est ? "CITIES · EST." : "NEAREST CITIES") : (est ? "LANDMARKS · EST." : "LANDMARKS"));
        if (list.size() == 0) {
            Ui.center(dc, 120, Graphics.FONT_TINY, Ui.W, getApp().pack.loaded ? "None nearby" : "No zone pack");
            Ui.center(dc, 144, Graphics.FONT_XTINY, Ui.G, getApp().pack.loaded ? "within 1,500 km" : "places come with the pack");
            return;
        }
        for (var i = 0; i < list.size() && i < 3; i++) {
            var it = list[i];
            var y = 72 + i * 42;
            relArrow(dc, 44, y - 6, it.rel, est ? Ui.O : Ui.W);
            Ui.text(dc, 62, y, Graphics.FONT_TINY, Ui.W, fitText(dc, it.name, Graphics.FONT_TINY, 160), Graphics.TEXT_JUSTIFY_LEFT);
            var detail = Ui.thousands(it.km) + " km · " + compass16(it.bearing) + " · ";
            Ui.text(dc, 62, y + 18, Graphics.FONT_XTINY, Ui.G, detail, Graphics.TEXT_JUSTIFY_LEFT);
            var w = dc.getTextWidthInPixels(detail, Graphics.FONT_XTINY);
            Ui.text(dc, 62 + w, y + 18, Graphics.FONT_XTINY, Ui.W, it.rel < 0 ? "LEFT" : "RIGHT", Graphics.TEXT_JUSTIFY_LEFT);
        }
        dc.setColor(Ui.D, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(40, 194, 220, 194);
        if (ahead != null) {
            var a = ahead as NearItem;
            var line = "AHEAD · " + Ui.thousands(a.km) + " km";
            if (s.gsMps > 25.0) { line += " · " + (a.km * 1000.0 / s.gsMps / 60.0).toNumber() + " min"; }
            Ui.center(dc, 210, Graphics.FONT_XTINY, Ui.B, line);
            Ui.center(dc, 232, Graphics.FONT_TINY, Ui.W, fitText(dc, a.name, Graphics.FONT_TINY, 140));
        } else {
            Ui.center(dc, 214, Graphics.FONT_XTINY, Ui.G, "nothing major ahead");
        }
    }
}

// ---------------------------------------------------------------- position
class PositionView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Dc) as Void {
        var s = getApp().state;
        var fmt = getApp().coordFormat;
        Ui.clear(dc);
        var v = s.estimated ? Ui.O : Ui.W;
        Ui.center(dc, 36, Graphics.FONT_XTINY, s.estimated ? Ui.O : Ui.G, s.estimated ? "POSITION · EST." : "POSITION · WGS84");
        if (!getApp().tracker.hasFix()) {
            Ui.center(dc, 120, Graphics.FONT_TINY, Ui.W, "Waiting for GPS");
            return;
        }
        Ui.center(dc, 78, Graphics.FONT_MEDIUM, v, formatCoord(s.posLat, true, fmt));
        Ui.center(dc, 112, Graphics.FONT_MEDIUM, v, formatCoord(Geo.normLon(s.posLon.toDouble()).toFloat(), false, fmt));
        Ui.center(dc, 136, Graphics.FONT_XTINY, Ui.G,
                  s.posLat.format("%.5f") + ", " + Geo.normLon(s.posLon.toDouble()).format("%.5f"));
        dc.setColor(Ui.D, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(34, 148, 226, 148);
        if (s.country != null) {
            var c = s.country as String;
            Ui.center(dc, 172, Graphics.FONT_TINY, v, c.equals("") ? "Over water" : "Over " + c);
            if (s.nextCountry != null && s.nextBorderS >= 0) {
                var n = s.nextCountry as String;
                Ui.center(dc, 194, Graphics.FONT_XTINY, Ui.G,
                          "next: " + (n.equals("") ? "water" : n) + " in " + Ui.hhmm(s.nextBorderS));
            }
        }
        var ft = (s.gpsAltM * Geo.FT_PER_M).toNumber();
        Ui.center(dc, 216, Graphics.FONT_XTINY, v, s.hasAlt ? Ui.thousands(ft) + " ft · " + Ui.thousands(s.gpsAltM.toNumber()) + " m" : "altitude ---");
        if (s.estimated) {
            Ui.center(dc, 238, Graphics.FONT_XTINY, Ui.O, "no fix · " + Ui.hhmm(s.secsSinceFix * 60) + " ago");
        } else {
            Ui.bars(dc, 70, 236, fixBars(s.fixQuality), Ui.W);
            Ui.text(dc, 106, 238, Graphics.FONT_XTINY, Ui.W,
                    (s.fixQuality >= 3 ? "3-D" : "2-D") + " · " + s.secsSinceFix + " s ago", Graphics.TEXT_JUSTIFY_LEFT);
        }
    }
}

// ---------------------------------------------------------------- position source
// Both sources with their current error, which one is in use, and the setting.
class SourceView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Dc) as Void {
        var app = getApp();
        var s = app.state;
        var t = app.tracker;
        var now = app.clockMs();
        Ui.clear(dc);
        Ui.center(dc, 40, Graphics.FONT_XTINY, Ui.G, "POSITION SOURCE");
        var pe = t.phoneErrM(now);
        var we = t.watchErrM(now);
        var usePhone = s.source == SRC_PHONE && !s.estimated && pe >= 0;
        var useWatch = s.source == SRC_WATCH && !s.estimated && we >= 0;
        sourceRow(dc, 56, true, usePhone, pe, !s.phoneLink ? "not connected" : !s.relayOn ? "relay off" : "no fix",
                  t.inDoubt(false, now));
        sourceRow(dc, 104, false, useWatch, we, t.gpsPaused ? "paused" : "no fix", t.inDoubt(true, now));
        var why = s.estimated ? (s.routeEstimate ? "Route estimate" : "Estimate: no fix")
                : t.mode == MODE_BEST ? "Using the more accurate fix"
                : t.mode == MODE_WATCH_FIRST ? "Watch first" : "Phone first";
        Ui.center(dc, 172, Graphics.FONT_XTINY, s.estimated ? Ui.O : Ui.G, why);
        if (t.lastSwitchMs >= 0) {
            var m = (now - t.lastSwitchMs) / 60000;
            Ui.center(dc, 194, Graphics.FONT_XTINY, Ui.W, m < 1 ? "Switched just now" : "Switched " + m + " min ago");
        }
        var late = t.lastPhoneAgeMs;
        Ui.center(dc, 222, Graphics.FONT_XTINY, Ui.G,
                  "Watch GPS: " + (t.gpsPaused ? "paused" : "on") + (late >= 0 && pe >= 0 ? " · late " + (late / 100) / 10.0 + " s" : ""));
    }
}

// One source in a rounded box: green outline when in use.
function sourceRow(dc as Dc, y as Number, phone as Boolean, inUse as Boolean, err as Double,
                   none as String, doubt as Boolean) as Void {
    var col = inUse ? Ui.GR : Ui.D;
    dc.setColor(col, Graphics.COLOR_TRANSPARENT);
    dc.setPenWidth(2);
    dc.drawRoundedRectangle(40, y, 180, 40, 8);
    dc.setPenWidth(1);
    var x = 56;
    if (phone) {
        Ui.phone(dc, 54, y + 13, inUse ? Ui.GR : Ui.G);
        x = 72;
    }
    Ui.text(dc, x, y + 27, Graphics.FONT_TINY, inUse ? Ui.W : Ui.G, phone ? "Phone" : "Watch", Graphics.TEXT_JUSTIFY_LEFT);
    var v = err < 0 ? none : (phone ? "±" : "~") + (err + 0.5d).toNumber() + " m" + (doubt ? "?" : "");
    Ui.text(dc, 208, y + 27, err < 0 ? Graphics.FONT_XTINY : Graphics.FONT_TINY,
            inUse ? Ui.GR : Ui.G, v, Graphics.TEXT_JUSTIFY_RIGHT);
}

// ---------------------------------------------------------------- local time
function localInfo(offMin as Number, extraS as Number) as Gregorian.Info {
    var m = new Time.Moment(getApp().epochS() + extraS + offMin * 60);
    return Gregorian.utcInfo(m, Time.FORMAT_MEDIUM);
}

function sunIcon(dc as Dc, x as Number, y as Number) as Void {
    dc.setColor(0xFFFF55, Graphics.COLOR_TRANSPARENT);
    dc.fillCircle(x, y, 6);
    dc.setPenWidth(2);
    for (var i = 0; i < 8; i++) {
        var a = i * Math.PI / 4;
        dc.drawLine(x + Math.cos(a) * 9, y + Math.sin(a) * 9, x + Math.cos(a) * 12, y + Math.sin(a) * 12);
    }
    dc.setPenWidth(1);
}

class LocalTimeView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Dc) as Void {
        var s = getApp().state;
        Ui.clear(dc);
        Ui.center(dc, 36, Graphics.FONT_XTINY, Ui.G, s.hasTz ? "TIME BELOW" : "TIME (UTC)");
        var off = s.hasTz ? s.tzOffset : 0;
        var i = localInfo(off, 0);
        Ui.center(dc, 98, Graphics.FONT_NUMBER_HOT, Ui.W, (i.hour as Number).format("%02d") + ":" + (i.min as Number).format("%02d"));
        Ui.center(dc, 122, Graphics.FONT_XTINY, Ui.G, utcLabel(off) + " · " + i.day_of_week + " " + i.day + " " + i.month);
        dc.setColor(Ui.D, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(34, 134, 226, 134);
        Ui.center(dc, 154, Graphics.FONT_XTINY, Ui.G, "ARRIVAL " + s.dest);
        if (s.hasTz && s.timeLeftS > 0) {
            var a = localInfo(s.destOffset, s.timeLeftS);
            Ui.center(dc, 180, Graphics.FONT_TINY, Ui.W,
                      (a.hour as Number).format("%02d") + ":" + (a.min as Number).format("%02d") + " " + a.day_of_week + " · " + utcLabel(s.destOffset));
        } else {
            Ui.center(dc, 180, Graphics.FONT_TINY, Ui.G, "---");
        }
        dc.setColor(Ui.D, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(34, 190, 226, 190);
        if (s.sunEvent > 0) {
            sunIcon(dc, 66, 202);
            Ui.text(dc, 82, 210, Graphics.FONT_TINY, Ui.W, (s.sunEvent == 1 ? "Sunrise in " : "Sunset in ") + Ui.hhmm(s.sunInS), Graphics.TEXT_JUSTIFY_LEFT);
            Ui.center(dc, 232, Graphics.FONT_XTINY, Ui.G, "at your altitude");
        } else {
            Ui.center(dc, 214, Graphics.FONT_XTINY, Ui.G, "no sunrise/sunset in 16 h");
        }
    }
}

// ---------------------------------------------------------------- progress
class ProgressView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Dc) as Void {
        var s = getApp().state;
        Ui.clear(dc);
        Ui.center(dc, 36, Graphics.FONT_XTINY, Ui.G, "PROGRESS");
        var pct = s.routeTotalKm > 0 ? (100.0 * s.alongKm / s.routeTotalKm).toNumber() : 0;
        if (pct > 100) { pct = 100; }
        var n = pct.toString();
        var wn = dc.getTextWidthInPixels(n, Graphics.FONT_NUMBER_HOT);
        var x0 = 130 - (wn + 4 + dc.getTextWidthInPixels("%", Graphics.FONT_TINY)) / 2;
        Ui.text(dc, x0, 98, Graphics.FONT_NUMBER_HOT, Ui.W, n, Graphics.TEXT_JUSTIFY_LEFT);
        Ui.text(dc, x0 + wn + 4, 98, Graphics.FONT_TINY, Ui.W, "%", Graphics.TEXT_JUSTIFY_LEFT);
        dc.setColor(Ui.D, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(40, 110, 180, 8, 4);
        dc.setColor(Ui.B, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(40, 110, 180 * pct / 100 + 1, 8, 4);
        dc.setColor(Ui.W, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(40 + 180 * pct / 100, 114, 6);
        Ui.text(dc, 84, 144, Graphics.FONT_XTINY, Ui.G, "FLOWN · KM", Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 176, 144, Graphics.FONT_XTINY, Ui.G, "TO GO · KM", Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 84, 168, Graphics.FONT_TINY, Ui.W, Ui.thousands(s.flownKm.toNumber()), Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 176, 168, Graphics.FONT_TINY, Ui.W, s.hasDest ? Ui.thousands(s.distLeftKm.toNumber()) : "---", Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 84, 188, Graphics.FONT_XTINY, Ui.G, Ui.hhmm(s.elapsedS), Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 176, 188, Graphics.FONT_XTINY, Ui.G, s.timeLeftS > 0 ? Ui.hhmm(s.timeLeftS) : "---", Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(Ui.D, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(40, 200, 220, 200);
        var b = "BATTERY " + s.batteryPct.toNumber() + " %";
        if (s.batteryHours < 0) {
            Ui.center(dc, 218, Graphics.FONT_XTINY, Ui.W, b);
            Ui.center(dc, 236, Graphics.FONT_XTINY, Ui.G, "estimating...");
        } else {
            var ok = s.timeLeftS <= 0 || s.batteryHours * 3600 > s.timeLeftS;
            Ui.center(dc, 218, Graphics.FONT_XTINY, ok ? 0x55FF55 : Ui.O, b + " · ~" + s.batteryHours.toNumber() + " h");
            Ui.center(dc, 236, Graphics.FONT_XTINY, ok ? Ui.G : Ui.O, ok ? "lasts past landing" : "may run out first");
        }
    }
}

// ---------------------------------------------------------------- you
class YouView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Dc) as Void {
        var s = getApp().state;
        Ui.clear(dc);
        Ui.center(dc, 36, Graphics.FONT_XTINY, Ui.G, "YOU");
        Ui.text(dc, 84, 66, Graphics.FONT_XTINY, Ui.G, "HEART RATE", Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 176, 66, Graphics.FONT_XTINY, Ui.G, "SpO2", Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 84, 124, Graphics.FONT_NUMBER_HOT, s.heartRate > 0 ? Ui.W : Ui.G,
                s.heartRate > 0 ? s.heartRate.toString() : "--", Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 176, 124, Graphics.FONT_NUMBER_HOT, s.spo2 > 0 ? Ui.W : Ui.G,
                s.spo2 > 0 ? s.spo2.toString() : "--", Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 84, 146, Graphics.FONT_XTINY, Ui.G, "bpm", Graphics.TEXT_JUSTIFY_CENTER);
        Ui.text(dc, 176, 146, Graphics.FONT_XTINY, Ui.G, "%", Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(Ui.D, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(130, 56, 130, 148);
        dc.drawLine(34, 158, 226, 158);
        Ui.center(dc, 178, Graphics.FONT_XTINY, Ui.G, "CABIN ALTITUDE");
        var cab = s.hasCabin ? (metricUnits() ? Ui.thousands((s.cabinFt / Geo.FT_PER_M).toNumber()) + " m" : Ui.thousands(s.cabinFt.toNumber()) + " ft") : "---";
        Ui.center(dc, 204, Graphics.FONT_TINY, Ui.W, cab);
        if (s.spo2 > 0) {
            Ui.center(dc, 226, Graphics.FONT_XTINY, Ui.G, "SpO2 " + (s.spo2AgeS / 60) + " min ago");
        } else {
            Ui.center(dc, 226, Graphics.FONT_XTINY, Ui.O, "Pulse Ox off on watch");
        }
    }
}

// ---------------------------------------------------------------- summary
class SummaryView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc as Dc) as Void {
        var s = getApp().state;
        Ui.clear(dc);
        Ui.center(dc, 40, Graphics.FONT_XTINY, Ui.G, "FLIGHT SAVED");
        Ui.center(dc, 78, Graphics.FONT_MEDIUM, Ui.W, s.origin + " – " + s.dest);
        Ui.center(dc, 102, Graphics.FONT_XTINY, Ui.G, Ui.hhmm(s.elapsedS) + " · " + Ui.thousands(s.flownKm.toNumber()) + " km");
        dc.setColor(Ui.D, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(34, 114, 226, 114);
        Ui.center(dc, 138, Graphics.FONT_XTINY, Ui.W, "Max GPS alt " + Ui.thousands((s.maxAltM * Geo.FT_PER_M).toNumber()) + " ft");
        Ui.center(dc, 160, Graphics.FONT_XTINY, Ui.W, "Max ground speed " + (s.maxGsMps * Geo.KT_PER_MPS).toNumber() + " kt");
        Ui.center(dc, 182, Graphics.FONT_XTINY, Ui.W, s.zonesEntered + " zones · " + s.citiesPassed + " cities");
        Ui.center(dc, 204, Graphics.FONT_XTINY, Ui.W, s.countriesSeen + (s.countriesSeen == 1 ? " country" : " countries"));
        Ui.center(dc, 234, Graphics.FONT_XTINY, Ui.G, "START to exit");
        Ui.hint(dc, Ui.BTN_START, 0x55FF55);
    }
}

class SummaryDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() as Boolean { System.exit(); }
    function onBack() as Boolean { System.exit(); }
}
