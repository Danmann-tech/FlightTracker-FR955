import Toybox.Application;
import Toybox.Application.Properties;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Stage 3: navigation and screens with demo data. Tracking (stage 4),
// zone download (stage 5) and alert logic (stage 6) plug in here.
class FlightApp extends Application.AppBase {
    var state as FlightState = new FlightState();
    var page as Number = 0;
    var tracking as Boolean = false;
    var alertsOn as Boolean = true;
    var units as Number = 0;
    var projVersion as Number = 0;  // bump when route or zones change (track view cache)
    hidden var _views as Array<WatchUi.View> = [] as Array<WatchUi.View>;
    hidden var _refresh as Timer.Timer?;
    hidden var _demoDownload as Timer.Timer?;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(params as Dictionary?) as Void {
        loadSettings();
        state.fillDemo();
        state.origin = readString("origin", state.origin);
        state.dest = readString("dest", state.dest);
        _views = [new MainView(), new NextZoneView(), new TrackView()] as Array<WatchUi.View>;
    }

    function onStop(params as Dictionary?) as Void {
        if (_refresh != null) { _refresh.stop(); }
    }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var dbg = debugInitialView(self);
        if (dbg != null) { return dbg; }
        return [new SetupView(), new SetupDelegate()];
    }

    function onSettingsChanged() as Void {
        loadSettings();
        WatchUi.requestUpdate();
    }

    hidden function readString(key as String, dflt as String) as String {
        var v = Properties.getValue(key);
        return (v instanceof String && !v.equals("")) ? v.toUpper() : dflt;
    }

    hidden function loadSettings() as Void {
        var u = Properties.getValue("units");
        units = (u instanceof Number) ? u : 0;
    }

    function pageCount() as Number {
        return _views.size();
    }

    function showPage(i as Number, transition as WatchUi.SlideType) as Void {
        var n = pageCount();
        page = ((i % n) + n) % n;
        WatchUi.switchToView(_views[page], new PageDelegate(page), transition);
    }

    function startTracking() as Void {
        tracking = true;
        state.recording = true;
        _refresh = new Timer.Timer();
        _refresh.start(method(:onRefresh), 1000, true);
        showPage(0, WatchUi.SLIDE_LEFT);
    }

    function onRefresh() as Void {
        WatchUi.requestUpdate();
    }

    function setPaused(p as Boolean) as Void {
        state.paused = p;
    }

    function lap() as Void {
        state.lapCount++;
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
        // Stage 4: session.stop(); session.save();
        System.exit();
    }

    function discardAndExit() as Void {
        // Stage 4: session.stop(); session.discard();
        System.exit();
    }
}

function getApp() as FlightApp {
    return Application.getApp() as FlightApp;
}
