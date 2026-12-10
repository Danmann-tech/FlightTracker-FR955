import Toybox.Lang;
import Toybox.Position;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Debug replay of a converted ADS-B track (tools/adsb2gpx: convert --replay).
// Only in builds made with replay.jungle (annotation :replay); normal builds
// compile the empty stub below instead.
//
// Every 50 ms it advances the flight by STEP_S (10) seconds: feeds the GPS fix to
// the tracker (unless the row is in a dropout), runs one app tick on the
// flight's own clock, and logs alerts, dead-reckoning error and a status line.
(:replay)
class Replay {
    const STEP_S = 10;
    hidden var _app as FlightApp;
    hidden var _rows as Array = [];
    hidden var _t0 as Number = 0;
    hidden var _step as Number = 60;
    hidden var _vt as Number = 0;
    hidden var _timer as Timer.Timer = new Timer.Timer();
    hidden var _gapErr as Float = 0.0;
    hidden var _gapStart as Number = -1;
    hidden var _maxMem as Number = 0;

    function initialize(app as FlightApp) {
        _app = app;
    }

    function start() as Void {
        var d = WatchUi.loadResource(Rez.JsonData.ReplayTrack) as Dictionary;
        _rows = d["rows"] as Array;
        _t0 = d["t0"] as Number;
        _step = d["step"] as Number;
        _app.replayMs = 0;
        _app.replayEpoch = _t0;
        _app.tracking = true;
        _app.startReplayClock();
        System.println("replay: " + _rows.size() + " rows, pack loaded " + _app.pack.loaded);
        _timer.start(method(:step), 50, true);
    }

    function step() as Void {
        var i = _vt / _step;
        if (i + 1 >= _rows.size()) { finish(); return; }
        var a = _rows[i] as Array;
        var b = _rows[i + 1] as Array;
        var f = (_vt % _step).toFloat() / _step;
        var lat = ((a[1] as Number) + f * ((b[1] as Number) - (a[1] as Number))) / 1000.0;
        var dlon = (b[2] as Number) - (a[2] as Number);
        if (dlon > 180000) { dlon -= 360000; } else if (dlon < -180000) { dlon += 360000; }
        var lon = Geo.normLon((((a[2] as Number) + f * dlon) / 1000.0).toDouble()).toFloat();
        var altFt = (a[3] as Number) + f * ((b[3] as Number) - (a[3] as Number));
        var gsKt = (a[4] as Number) + f * ((b[4] as Number) - (a[4] as Number));
        var trk = (b[5] as Number).toFloat();
        var gps = (a[6] as Number) == 1;

        _app.replayMs = _vt * 1000;
        _app.replayEpoch = _t0 + _vt;
        // Cabin pressure as a typical schedule of the aircraft's altitude
        // (about 300 ft on the ground, 7,000 ft at FL370).
        _app.cabin.simFt = (300.0 + altFt * 0.18).toFloat();
        if (gps) {
            if (_gapStart >= 0) {
                debugLog("GPS gap of " + (_vt - _gapStart) / 60 + " min: largest dead-reckoning error "
                         + _gapErr.format("%.1f") + " km");
                _gapStart = -1;
            }
            _app.tracker.ingest(lat.toDouble(), lon.toDouble(), (gsKt / Geo.KT_PER_MPS).toFloat(),
                                Math.toRadians(trk).toFloat(), (altFt / Geo.FT_PER_M).toFloat(), Position.QUALITY_GOOD);
        }
        _app.tickOnce();
        if (!gps) {
            if (_gapStart < 0) { _gapStart = _vt; _gapErr = 0.0; }
            var s = _app.state;
            var err = Geo.distanceKm(s.posLat, s.posLon, lat, lon).toFloat();
            if (err > _gapErr) { _gapErr = err; }
        }
        var mem = System.getSystemStats().usedMemory;
        if (mem > _maxMem) { _maxMem = mem; }
        if (_vt % 1800 == 0) {
            var s = _app.state;
            if (s.routeEstimate) {
                debugLog("route estimate: " + _app.routeEst.alongKm.toNumber() + " km along, "
                         + Geo.distanceKm(s.posLat, s.posLon, lat, lon).toNumber() + " km from the true position, phase " + s.phase);
            } else if (!gps) {
                debugLog("no GPS, no route estimate yet (phase " + s.phase + ")");
            }
            var city = s.cities.size() > 0 ? s.cities[0].name + " " + s.cities[0].km + " km " + (s.cities[0].rel < 0 ? "L" : "R") : "-";
            debugLog("FL" + (altFt / 100).toNumber() + " " + gsKt.toNumber() + " kt, over " + s.country
                     + ", " + utcLabel(s.tzOffset) + ", " + (100.0 * s.alongKm / (s.routeTotalKm > 0 ? s.routeTotalKm : 1)).toNumber()
                     + " %, city " + city + ", sun " + s.sunEvent + " in " + s.sunInS / 60 + " min, next zone "
                     + (s.nzValid ? s.nzId + " " + s.nzMinutes + " min" + (s.nzInside ? " (inside)" : "") : "-"));
        }
        _vt += STEP_S;
    }

    hidden function finish() as Void {
        _timer.stop();
        var s = _app.state;
        debugLog("replay done: zones entered " + s.zonesEntered + ", cities passed " + s.citiesPassed
                 + ", countries " + s.countriesSeen + ", max memory " + _maxMem + " of " + System.getSystemStats().totalMemory);
    }
}

(:replay)
function startReplay(app as FlightApp) as Void {
    new Replay(app).start();
}

(:noreplay)
function startReplay(app as FlightApp) as Void {
    System.println("not a replay build: use replay.jungle");
}
