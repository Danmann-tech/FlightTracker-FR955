import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Debug builds only: open a given screen at launch, for simulator screenshots.
// 0 = normal start. Release builds always start normally.
const DEBUG_SCREEN = 0;

// Debug builds only: fetch the pack from here instead of the URL setting
// (the simulator can reach http://localhost). Empty = use the setting.
const DEBUG_PACK_URL = "";

(:debug)
function debugPackUrl() as String { return DEBUG_PACK_URL; }

(:release)
function debugPackUrl() as String { return ""; }

(:debug)
function debugInitialView(app as FlightApp) as [WatchUi.Views, WatchUi.InputDelegates]? {
    var s = app.state;
    System.println("debug screen " + DEBUG_SCREEN);
    if (DEBUG_SCREEN != 0) {
        s.fillDemoTracking();
        if (!s.hasPack) { s.fillDemoPack(); app.projVersion++; }
    }
    switch (DEBUG_SCREEN) {
        case 1: return [new MainView(), new PageDelegate(0)];
        case 2: s.estimated = true; s.secsSinceFix = 134; return [new MainView(), new PageDelegate(0)];
        case 3: return [new NextZoneView(), new PageDelegate(1)];
        case 4: s.nzInside = true; s.nzMinutes = 14; s.nzKm = 112; return [new NextZoneView(), new PageDelegate(1)];
        case 5: return [new TrackView(), new PageDelegate(2)];
        case 6: return [new AlertView(demoAlert(ALERT_AHEAD, 30, 240)), new AlertDelegate()];
        case 7: return [new AlertView(demoAlert(ALERT_ENTRY, 48, 0)), new AlertDelegate()];
        case 8: return [new AlertView(demoAlert(ALERT_EXIT, 72, 0)), new AlertDelegate()];
        case 9: return [new AlertView(demoAlert(ALERT_GPS_LOST, 0, 0)), new AlertDelegate()];
        case 10: s.downloading = true; return [new SetupView(), new SetupDelegate()];
        case 11: s.nzValid = false; return [new NextZoneView(), new PageDelegate(1)];
        case 13: return [new MapPageView(), new PageDelegate(3)];
        case 14: app.tracking = true; app.recorder.start(); System.println("recording " + app.recorder.isRecording()); return [new MainView(), new PageDelegate(0)];
        case 15: app.startDownload(); return [new SetupView(), new SetupDelegate()];
        case 16: new DebugFlight(app).start(); return [new TrackView(), new PageDelegate(2)];
        case 17: s.fillDemoExtras(); return [new NearView(true), new PageDelegate(3)];
        case 18: s.fillDemoExtras(); return [new NearView(false), new PageDelegate(4)];
        case 19: s.fillDemoExtras(); return [new PositionView(), new PageDelegate(5)];
        case 20: s.fillDemoExtras(); return [new LocalTimeView(), new PageDelegate(6)];
        case 21: s.fillDemoExtras(); return [new ProgressView(), new PageDelegate(7)];
        case 22: s.fillDemoExtras(); return [new YouView(), new PageDelegate(8)];
        case 23: s.fillDemoExtras(); return [new SummaryView(), new SummaryDelegate()];
        case 24: startReplay(app); return [new NextZoneView(), new PageDelegate(1)];
        case 25: var dv = new DisclaimerView(true); return [dv, new DisclaimerDelegate(dv)];
        case 26: var dv2 = new DisclaimerView(true); dv2.page = 1; return [dv2, new DisclaimerDelegate(dv2)];
        case 27: var dv3 = new DisclaimerView(true); dv3.page = 2; return [dv3, new DisclaimerDelegate(dv3)];
        case 28: var dv4 = new DisclaimerView(true); dv4.page = 3; return [dv4, new DisclaimerDelegate(dv4)];
        case 29: var tv = new TrackView(); tv.near = true; return [tv, new PageDelegate(2)];
        case 12: s.hasPack = false; s.lastError = "Phone not connected (-104)"; s.fixQuality = 2; return [new SetupView(), new SetupDelegate()];
    }
    return null;
}

