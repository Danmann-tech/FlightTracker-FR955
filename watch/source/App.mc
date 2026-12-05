import Toybox.Application;
import Toybox.Application.Properties;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Stage 4: real GPS, cabin altitude, phase and FIT recording. The route and
// zones are still demo data until the zone pack download (stage 5); alert
// logic comes in stage 6.
class FlightApp extends Application.AppBase {
    var state as FlightState = new FlightState();
    var tracker as Tracker;
    var cabin as Cabin;
    var recorder as Recorder = new Recorder();
    var accel as AccelDetector?;
    var page as Number = 0;
    var tracking as Boolean = false;
    var alertsOn as Boolean = true;
    var units as Number = 0;
    var intervalS as Number = 1;
    var mapPage as Boolean = false;
    var accelOn as Boolean = false;
    var projVersion as Number = 0;  // bump when route or zones change (view caches)
    hidden var _views as Array<WatchUi.View> = [] as Array<WatchUi.View>;
    hidden var _tick as Timer.Timer?;
    hidden var _demoDownload as Timer.Timer?;

    function initialize() {
        AppBase.initialize();
        tracker = new Tracker(state);
        cabin = new Cabin(state);
    }

    function onStart(params as Dictionary?) as Void {
        loadSettings();
        state.fillDemoPack();
        state.origin = readString("origin", state.origin);
        state.dest = readString("dest", state.dest);
        buildPages();
        // GPS and barometer run from launch so the setup screen shows the fix.
        tracker.start();
        _tick = new Timer.Timer();
        _tick.start(method(:onTick), 1000, true);
    }

    function onStop(params as Dictionary?) as Void {
        if (_tick != null) { _tick.stop(); }
        tracker.stop();
        if (accel != null) { (accel as AccelDetector).stop(); }
    }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var dbg = debugInitialView(self);
        if (dbg != null) { return dbg; }
        return [new SetupView(), new SetupDelegate()];
    }

    function onSettingsChanged() as Void {
        var hadMap = mapPage;
        loadSettings();
        if (hadMap != mapPage) { buildPages(); }
        updateAccel();
        WatchUi.requestUpdate();
    }

    hidden function readString(key as String, dflt as String) as String {
        var v = Properties.getValue(key);
        return (v instanceof String && !v.equals("")) ? v.toUpper() : dflt;
    }

    hidden function readNumber(key as String, dflt as Number) as Number {
        var v = Properties.getValue(key);
        return (v instanceof Number) ? v : dflt;
    }

    hidden function readBool(key as String, dflt as Boolean) as Boolean {
        var v = Properties.getValue(key);
        return (v instanceof Boolean) ? v : dflt;
    }

    hidden function loadSettings() as Void {
        units = readNumber("units", 0);
        intervalS = readNumber("intervalS", 1);
        if (intervalS < 1) { intervalS = 1; }
        if (intervalS > 5) { intervalS = 5; }
        mapPage = readBool("mapPage", false);
        accelOn = readBool("accelDetect", false);
    }

    hidden function buildPages() as Void {
        _views = [new MainView(), new NextZoneView(), new TrackView()] as Array<WatchUi.View>;
        if (mapPage && (WatchUi has :MapView)) {
            _views.add(new MapPageView());
        }
        if (page >= _views.size()) { page = 0; }
    }

    hidden function updateAccel() as Void {
        if (accelOn && tracking) {
            if (accel == null) { accel = new AccelDetector(self); }
            (accel as AccelDetector).start();
        } else if (accel != null) {
            (accel as AccelDetector).stop();
        }
    }

    function pageCount() as Number {
        return _views.size();
    }

    function showPage(i as Number, transition as WatchUi.SlideType) as Void {
        var n = pageCount();
        page = ((i % n) + n) % n;
        WatchUi.switchToView(_views[page], new PageDelegate(page), transition);
    }

    // 1 Hz: sensors, recording, redraw.
    function onTick() as Void {
        tracker.tick(tracking && !state.paused);
        cabin.tick();
        recorder.update(state, 0, intervalS);
        WatchUi.requestUpdate();
    }

    function startTracking() as Void {
        tracking = true;
        state.recording = true;
        recorder.start();
        updateAccel();
        showPage(0, WatchUi.SLIDE_LEFT);
    }

    function setPaused(p as Boolean) as Void {
        state.paused = p;
        if (p) { recorder.pause(); } else { recorder.start(); }
    }

    function lap() as Void {
        state.lapCount++;
        recorder.lap();
        WatchUi.showToast("Lap " + state.lapCount, null);
    }

    function startDownload() as Void {
        // Stage 5 replaces this with Communications.makeWebRequest.
        state.downloading = true;
        if (!tracking) {
            WatchUi.requestUpdate();
        }
        _demoDownload = new Timer.Timer();
        _demoDownload.start(method(:onDemoDownloadDone), 3000, false);
    }

    function onDemoDownloadDone() as Void {
        state.downloading = false;
        WatchUi.requestUpdate();
        WatchUi.showToast("14 zones loaded", null);
    }

    function cancelDownload() as Void {
        if (_demoDownload != null) { _demoDownload.stop(); }
        state.downloading = false;
        WatchUi.requestUpdate();
    }

    function saveAndExit() as Void {
        recorder.setSummary("", state.packDate);  // zone ids filled in by stage 6
        recorder.save();
        System.exit();
    }

    function discardAndExit() as Void {
        recorder.discard();
        System.exit();
    }
}

function getApp() as FlightApp {
    return Application.getApp() as FlightApp;
}
