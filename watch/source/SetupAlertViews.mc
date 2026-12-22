import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Timer;
import Toybox.WatchUi;

// ---------------------------------------------------------------- Setup
class SetupView extends WatchUi.View {
    hidden var _timer as Timer.Timer?;
    hidden var _tick as Number = 0;

    function initialize() { View.initialize(); }

    function onShow() as Void {
        _timer = new Timer.Timer();
        _timer.start(method(:onTick), 400, true);
    }

    function onHide() as Void {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function onTick() as Void {
        _tick++;
        if (getApp().state.downloading) { WatchUi.requestUpdate(); }
    }

    function onUpdate(dc as Dc) as Void {
        var s = getApp().state;
        Ui.clear(dc);
        Ui.center(dc, 42, Graphics.FONT_XTINY, Ui.G, "FLIGHT TRACKER");
        Ui.center(dc, 82, Graphics.FONT_MEDIUM, Ui.W, s.origin + " – " + s.dest);

        if (s.downloading && s.rxParts > 0) {
            Ui.center(dc, 132, Graphics.FONT_TINY, Ui.W, "Receiving from phone");
            dc.setColor(Ui.D, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(70, 152, 120, 8, 4);
            var w = 120 * s.rxPart / s.rxParts;
            if (w > 0) {
                dc.setColor(Ui.B, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(70, 152, w < 8 ? 8 : w, 8, 4);
            }
            Ui.center(dc, 184, Graphics.FONT_XTINY, Ui.G,
                      s.rxKb.equals("") ? "part " + s.rxPart + " of " + s.rxParts : s.rxKb);
            Ui.center(dc, 234, Graphics.FONT_XTINY, Ui.W, "BACK to cancel");
            Ui.hint(dc, Ui.BTN_BACK, Ui.W);
            return;
        }
        if (s.downloading) {
            Ui.center(dc, 134, Graphics.FONT_TINY, Ui.W, "Downloading zones");
            var lit = _tick % 6;
            for (var i = 0; i < 5; i++) {
                dc.setColor(i < lit ? Ui.B : Ui.D, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(102 + i * 14, 158, 4);
            }
            var pr = getApp().pack.progress;
            Ui.center(dc, 192, Graphics.FONT_XTINY, Ui.G, pr.equals("") ? "via phone" : "via phone · " + pr);
            Ui.center(dc, 234, Graphics.FONT_XTINY, Ui.W, "BACK to cancel");
            Ui.hint(dc, Ui.BTN_BACK, Ui.W);
            return;
        }

        if (s.hasPack) {
            Ui.center(dc, 106, Graphics.FONT_XTINY, Ui.G, Ui.thousands(s.routeKm.toNumber()) + " km great circle");
            if (s.packFromPhone) {
                Ui.center(dc, 142, Graphics.FONT_TINY, Ui.W, "Pack from phone");
                Ui.center(dc, 164, Graphics.FONT_XTINY, Ui.G, s.zoneCount + " zones · data " + s.packDate);
            } else {
                Ui.center(dc, 144, Graphics.FONT_TINY, Ui.W, s.zoneCount + " zones loaded");
                Ui.center(dc, 166, Graphics.FONT_XTINY, Ui.G, "Data " + s.packDate);
            }
        } else {
            Ui.center(dc, 116, Graphics.FONT_TINY, Ui.O, "No zone pack");
            Ui.center(dc, 140, Graphics.FONT_XTINY, Ui.W, "Tracking only, alerts off");
            if (!s.lastError.equals("")) {
                Ui.center(dc, 162, Graphics.FONT_XTINY, Ui.G, s.lastError);
            }
        }
        if (s.source == SRC_PHONE && getApp().tracker.phoneRecent()) {
            Ui.phone(dc, 76, 186, 0x55FF55);
            Ui.text(dc, 92, 200, Graphics.FONT_TINY, Ui.W, "Phone GPS", Graphics.TEXT_JUSTIFY_LEFT);
            Ui.center(dc, 234, Graphics.FONT_XTINY, Ui.W, "START to begin");
        } else if (s.fixQuality < 2) {
            Ui.center(dc, 196, Graphics.FONT_TINY, Ui.O, "No GPS yet");
            Ui.center(dc, 216, Graphics.FONT_XTINY, Ui.G, "a window seat helps");
            Ui.center(dc, 238, Graphics.FONT_XTINY, Ui.W, "START to begin");
        } else {
            Ui.text(dc, 124, 200, Graphics.FONT_TINY, Ui.W, "GPS", Graphics.TEXT_JUSTIFY_RIGHT);
            Ui.bars(dc, 132, 198, fixBars(s.fixQuality), Ui.W);
            Ui.center(dc, 234, Graphics.FONT_XTINY, Ui.W, "START to begin");
        }
        Ui.hint(dc, Ui.BTN_START, 0x55FF55);
    }
}

// ---------------------------------------------------------------- Alerts
enum AlertKind {
    ALERT_AHEAD,
    ALERT_ENTRY,
    ALERT_EXIT,
    ALERT_GPS_LOST
}

class AlertInfo {
    var kind as AlertKind;
    var zoneType as ZoneType = ZONE_ADVISORY;
    var source as String = "";   // EASA, FAA, OpenAIP, EXAMPLE
    var id as String = "";       // CZIB-XXXX, or area name for R/P/D
    var name as String = "";     // FIR XXXX
    var band as String = "";     // all levels, SFC–FL260
    var minutes as Number = 0;   // ahead: time to entry; entry: time to exit; exit: time inside
    var km as Number = 0;
    var dataDate as String = "";
    var trackDeg as Number = 0;
    var gsKt as Number = 0;
    var lastFixS as Number = 0;
    var phone as Boolean = false;   // GPS lost: the fixes came from the phone

    function initialize(k as AlertKind) { kind = k; }
}

function hm(minutes as Number) as String {
    return minutes >= 60 ? (minutes / 60) + " h " + (minutes % 60) + " min" : minutes + " min";
}

class AlertView extends WatchUi.View {
    hidden var _a as AlertInfo;
    hidden var _timer as Timer.Timer?;

    function initialize(a as AlertInfo) {
        View.initialize();
        _a = a;
    }

    function onShow() as Void {
        _timer = new Timer.Timer();
        _timer.start(method(:autoClose), 120000, false);  // closes itself after 2 min
    }

    function onHide() as Void {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function autoClose() as Void {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }

    hidden function band(dc as Dc, color as Number, label as String) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(0, 0, 260, 64);
        Ui.center(dc, 50, Graphics.FONT_XTINY, Ui.K, label);
    }

    hidden function isAdvisory() as Boolean {
        return _a.zoneType == ZONE_ADVISORY;
    }

    hidden function kindWord() as String {
        switch (_a.zoneType) {
            case ZONE_RESTRICTED: return "restricted area";
            case ZONE_PROHIBITED: return "prohibited area";
            case ZONE_DANGER: return "danger area";
        }
        return "advisory area";
    }

    function onUpdate(dc as Dc) as Void {
        var a = _a;
        Ui.clear(dc);
        var detail = a.name + " · " + a.band;
        switch (a.kind) {
            case ALERT_AHEAD:
                band(dc, Ui.O, isAdvisory() ? "ADVISORY AREA AHEAD" : "AREA AHEAD");
                drawMinutes(dc, 132, a.minutes);
                Ui.center(dc, 162, Graphics.FONT_TINY, Ui.O, isAdvisory() ? a.source + " " + a.id : a.id);
                Ui.center(dc, 184, Graphics.FONT_XTINY, Ui.W, isAdvisory() ? detail : kindWord() + " · " + a.band);
                Ui.center(dc, 204, Graphics.FONT_XTINY, Ui.G, "about " + Ui.thousands(a.km) + " km ahead");
                Ui.center(dc, 226, Graphics.FONT_XTINY, Ui.G, "Data " + a.dataDate);
                break;
            case ALERT_ENTRY:
                band(dc, Ui.O, "ENTERING AREA");
                if (isAdvisory()) {
                    Ui.center(dc, 96, Graphics.FONT_TINY, Ui.W, "Area covered by");
                    Ui.center(dc, 122, Graphics.FONT_TINY, Ui.W, a.source + " advisory");
                } else {
                    Ui.center(dc, 96, Graphics.FONT_TINY, Ui.W, "Entering");
                    Ui.center(dc, 122, Graphics.FONT_TINY, Ui.W, kindWord());
                }
                Ui.center(dc, 156, Graphics.FONT_MEDIUM, Ui.O, a.id);
                Ui.center(dc, 180, Graphics.FONT_XTINY, Ui.W, isAdvisory() ? detail : a.band + " · " + a.source);
                if (a.minutes >= 0) {
                    Ui.center(dc, 202, Graphics.FONT_XTINY, Ui.G, "Exit in about " + hm(a.minutes));
                } else {
                    Ui.center(dc, 202, Graphics.FONT_XTINY, Ui.G, "Exit time on next-zone page");
                }
                Ui.center(dc, 224, Graphics.FONT_XTINY, Ui.G, "Data from " + a.dataDate);
                break;
            case ALERT_EXIT:
                band(dc, Ui.B, "LEFT AREA");
                Ui.center(dc, 96, Graphics.FONT_TINY, Ui.W, isAdvisory() ? "Left area covered" : "Left");
                Ui.center(dc, 122, Graphics.FONT_TINY, Ui.W, isAdvisory() ? "by " + a.source + " advisory" : kindWord());
                Ui.center(dc, 156, Graphics.FONT_MEDIUM, Ui.B, a.id);
                Ui.center(dc, 184, Graphics.FONT_XTINY, Ui.G, "Inside for " + hm(a.minutes));
                Ui.center(dc, 208, Graphics.FONT_XTINY, Ui.G, "Data from " + a.dataDate);
                break;
            case ALERT_GPS_LOST:
                if (a.phone) {
                    band(dc, Ui.G, "PHONE GPS LOST");
                    Ui.center(dc, 100, Graphics.FONT_TINY, Ui.W, "No fixes from phone");
                    Ui.center(dc, 126, Graphics.FONT_TINY, Ui.W, "for " + a.lastFixS + " s");
                    Ui.center(dc, 160, Graphics.FONT_XTINY, Ui.O, "Position is now an estimate");
                    Ui.center(dc, 184, Graphics.FONT_XTINY, Ui.G, "Check the phone is at");
                    Ui.center(dc, 204, Graphics.FONT_XTINY, Ui.G, "the window and unlocked");
                    break;
                }
                band(dc, Ui.G, "GPS SIGNAL LOST");
                Ui.center(dc, 98, Graphics.FONT_TINY, Ui.W, "Position is now");
                Ui.center(dc, 124, Graphics.FONT_TINY, Ui.O, "an estimate");
                Ui.center(dc, 154, Graphics.FONT_XTINY, Ui.W,
                          "from " + a.trackDeg.format("%03d") + "° at " + a.gsKt + " kt");
                Ui.center(dc, 176, Graphics.FONT_XTINY, Ui.G, "last fix " + Ui.hhmm(a.lastFixS * 60) + " ago");
                Ui.center(dc, 198, Graphics.FONT_XTINY, Ui.G, "Window seat helps");
                Ui.center(dc, 220, Graphics.FONT_XTINY, Ui.G, "Alerts use the estimate");
                break;
        }
        Ui.hint(dc, Ui.BTN_BACK, Ui.W);
    }
}
