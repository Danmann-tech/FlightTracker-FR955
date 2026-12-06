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
    var pack as ZonePack = new ZonePack();
    var engine as AlertEngine = new AlertEngine();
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

    function initialize() {
        AppBase.initialize();
        tracker = new Tracker(state);
        cabin = new Cabin(state);
    }

    function onStart(params as Dictionary?) as Void {
        loadSettings();
        state.origin = readString("origin", state.origin);
        state.dest = readString("dest", state.dest);
        if (pack.load()) {
            applyPack();
            System.println("stored pack " + pack.date + ": " + pack.ids.size() + " zones, " + pack.origin + "-" + pack.dest);
        }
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
        engine.warn1Min = readNumber("warn1Min", 30);
        engine.warn2Min = readNumber("warn2Min", 10);
        engine.entryOn = readBool("alertEntry", true);
        engine.exitOn = readBool("alertExit", true);
        engine.marginFt = readNumber("altMarginFt", 500);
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
        var zoneIndex = 0;
        if (tracking && !state.paused && pack.loaded && tracker.hasFix()) {
            engine.enabled = alertsOn;
            var s = state;
            var events = engine.update(s.posLat, s.posLon, s.trackDeg, s.gsMps,
                                       s.gpsAltM * Geo.FT_PER_M, s.hasAlt, System.getTimer() / 1000);
            for (var i = 0; i < events.size(); i++) { showAlert(events[i]); }
            updateNextZone();
            zoneIndex = pack.idIndex(engine.insideId);
        }
        recorder.update(state, zoneIndex, intervalS);
        WatchUi.requestUpdate();
    }

    // Next-zone page from the alert engine's summary.
    hidden function updateNextZone() as Void {
        var s = state;
        var e = engine;
        if (e.nextIdx < 0) {
            s.nzValid = false;
            return;
        }
        var z = pack.zones[e.nextIdx];
        s.nzValid = true;
        s.nzInside = e.nextInside;
        s.nzId = z.type == ZONE_ADVISORY ? z.id : z.name;
        s.nzSource = z.source;
        s.nzName = z.name;
        s.nzBand = z.band();
        s.nzType = z.type;
        s.nzMinutes = e.nextS >= 0 ? (e.nextS + 30) / 60 : -1;
        s.nzKm = e.nextKm;
        s.nzIndex = e.aheadRank;
        s.nzOnRoute = e.aheadCount;
        s.nzInBand = e.nextInBand;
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

    // ------------------------------------------------ zone pack
    function packUrl() as String {
        var dbg = debugPackUrl();
        if (!dbg.equals("")) { return dbg; }
        var v = Properties.getValue("packUrl");
        return (v instanceof String) ? v : "";
    }

    function startDownload() as Void {
        state.downloading = true;
        state.lastError = "";
        WatchUi.requestUpdate();
        pack.download(packUrl(), method(:onDownloaded));
    }

    function onDownloaded(ok as Boolean, msg as String) as Void {
        state.downloading = false;
        var st = System.getSystemStats();
        System.println("download " + (ok ? "ok" : "failed") + ": " + msg + " | memory used " + st.usedMemory + " of " + st.totalMemory);
        if (ok) {
            applyPack();
            var setO = readString("origin", "");
            var setD = readString("dest", "");
            if ((!setO.equals("") && !setO.equals(pack.origin)) || (!setD.equals("") && !setD.equals(pack.dest))) {
                msg = "Pack is " + pack.origin + "–" + pack.dest + ", settings say " + setO + "–" + setD;
            }
        } else {
            state.lastError = msg;
        }
        WatchUi.showToast(msg, null);
        WatchUi.requestUpdate();
    }

    function cancelDownload() as Void {
        pack.cancel();
        state.downloading = false;
        WatchUi.requestUpdate();
    }

    // Copy the loaded pack into what the screens use. The pack's route wins
    // over the origin/destination settings.
    function applyPack() as Void {
        var s = state;
        s.hasPack = pack.loaded;
        s.packDate = pack.date;
        s.zoneCount = pack.ids.size();
        s.origin = pack.origin;
        s.dest = pack.dest;
        var r = pack.route;
        var pts = new [r.size()] as Array<Float>;
        var km = 0.0d;
        for (var i = 0; i < r.size(); i++) { pts[i] = r[i] / 1000.0; }
        for (var i = 2; i + 1 < r.size(); i += 2) {
            km += Geo.distanceKm(pts[i - 2], pts[i - 1], pts[i], pts[i + 1]);
        }
        s.routePts = pts;
        s.routeKm = km.toFloat();
        if (pts.size() >= 2) {
            s.hasDest = true;
            s.destLat = pts[pts.size() - 2];
            s.destLon = Geo.normLon(pts[pts.size() - 1].toDouble()).toFloat();
        }
        var polys = [] as Array<Array<Number> >;
        for (var i = 0; i < pack.zones.size(); i++) { polys.add(pack.zones[i].pts); }
        s.zonePolys = polys;
        s.nzValid = false;
        engine.setZones(pack.zones, pack.date);
        projVersion++;
    }

    function saveAndExit() as Void {
        recorder.setSummary(pack.idList(), state.packDate);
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
