import Toybox.Lang;
import Toybox.Math;
import Toybox.Position;
import Toybox.System;
import Toybox.WatchUi;

// GPS tracking: position, GPS-only altitude (Position.Info.altitude), ground
// speed, true track, distance flown, and dead reckoning when the fix is lost.
class Tracker {
    const EST_AFTER_S = 5;         // mark values as estimates after this long without a fix
    const LOST_ALERT_AFTER_S = 30; // GPS-lost alert
    const MAX_KMH = 2200.0;        // ignore position jumps faster than this
    const TRACK_POINTS_MAX = 1200; // flown-path points kept for the track view
    const OWN_PREFERRED_MS = 10000; // phone fixes are ignored this long after an own fix

    hidden var _s as FlightState;
    hidden var _hasFix as Boolean = false;
    hidden var _ownMs as Number = -1;     // last fix from the watch's own GPS
    hidden var _phoneMs as Number = -1;   // last fix from the phone

    var simulated as Boolean = false;   // debug replays only

    function hasFix() as Boolean { return _hasFix || simulated; }

    function everHadFix() as Boolean { return _hasFix; }
    hidden var _fixLat as Double = 0.0d;
    hidden var _fixLon as Double = 0.0d;
    hidden var _fixMs as Number = 0;
    hidden var _lostAlerted as Boolean = false;
    hidden var _wasEstimated as Boolean = false;
    hidden var _trackEveryS as Number = 60;
    hidden var _lastTrackMs as Number = 0;
    var flownKm as Double = 0.0d;
    var config as String = "default";

    function initialize(s as FlightState) {
        _s = s;
    }

    // GPS only (not multi-band) by default for battery; aviation mode if the
    // device accepts it ("support for higher altitudes"), otherwise normal.
    function start() as Void {
        var opts = {:acquisitionType => Position.LOCATION_CONTINUOUS} as Dictionary;
        if ((Position has :hasConfigurationSupport) && Position.hasConfigurationSupport(Position.CONFIGURATION_GPS)) {
            opts[:configuration] = Position.CONFIGURATION_GPS;
            config = "GPS";
        }
        if (Position has :POSITIONING_MODE_AVIATION) {
            opts[:mode] = Position.POSITIONING_MODE_AVIATION;
            try {
                Position.enableLocationEvents(opts, method(:onPosition));
                config += "+aviation";
                return;
            } catch (e) {
                opts.remove(:mode);
            }
        }
        Position.enableLocationEvents(opts, method(:onPosition));
    }

    function stop() as Void {
        Position.enableLocationEvents(Position.LOCATION_DISABLE, null);
    }

    function onPosition(info as Position.Info) as Void {
        var q = info.accuracy;
        var loc = info.position;
        if (q < Position.QUALITY_POOR || loc == null) {
            // LAST_KNOWN / NOT_AVAILABLE: the system's own estimate; we do our own.
            if (!phoneRecent()) { _s.fixQuality = q; }
            return;
        }
        var deg = loc.toDegrees();
        _ownMs = getApp().clockMs();
        setSource(SRC_WATCH);
        ingest(deg[0].toDouble(), deg[1].toDouble(), info.speed, info.heading, info.altitude, q);
    }

    // Seconds since the watch's own last fix (-1 = none yet).
    function ownFixAgeS() as Number {
        return _ownMs < 0 ? -1 : (getApp().clockMs() - _ownMs) / 1000;
    }

    // Unit tests: pretend the watch has just had its own fix.
    function markOwnFixForTest() as Void { _ownMs = getApp().clockMs(); }

    function phoneRecent() as Boolean {
        return _phoneMs >= 0 && getApp().clockMs() - _phoneMs < EST_AFTER_S * 1000;
    }

    // A fix relayed by the phone (degrees, m/s, degrees true, m, accuracy m).
    // The watch's own GPS wins whenever it has had a fix in the last 10 s.
    // Returns true if the fix was used.
    function ingestPhone(lat as Double, lon as Double, speed as Float?, headingDeg as Float?,
                         altM as Float?, accM as Number) as Boolean {
        var now = getApp().clockMs();
        if (_ownMs >= 0 && now - _ownMs < OWN_PREFERRED_MS) { return false; }
        if (accM <= 0 || accM > 2000) { return false; }
        var q = accM <= 50 ? Position.QUALITY_GOOD : accM <= 500 ? Position.QUALITY_USABLE : Position.QUALITY_POOR;
        _phoneMs = now;
        _s.phoneAccM = accM;
        setSource(SRC_PHONE);
        ingest(lat, lon, speed, headingDeg == null ? null : Math.toRadians(headingDeg).toFloat(), altM, q);
        return true;
    }