(:release)
function debugInitialView(app as FlightApp) as [WatchUi.Views, WatchUi.InputDelegates]? {
    return null;
}

// Debug case 16: fly the stored pack's route at 480 kt, 30 simulated seconds
// per 200 ms tick, with the real engine settings, and log timing and alerts.
(:debug)
class DebugFlight {
    hidden var _app as FlightApp;
    hidden var _timer as Timer.Timer = new Timer.Timer();
    hidden var _t as Number = 0;
    hidden var _lat as Float = 0.0;
    hidden var _lon as Float = 0.0;
    hidden var _maxMs as Number = 0;
    hidden var _calls as Number = 0;

    function initialize(app as FlightApp) {
        _app = app;
    }

    function start() as Void {
        var r = _app.pack.route;
        if (r.size() < 4) { System.println("no stored pack"); return; }
        _lat = r[0] / 1000.0;
        _lon = r[1] / 1000.0;
        _app.tracker.simulated = true;
        _timer.start(method(:step), 200, true);
    }

    function step() as Void {
        var s = _app.state;
        var gs = 480.0 / Geo.KT_PER_MPS;
        var brg = Geo.bearing(_lat, _lon, s.destLat, s.destLon).toFloat();
        var p = deadReckon(_lat, _lon, brg, gs, 30);
        _lat = p[0].toFloat();
        _lon = p[1].toFloat();
        _t += 30;
        s.posLat = _lat; s.posLon = _lon; s.trackDeg = brg; s.gsMps = gs;
        var t0 = System.getTimer();
        var ev = _app.engine.update(_lat, _lon, brg, gs, 37000.0, true, _t);
        var ms = System.getTimer() - t0;
        _calls++;
        if (ms > _maxMs) { _maxMs = ms; }
        for (var i = 0; i < ev.size(); i++) {
            System.println("t=" + _t / 60 + " min: alert kind " + ev[i].kind + " " + ev[i].source + " " + ev[i].id + " min=" + ev[i].minutes);
        }
        if (_calls % 50 == 0) {
            var c = s.cities.size() > 0 ? s.cities[0].name + " " + s.cities[0].km + " km " + (s.cities[0].rel < 0 ? "L" : "R") : "-";
            var m = s.marks.size() > 0 ? s.marks[0].name + " " + s.marks[0].km : "-";
            System.println("t=" + _t / 60 + " min: over " + s.country + ", next " + s.nextCountry + " in " + s.nextBorderS / 60
                           + " min, tz " + s.tzOffset + ", along " + s.alongKm.toNumber() + "/" + s.routeTotalKm.toNumber()
                           + ", city " + c + ", mark " + m + ", sun " + s.sunEvent + " in " + s.sunInS / 60 + " min");
        }
        if (_calls % 100 == 0) {
            System.println("calls " + _calls + " max " + _maxMs + " ms, memory " + System.getSystemStats().usedMemory);
        }
        if (Geo.distanceKm(_lat, _lon, s.destLat, s.destLon) < 30 || _calls > 1400) {
            _timer.stop();
            System.println("done: calls " + _calls + " max " + _maxMs + " ms");
        }
    }
}

const DEBUG_TIMING = false;   // print how long the place and sun searches take

(:debug)
function debugTiming(what as String, ms as Number) as Void {
    if (DEBUG_TIMING) { System.println("timing " + what + " " + ms + " ms"); }
}

(:release)
function debugTiming(what as String, ms as Number) as Void {
}

// Debug log line with the (replay) clock: "[mmm:ss] text".
(:debug)
function debugLog(text as String) as Void {
    var t = getApp().replayMs >= 0 ? getApp().replayMs / 1000 : System.getTimer() / 1000;
    System.println("[" + (t / 60).format("%3d") + ":" + (t % 60).format("%02d") + "] " + text);
}

(:release)
function debugLog(text as String) as Void {
}
