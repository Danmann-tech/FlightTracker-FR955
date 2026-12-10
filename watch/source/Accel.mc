import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;
import Toybox.WatchUi;

// Optional (setting "accelDetect", off by default): takeoff roll and
// touchdown from the accelerometer. The watch's orientation is unknown, so
// this uses the size of the acceleration vector minus 1 g. A jolt alone is
// not enough (turbulence and arm movement make jolts too): each event needs
// confirmation from GPS speed or the flight phase. See ImpactLogic.
class AccelDetector {
    const RATE_HZ = 25;

    hidden var _app as FlightApp;
    hidden var _logic as ImpactLogic = new ImpactLogic();
    var running as Boolean = false;

    function initialize(app as FlightApp) {
        _app = app;
    }

    function start() as Void {
        if (running || !(Sensor has :registerSensorDataListener)) { return; }
        Sensor.registerSensorDataListener(method(:onData), {
            :period => 1,
            :accelerometer => {:enabled => true, :sampleRate => RATE_HZ}
        });
        running = true;
    }

    function stop() as Void {
        if (!running) { return; }
        Sensor.unregisterSensorDataListener();
        running = false;
    }

    function onData(data as Sensor.SensorData) as Void {
        var a = data.accelerometerData;
        if (a == null) { return; }
        var x = a.x;
        var y = a.y;
        var z = a.z;
        var n = x.size();
        if (n == 0) { return; }
        var sum = 0.0;
        var peak = 0.0;
        for (var i = 0; i < n; i++) {
            var m = Math.sqrt(x[i] * x[i] + y[i] * y[i] + z[i] * z[i]) - 1000.0;
            sum += m;
            var am = m < 0 ? -m : m;
            if (am > peak) { peak = am; }
        }
        var s = _app.state;
        var gsKt = s.fixQuality >= 2 && !s.estimated ? s.gsMps * Geo.KT_PER_MPS : -1.0;
        var ev = _logic.update((sum / n).toFloat(), peak.toFloat(), s.phase, gsKt, _app.clockMs() / 1000);
        if (ev == IMPACT_TAKEOFF) {
            event("Takeoff roll detected");
        } else if (ev == IMPACT_TOUCHDOWN) {
            event("Touchdown detected");
        }
    }

    hidden function event(msg as String) as Void {
        _app.recorder.lap();
        WatchUi.showToast(msg, null);
        debugLog(msg);
    }
}

enum ImpactEvent {
    IMPACT_NONE,
    IMPACT_TAKEOFF,
    IMPACT_TOUCHDOWN
}

// Pure decision logic, unit-tested in test/ImpactTests.mc. Called once a second.
//
// Touchdown: a peak of >= 400 mg while descending or on the ground, at a
// ground speed below 200 kt (or no GPS), becomes a candidate. It is confirmed
// if within 90 s the GPS ground speed drops below 80 kt, or (without GPS) the
// phase is ground. Otherwise it is dropped.
// Takeoff roll: an average >= 25 mg for 10 s in a row on the ground becomes a
// candidate, confirmed if within 120 s the ground speed reaches 140 kt or the
// phase becomes climb.
// After an event, the same kind is not reported again for 10 minutes.
class ImpactLogic {
    const TOUCHDOWN_MG = 400.0;
    const TOUCHDOWN_MAX_KT = 200.0;
    const STOPPED_KT = 80.0;
    const CONFIRM_LAND_S = 90;
    const TAKEOFF_MG = 25.0;
    const TAKEOFF_S = 10;
    const AIRBORNE_KT = 140.0;
    const CONFIRM_TAKEOFF_S = 120;
    const DEBOUNCE_S = 600;

    hidden var _rollS as Number = 0;
    hidden var _landAt as Number = -1;     // candidate touchdown time, -1 = none
    hidden var _takeoffAt as Number = -1;  // candidate takeoff time
    hidden var _lastLand as Number = -100000;
    hidden var _lastTakeoff as Number = -100000;

    function initialize() {
    }

    function update(meanMg as Float, peakMg as Float, phase as Phase, gsKt as Float, nowS as Number) as ImpactEvent {
        var hasGs = gsKt >= 0;

        // ---- touchdown
        if (_landAt < 0 && nowS - _lastLand >= DEBOUNCE_S && peakMg >= TOUCHDOWN_MG
            && (phase == PHASE_DESCENT || phase == PHASE_GROUND)
            && (!hasGs || gsKt < TOUCHDOWN_MAX_KT)) {
            _landAt = nowS;
        }
        if (_landAt >= 0) {
            var stopped = hasGs ? gsKt < STOPPED_KT : phase == PHASE_GROUND;
            if (stopped) {
                _landAt = -1;
                _lastLand = nowS;
                return IMPACT_TOUCHDOWN;
            }
            if (nowS - _landAt > CONFIRM_LAND_S) { _landAt = -1; }
        }

        // ---- takeoff roll
        if (phase == PHASE_GROUND && meanMg >= TAKEOFF_MG) { _rollS++; } else { _rollS = 0; }
        if (_takeoffAt < 0 && nowS - _lastTakeoff >= DEBOUNCE_S && _rollS >= TAKEOFF_S) {
            _takeoffAt = nowS;
        }
        if (_takeoffAt >= 0) {
            var airborne = (hasGs && gsKt >= AIRBORNE_KT) || phase == PHASE_CLIMB;
            if (airborne) {
                _takeoffAt = -1;
                _lastTakeoff = nowS;
                _rollS = 0;
                return IMPACT_TAKEOFF;
            }
            if (nowS - _takeoffAt > CONFIRM_TAKEOFF_S) { _takeoffAt = -1; }
        }
        return IMPACT_NONE;
    }
}