    hidden function setSource(src as PosSource) as Void {
        if (_s.source == src) { return; }
        var had = _hasFix;
        _s.source = src;
        if (had && !simulated) {
            WatchUi.showToast(src == SRC_PHONE ? "Using phone GPS" : "Using watch GPS", null);
        }
    }

    // One GPS fix (from the GPS, or from a debug replay). headingRad true, altM GPS.
    function ingest(lat as Double, lon as Double, speed as Float?, headingRad as Float?, altM as Float?, q as Number) as Void {
        _s.fixQuality = q;
        var now = getApp().clockMs();
        if (_hasFix) {
            var d = Geo.distanceKm(_fixLat, _fixLon, lat, lon);
            var dt = (now - _fixMs) / 1000.0d;
            if (dt > 0 && d / dt * 3600.0d < MAX_KMH) {
                flownKm += d;
            }
        }
        _fixLat = lat;
        _fixLon = lon;
        _fixMs = now;
        _hasFix = true;

        _s.posLat = lat.toFloat();
        _s.posLon = lon.toFloat();
        if (speed != null) { _s.gsMps = speed; }
        if (headingRad != null) {
            var h = Math.toDegrees(headingRad);
            _s.trackDeg = (h < 0 ? h + 360.0 : h).toFloat();
        }
        // Altitude only from a 3-D fix (QUALITY_USABLE or better).
        if (q >= Position.QUALITY_USABLE && altM != null) {
            _s.gpsAltM = altM;
            _s.hasAlt = true;
        }
        _s.estimated = false;
        _s.secsSinceFix = 0;
        if (_wasEstimated) {
            _wasEstimated = false;
            _lostAlerted = false;
            WatchUi.showToast("GPS restored", null);
            debugLog("GPS restored");
        }
        addTrackPoint(now);
    }

    hidden function addTrackPoint(now as Number) as Void {
        if (_lastTrackMs != 0 && now - _lastTrackMs < _trackEveryS * 1000) { return; }
        _lastTrackMs = now;
        var f = _s.flownPts;
        if (f.size() >= TRACK_POINTS_MAX * 2) {
            // Full: keep every other point and halve the sampling rate.
            var thin = [] as Array<Float>;
            for (var i = 0; i < f.size(); i += 4) {
                thin.add(f[i]);
                thin.add(f[i + 1]);
            }
            _s.flownPts = thin;
            _trackEveryS *= 2;
            f = thin;
        }
        f.add(_s.posLat);
        f.add(_s.posLon);
    }

    // Called once a second by the app.
    function tick(tracking as Boolean) as Void {
        if (!_hasFix) { return; }
        var secs = (getApp().clockMs() - _fixMs) / 1000;
        _s.secsSinceFix = secs;
        if (secs >= EST_AFTER_S) {
            var p = deadReckon(_fixLat, _fixLon, _s.trackDeg, _s.gsMps, secs);
            _s.posLat = p[0].toFloat();
            _s.posLon = p[1].toFloat();
            _s.estimated = true;
            _wasEstimated = true;
            if (tracking && secs >= LOST_ALERT_AFTER_S && !_lostAlerted) {
                _lostAlerted = true;
                var a = new AlertInfo(ALERT_GPS_LOST);
                a.trackDeg = _s.trackDeg.toNumber();
                a.gsKt = (_s.gsMps * Geo.KT_PER_MPS).toNumber();
                a.lastFixS = secs;
                a.phone = _s.source == SRC_PHONE;
                showAlert(a);
            }
        }
        updateRouteProgress();
    }

    function updateRouteProgress() as Void {
        if (!_s.hasDest) { return; }
        var d = Geo.distanceKm(_s.posLat, _s.posLon, _s.destLat, _s.destLon);
        _s.distLeftKm = d.toFloat();
        _s.timeLeftS = _s.gsMps > 25.0 ? (d * 1000.0d / _s.gsMps).toNumber() : 0;
    }
}

// Position after flying secs at a constant true track and ground speed.
function deadReckon(lat as Numeric, lon as Numeric, trackDeg as Numeric, gsMps as Numeric, secs as Numeric) as Array<Double> {
    return Geo.destination(lat, lon, trackDeg, gsMps.toDouble() * secs.toDouble() / 1000.0d);
}
