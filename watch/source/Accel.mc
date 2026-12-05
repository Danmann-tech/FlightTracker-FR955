import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;
import Toybox.WatchUi;

// Optional (setting "accelDetect", off by default): takeoff roll and
// touchdown from the accelerometer. The watch's orientation is unknown, so
// this uses the size of the acceleration vector minus 1 g:
//  - takeoff roll: average excess >= 25 mg for 10 s in a row while on the ground
//  - touchdown: a peak excess >= 400 mg while descending or just landed
// Each event adds a FIT lap and shows a toast. Experimental: thresholds need
// tuning with real flights.
class AccelDetector {
    const RATE_HZ = 25;
    const TAKEOFF_MG = 25.0;
    const TAKEOFF_S = 10;
    const TOUCHDOWN_MG = 400.0;
    const DEBOUNCE_S = 600;

    hidden var _app as FlightApp;
    hidden var _rollS as Number = 0;
    hidden var _quietS as Number = DEBOUNCE_S;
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
        var mean = sum / n;
        _quietS++;
        var ph = _app.state.phase;
        if (ph == PHASE_GROUND && mean >= TAKEOFF_MG) { _rollS++; } else { _rollS = 0; }
        if (_quietS < DEBOUNCE_S) { return; }
        if (_rollS >= TAKEOFF_S) {
            event("Takeoff roll detected");
        } else if ((ph == PHASE_DESCENT || ph == PHASE_GROUND) && peak >= TOUCHDOWN_MG) {
            event("Touchdown detected");
        }
    }

    hidden function event(msg as String) as Void {
        _quietS = 0;
        _rollS = 0;
        _app.recorder.lap();
        WatchUi.showToast(msg, null);
    }
}
