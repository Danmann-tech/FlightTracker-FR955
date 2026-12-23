import Toybox.Application;
import Toybox.Application.Properties;
import Toybox.Activity;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.SensorHistory;
import Toybox.System;
import Toybox.Time;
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
    var along as RouteAlong = new RouteAlong();
    var routeEst as RouteEstimator = new RouteEstimator();
    var battery as BatteryForecast = new BatteryForecast();
    var phone as PhoneLink = new PhoneLink();
    var tripLog as TripLog = new TripLog();
    hidden var _takeoffS as Number = -1;
    hidden var _landingS as Number = -1;
    hidden var _maxCabFt as Number = 0;
    var coordFormat as Number = 0;
    hidden var _pages as Array<Boolean> = [true, true, true, true, true, true] as Array<Boolean>;
    hidden var _n as Number = 0;              // ticks since start
    hidden var _startS as Number = 0;
    hidden var _halfShown as Boolean = false;
    hidden var _seenCities as Array<String> = [] as Array<String>;
    hidden var _seenCountries as Array<String> = [] as Array<String>;
    hidden var _seenZones as Array<String> = [] as Array<String>;
    // Replay clock (debug replays only): -1 = real time.
    var replayMs as Number = -1;
    var replayEpoch as Number = -1;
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
        if (Sensor has :setEnabledSensors) {
            Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE]);
        }
        phone.start();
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
        if (!disclaimerAccepted()) {
            var v = new DisclaimerView(true);
            return [v, new DisclaimerDelegate(v)];
        }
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
        coordFormat = readNumber("coordFormat", 0);
        var src = readNumber("posSource", MODE_BEST);
        tracker.mode = src >= MODE_BEST && src <= MODE_PHONE_FIRST ? src : MODE_BEST;
        tracker.pauseWatchGps = readBool("pauseWatchGps", false);
        var keys = ["pCities", "pLandmarks", "pPosition", "pTime", "pProgress", "pYou"];
        var changed = false;
        for (var i = 0; i < keys.size(); i++) {
            var v = readBool(keys[i], true);
            if (v != _pages[i]) { changed = true; }
            _pages[i] = v;
        }
        if (changed && _views.size() > 0) { buildPages(); }
    }

    hidden function buildPages() as Void {
        _views = [new MainView(), new NextZoneView(), new TrackView()] as Array<WatchUi.View>;
        if (_pages[0]) { _views.add(new NearView(true)); }
        if (_pages[1]) { _views.add(new NearView(false)); }
        if (_pages[2]) {
            _views.add(new PositionView());
            _views.add(new SourceView());
        }
        if (_pages[3]) { _views.add(new LocalTimeView()); }
        if (_pages[4]) { _views.add(new ProgressView()); }
        if (_pages[5]) { _views.add(new YouView()); }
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

    function viewAt(i as Number) as WatchUi.View? {
        return i >= 0 && i < _views.size() ? _views[i] : null;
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
    // Milliseconds for timing (like System.getTimer) and UTC epoch seconds;
    // a replay drives both.
    function clockMs() as Number {
        return replayMs >= 0 ? replayMs : System.getTimer();
    }

    function epochS() as Number {
        return replayEpoch >= 0 ? replayEpoch : Time.now().value();
    }

    function onTick() as Void {
        if (replayMs >= 0) { return; }   // the replay calls tickOnce() itself
        tickOnce();
    }

    function tickOnce() as Void {
        tracker.tick(tracking && !state.paused);
        cabin.tick();
        updateRouteEstimate();
        var zoneIndex = 0;
        if (tracking && !state.paused && pack.loaded && (tracker.hasFix() || state.routeEstimate)) {
            // No vibrating notices on a position that is only a route estimate.
            engine.enabled = alertsOn && !state.routeEstimate;
            var s = state;
            var events = engine.update(s.posLat, s.posLon, s.trackDeg, s.gsMps,
                                       s.gpsAltM * Geo.FT_PER_M, s.hasAlt, clockMs() / 1000);
            for (var i = 0; i < events.size(); i++) {
                showAlert(events[i]);
                if (events[i].kind == ALERT_ENTRY && _seenZones.indexOf(events[i].id) < 0) {
                    _seenZones.add(events[i].id);
                    state.zonesEntered = _seenZones.size();
                }
            }
            updateNextZone();
            zoneIndex = pack.idIndex(engine.insideId);
        }
        recorder.update(state, zoneIndex, intervalS);
        updateExtras();
        phone.tick();
        _n++;
        WatchUi.requestUpdate();
    }

    // Cities, landmarks, route position, time zones, sun, battery, body and
    // statistics. The heavier ones run on different ticks (watchdog).
    hidden function updateExtras() as Void {
        var s = state;
        var now = epochS();
        battery.sample(now, System.getSystemStats().battery);
        s.batteryPct = battery.percent;
        s.batteryHours = battery.hoursLeft;
        var info = Activity.getActivityInfo();
        s.heartRate = (info has :currentHeartRate) && info.currentHeartRate != null ? info.currentHeartRate as Number : 0;
        if (_n % 60 == 5) { readSpo2(now); }
        if (!tracker.hasFix() && !s.routeEstimate) { return; }

        if (pack.loaded) {
            s.alongKm = along.alongKm(s.posLat, s.posLon);
            var c = segmentAt(pack.border, s.alongKm);
            s.country = c instanceof String ? c : null;
            var nx = nextChange(pack.border, s.alongKm);
            if (nx != null && s.gsMps > 25.0) {
                s.nextCountry = nx[1] as String;
                s.nextBorderS = (((nx[0] as Number) - s.alongKm) * 1000.0 / s.gsMps).toNumber();
            } else {
                s.nextCountry = null;
                s.nextBorderS = -1;
            }
            var tzv = segmentAt(pack.tz, s.alongKm);
            if (tzv instanceof Number) { s.tzOffset = tzv; s.hasTz = true; }
            if (_n % 5 == 0) {
                var t0 = System.getTimer();
                var r = nearestPlaces(pack.places, true, s.posLat, s.posLon, s.trackDeg, 3);
                s.cities = r[0] as Array<NearItem>;
                s.cityAhead = r[1] as NearItem?;
                debugTiming("cities", System.getTimer() - t0);
            } else if (_n % 5 == 2) {
                var t0 = System.getTimer();
                var r = nearestPlaces(pack.places, false, s.posLat, s.posLon, s.trackDeg, 3);
                s.marks = r[0] as Array<NearItem>;
                s.markAhead = r[1] as NearItem?;
                debugTiming("landmarks", System.getTimer() - t0);
            }
        }
        if (_n % 60 == 30) {
            var t1 = System.getTimer();
            var ev = nextSunEvent(s.posLat, s.posLon, s.trackDeg, s.gsMps > 25.0 ? s.gsMps : 0.0,
                                  s.hasAlt ? s.gpsAltM : 0.0, now, 16 * 3600);
            if (ev == null) { s.sunEvent = 0; } else {
                s.sunEvent = (ev[0] as Boolean) ? 1 : 2;
                s.sunInS = ev[1] as Number;
            }
            debugTiming("sun", System.getTimer() - t1);
        } else if (s.sunEvent > 0 && s.sunInS > 0) {
            s.sunInS -= 1;
        }

        if (!tracking || state.paused) { return; }
        s.elapsedS = now - _startS;
        tripLog.sample(s, s.elapsedS);
        if (s.hasCabin && s.cabinFt.toNumber() > _maxCabFt) { _maxCabFt = s.cabinFt.toNumber(); }
        if (s.phase != PHASE_GROUND && _takeoffS < 0) { _takeoffS = now; }
        if (s.phase == PHASE_GROUND && _takeoffS >= 0) { _landingS = now; }
        s.flownKm = s.routeEstimate ? routeEst.alongKm : tracker.flownKm.toFloat();
        if (!s.estimated && s.fixQuality >= 3) {
            if (s.hasAlt && s.gpsAltM > s.maxAltM) { s.maxAltM = s.gpsAltM; }
            if (s.gsMps > s.maxGsMps) { s.maxGsMps = s.gsMps; }
        }
        if (s.cities.size() > 0 && s.cities[0].km <= 100 && _seenCities.indexOf(s.cities[0].name) < 0) {
            _seenCities.add(s.cities[0].name);
            s.citiesPassed = _seenCities.size();
        }
        if (s.country != null && !(s.country as String).equals("") && _seenCountries.indexOf(s.country as String) < 0) {
            _seenCountries.add(s.country as String);
            s.countriesSeen = _seenCountries.size();
        }
        if (!_halfShown && s.routeTotalKm > 0 && s.alongKm >= s.routeTotalKm / 2) {
            _halfShown = true;
            WatchUi.showToast("Halfway · " + Ui.thousands(s.distLeftKm.toNumber()) + " km to go", null);
        }
    }

    // Latest SpO2 from the watch's own Pulse Ox history (no extra sensor use).
    hidden function readSpo2(now as Number) as Void {
        state.spo2 = 0;
        state.spo2AgeS = -1;
        if (!(Toybox has :SensorHistory) || !(SensorHistory has :getOxygenSaturationHistory)) { return; }
        var it = SensorHistory.getOxygenSaturationHistory({:period => 1, :order => SensorHistory.ORDER_NEWEST_FIRST});
        var smp = it.next();
        if (smp == null || smp.data == null || smp.when == null) { return; }
        var age = now - (smp.when as Time.Moment).value();
        if (age > 2 * 3600) { return; }   // older than 2 h: treat as off
        state.spo2 = (smp.data as Numeric).toNumber();
        state.spo2AgeS = age;
    }

    // No GPS fix at all (aisle seat): place the aircraft along the planned
    // route from the cabin-pressure phase. Ends for good at the first real fix.
    hidden function updateRouteEstimate() as Void {
        var s = state;
        if (tracker.everHadFix() || !tracking || s.paused || !pack.loaded || along.totalKm <= 0) {
            s.routeEstimate = false;
            return;
        }
        routeEst.update(clockMs() / 1000, s.phase, along.totalKm);
        if (!routeEst.active()) { return; }
        var p = routePointAt(along, routeEst.alongKm);
        s.posLat = p[0];
        s.posLon = p[1];
        s.trackDeg = p[2] < 0 ? p[2] + 360.0 : p[2];
        s.gsMps = (routeEst.gsKt / Geo.KT_PER_MPS).toFloat();
        s.estimated = true;
        s.routeEstimate = true;
        tracker.updateRouteProgress();
        if (_n % 60 == 0) {
            s.flownPts.add(s.posLat);
            s.flownPts.add(s.posLon);
        }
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

    // Debug replays: start the statistics on the replay clock without a FIT session.
    function startReplayClock() as Void {
        _startS = epochS();
    }

    function startTracking() as Void {
        tracking = true;
        state.recording = true;
        _startS = epochS();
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
        state.rxParts = 0;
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
        if (state.rxParts > 0) { phone.cancelledOnWatch(); }
        pack.cancel();
        state.downloading = false;
        WatchUi.requestUpdate();
    }

    // Copy the loaded pack into what the screens use. The pack's route wins
    // over the origin/destination settings.
    function applyPack() as Void {
        var s = state;
        s.hasPack = pack.loaded;
        s.packFromPhone = pack.loaded && pack.fromPhone();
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
        along.setRoute(pts);
        s.routeTotalKm = along.totalKm;
        s.destOffset = pack.dtz;
        s.hasTz = pack.hasTz;
        projVersion++;
    }

    function saveAndExit() as Void {
        recorder.setSummary(pack.idList(), state.packDate, state);
        recorder.save();
        var s = state;
        phone.sendTrip({
            "v" => 1, "o" => s.origin, "d" => s.dest, "start" => _startS, "end" => epochS(),
            "to" => _takeoffS, "ld" => _landingS,
            "km" => s.flownKm.toNumber(), "maxFt" => (s.maxAltM * Geo.FT_PER_M).toNumber(),
            "maxKt" => (s.maxGsMps * Geo.KT_PER_MPS).toNumber(), "maxCab" => _maxCabFt,
            "zones" => s.zonesEntered, "cities" => s.citiesPassed, "countries" => s.countriesSeen,
            "pd" => s.packDate, "every" => tripLog.everyS
        }, tripLog.rows);
        tracking = false;
        WatchUi.switchToView(new SummaryView(), new SummaryDelegate(), WatchUi.SLIDE_UP);
    }

    function discardAndExit() as Void {
        recorder.discard();
        System.exit();
    }
}

function getApp() as FlightApp {
    return Application.getApp() as FlightApp;
}
