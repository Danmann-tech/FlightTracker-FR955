import Toybox.Activity;
import Toybox.Lang;

// Cabin altitude from the barometer and flight phase from its trend.
// The cabin is pressurised, so this is NOT the aircraft's altitude: it is
// the pressure altitude inside the cabin (typically 6,000–8,000 ft in cruise).
class Cabin {
    const WINDOW_S = 60;

    hidden var _s as FlightState;
    hidden var _buf as Array<Float>;   // smoothed cabin ft, one per second (ring)
    hidden var _n as Number = 0;
    hidden var _i as Number = 0;
    hidden var _smooth as Float = 0.0;
    var rateFpm as Float = 0.0;
    var phase as PhaseDetector = new PhaseDetector();

    function initialize(s as FlightState) {
        _s = s;
        _buf = new [WINDOW_S + 1] as Array<Float>;
    }

    // Raw sensor pressure (Pa). Not Sensor.Info.pressure, which is corrected to sea level.
    hidden function pressurePa() as Float? {
        var info = Activity.getActivityInfo();
        if ((info has :rawAmbientPressure) && info.rawAmbientPressure != null) {
            return info.rawAmbientPressure;
        }
        if ((info has :ambientPressure) && info.ambientPressure != null) {
            return info.ambientPressure;
        }
        return null;
    }

    // Once a second.
    var simFt as Float = -1.0;   // debug replays: cabin altitude instead of the sensor

    function tick() as Void {
        var ft = 0.0;
        if (simFt >= 0) {
            ft = simFt;
        } else {
            var p = pressurePa();
            if (p == null || p <= 0) { return; }
            ft = Geo.pressureAltFt(p);
        }
        _smooth = _n == 0 ? ft : _smooth + 0.2 * (ft - _smooth);
        _buf[_i] = _smooth;
        var oldest = _n >= WINDOW_S ? _buf[(_i + 1) % (WINDOW_S + 1)] : _buf[0];
        var span = _n >= WINDOW_S ? WINDOW_S : _n;
        rateFpm = span > 0 ? (_smooth - oldest) * 60.0 / span : 0.0;
        _i = (_i + 1) % (WINDOW_S + 1);
        if (_n < WINDOW_S) { _n++; }

        _s.cabinFt = _smooth;
        _s.hasCabin = true;
        var gsKt = _s.fixQuality >= 2 && !_s.estimated ? _s.gsMps * Geo.KT_PER_MPS : -1.0;
        _s.phase = phase.update(_smooth, rateFpm, gsKt, 1);
    }
}

// Pure state machine, unit-tested in test/Tests.mc.
// A new phase must hold for HOLD_S seconds before it is accepted.
class PhaseDetector {
    const HOLD_S = 30;
    const CLIMB_FPM = 200.0;
    const LEVEL_FPM = 100.0;
    const TAXI_KT = 50.0;

    var current as Phase = PHASE_GROUND;
    hidden var _groundRef as Float? = null;
    hidden var _cand as Phase = PHASE_GROUND;
    hidden var _held as Number = 0;

    function initialize() {
    }

    // gsKt < 0 means "no usable GPS speed".
    function update(cabinFt as Float, rateFpm as Float, gsKt as Float, dtS as Number) as Phase {
        if (_groundRef == null) { _groundRef = cabinFt; }
        var ref = _groundRef as Float;
        var level = rateFpm < LEVEL_FPM && rateFpm > -LEVEL_FPM;
        var c = current;
        if (gsKt >= 0 && gsKt < TAXI_KT) {
            c = PHASE_GROUND;
        } else if (gsKt < 0 && level && cabinFt < ref + 500 && current != PHASE_CRUISE) {
            c = PHASE_GROUND;
        } else if (rateFpm > CLIMB_FPM) {
            c = PHASE_CLIMB;
        } else if (rateFpm < -CLIMB_FPM) {
            c = PHASE_DESCENT;
        } else if (level && (cabinFt > ref + 1000 || gsKt > 200)) {
            c = PHASE_CRUISE;
        }
        if (c == current) {
            _held = 0;
            _cand = c;
        } else {
            if (c != _cand) { _cand = c; _held = 0; }
            _held += dtS;
            if (_held >= HOLD_S) {
                current = c;
                _held = 0;
                if (c == PHASE_GROUND) { _groundRef = cabinFt; }  // new airport elevation
            }
        }
        return current;
    }
}
