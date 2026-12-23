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

    // Choosing between the watch's own GPS and the phone's (docs/phone-protocol.md).
    const AVAIL_MS = 10000;          // a source with no fix for this long is unavailable
    const SWITCH_BETTER = 0.7;       // the other source must be under 70 % of the current error...
    const SWITCH_HOLD_MS = 15000;    // ...for this long...
    const SWITCH_GAP_MS = 60000;     // ...and at most one such switch a minute
    const DOUBT_MS = 120000;         // a source that disagreed with the track counts 4x worse
    const VEL_ERR_MPS = 3.0;         // error growth of a fix with age (speed and heading uncertainty)
    const PHONE_DEFAULT_AGE_MS = 1000;   // phone fix without a timestamp (older phone app)
    const PHONE_MAX_AGE_MS = 15000;      // older than this: not used
    const PAUSE_GOOD_M = 30.0;       // pause the watch GPS while the phone is under this...
    const PAUSE_AFTER_MS = 300000;   // ...for 5 minutes
    const RECHECK_EVERY_MS = 900000; // while paused, turn the GPS on every 15 minutes...
    const RECHECK_FOR_MS = 120000;   // ...for 2 minutes
    const RESUME_GAP_MS = 20000;     // and at once if the phone's fixes stop for 20 s

    hidden var _s as FlightState;
    hidden var _hasFix as Boolean = false;
    hidden var _ownMs as Number = -1;     // last fix from the watch's own GPS
    hidden var _phoneMs as Number = -1;   // last fix from the phone

    var mode as Number = MODE_BEST;       // set from the "posSource" setting
    var pauseWatchGps as Boolean = false; // "pauseWatchGps" setting
    var gpsPaused as Boolean = false;
    var utc as UtcClock = new UtcClock();
    var lastSwitchMs as Number = -1;

    // Latest fix from each source: lat, lon (degrees), speed (m/s, -1 none), track (degrees
    // true, -1 none), error when it arrived (m), residual against the track (m, -1 none).
    hidden var _w as Array<Double> = [0.0d, 0.0d, -1.0d, -1.0d, 0.0d, -1.0d] as Array<Double>;
    hidden var _p as Array<Double> = [0.0d, 0.0d, -1.0d, -1.0d, 0.0d, -1.0d] as Array<Double>;
    hidden var _jitW as Double = 0.0d;    // smoothed jump size of the watch's fixes
    hidden var _doubtWUntil as Number = -1;
    hidden var _doubtPUntil as Number = -1;
    hidden var _betterSince as Number = -1;
    hidden var _phoneGoodSince as Number = -1;
    hidden var _pausedAt as Number = -1;
    hidden var _started as Boolean = false;
    hidden var _stoppedForPause as Boolean = false;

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
        _started = true;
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
        _started = false;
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
        var app = getApp();
        utc.observe(app.epochS(), app.clockMs());
        ingestWatch(deg[0].toDouble(), deg[1].toDouble(), info.speed, info.heading, info.altitude, q);
    }

    // A fix from the watch's own GPS (also called by the unit tests). headingRad true.
    // Returns true if the fix was used.
    function ingestWatch(lat as Double, lon as Double, speed as Float?, headingRad as Float?,
                         altM as Float?, q as Number) as Boolean {
        var now = getApp().clockMs();
        var res = residualM(lat, lon, now);
        if (res >= 0) { _jitW = 0.8d * _jitW + 0.2d * res; }
        var err = watchBaseErr(q).toDouble();
        if (_jitW > err) { err = _jitW; }
        var hd = headingRad == null ? -1.0d : Math.toDegrees(headingRad).toDouble();
        if (hd < 0 && headingRad != null) { hd += 360.0d; }
        _w = [lat, lon, speed == null ? -1.0d : speed.toDouble(), hd, err, res] as Array<Double>;
        _ownMs = now;
        checkAgreement(true, now);
        if (choose(now) != SRC_WATCH) { return false; }
        setSource(SRC_WATCH);
        ingest(lat, lon, speed, headingRad, altM, q);
        return true;
    }

    // Connect IQ gives the watch's accuracy only as a grade; these are starting guesses,
    // to be tuned from the trip records (both sources are logged).
    function watchBaseErr(q as Number) as Float {
        return q >= Position.QUALITY_GOOD ? 20.0 : q >= Position.QUALITY_USABLE ? 80.0 : 300.0;
    }

    // Seconds since the watch's own last fix (-1 = none yet).
    function ownFixAgeS() as Number {
        return _ownMs < 0 ? -1 : (getApp().clockMs() - _ownMs) / 1000;
    }


    function phoneRecent() as Boolean {
        return _phoneMs >= 0 && getApp().clockMs() - _phoneMs < EST_AFTER_S * 1000;
    }

    // A fix relayed by the phone (degrees, m/s, degrees true, m, accuracy m, and when it
    // was taken in ms since UTC midnight, or -1 if the phone didn't say). The fix is moved
    // forward along its track by its age, which is mostly Bluetooth and Garmin Connect.
    // Returns true if the fix was used.
    function ingestPhone(lat as Double, lon as Double, speed as Float?, headingDeg as Float?,
                         altM as Float?, accM as Number, tmMs as Number) as Boolean {
        var now = getApp().clockMs();
        if (accM <= 0 || accM > 2000) { return false; }
        var age = tmMs < 0 ? PHONE_DEFAULT_AGE_MS : utc.ageMs(tmMs, now);
        if (age > PHONE_MAX_AGE_MS) { return false; }
        if (age < 0) { age = 0; }
        var sp = speed == null ? -1.0d : speed.toDouble();
        var hd = headingDeg == null ? -1.0d : headingDeg.toDouble();
        if (sp > 0 && hd >= 0 && age > 0) {
            var p = deadReckon(lat, lon, hd, sp, age / 1000.0d);
            lat = p[0];
            lon = p[1];
        }
        var err = accM + VEL_ERR_MPS * age / 1000.0d;
        var res = residualM(lat, lon, now);
        _p = [lat, lon, sp, hd, err, res] as Array<Double>;
        _phoneMs = now;
        lastPhoneAgeMs = age;
        checkAgreement(false, now);
        if (choose(now) != SRC_PHONE) { return false; }
        var q = err <= 50 ? Position.QUALITY_GOOD : err <= 500 ? Position.QUALITY_USABLE : Position.QUALITY_POOR;
        _s.phoneAccM = err.toNumber();
        setSource(SRC_PHONE);
        ingest(lat, lon, speed, headingDeg == null ? null : Math.toRadians(headingDeg).toFloat(), altM, q);
        return true;
    }

    var lastPhoneAgeMs as Number = -1;   // how late the last phone fix arrived

    // ------------------------------------------------ choosing a source
    function watchAvailable(now as Number) as Boolean {
        return !gpsPaused && _ownMs >= 0 && now - _ownMs < AVAIL_MS;
    }

    function phoneAvailable(now as Number) as Boolean {
        return _phoneMs >= 0 && now - _phoneMs < AVAIL_MS;
    }

    // Current error of each source in m, grown by its age; -1 = unavailable.
    function watchErrM(now as Number) as Double {
        if (!watchAvailable(now)) { return -1.0d; }
        return _w[4] + VEL_ERR_MPS * (now - _ownMs) / 1000.0d;
    }

    function phoneErrM(now as Number) as Double {
        if (!phoneAvailable(now)) { return -1.0d; }
        return _p[4] + VEL_ERR_MPS * (now - _phoneMs) / 1000.0d;
    }

    // The error used for choosing: 4x while a source is in doubt.
    hidden function rankErr(watch as Boolean, now as Number) as Double {
        var e = watch ? watchErrM(now) : phoneErrM(now);
        return inDoubt(watch, now) ? e * 4.0d : e;
    }

    function inDoubt(watch as Boolean, now as Number) as Boolean {
        return (watch ? _doubtWUntil : _doubtPUntil) > now;
    }

    // Which source to use now (SRC_WATCH or SRC_PHONE). Leaving a source that has stopped
    // is immediate; switching between two working sources needs the other one to be clearly
    // better for 15 s, and happens at most once a minute.
    function choose(now as Number) as PosSource {
        var wa = watchAvailable(now);
        var pa = phoneAvailable(now);
        var cur = _s.source == SRC_PHONE ? SRC_PHONE : SRC_WATCH;
        if (!wa && !pa) { return cur; }
        if (!wa) { _betterSince = -1; return SRC_PHONE; }
        if (!pa) { _betterSince = -1; return SRC_WATCH; }
        if (mode == MODE_WATCH_FIRST) { return SRC_WATCH; }
        if (mode == MODE_PHONE_FIRST) { return SRC_PHONE; }
        var ew = rankErr(true, now);
        var ep = rankErr(false, now);
        if (!_hasFix) { return ep < ew ? SRC_PHONE : SRC_WATCH; }
        var curErr = cur == SRC_PHONE ? ep : ew;
        var othErr = cur == SRC_PHONE ? ew : ep;
        if (othErr < SWITCH_BETTER * curErr) {
            if (_betterSince < 0) { _betterSince = now; }
            if (now - _betterSince >= SWITCH_HOLD_MS && (lastSwitchMs < 0 || now - lastSwitchMs >= SWITCH_GAP_MS)) {
                return cur == SRC_PHONE ? SRC_WATCH : SRC_PHONE;
            }
        } else {
            _betterSince = -1;
        }
        return cur;
    }

    // Where the aircraft should be now, from the last fix used: [lat, lon], or null.
    hidden function predictNow(now as Number) as Array<Double>? {
        if (!_hasFix) { return null; }
        var secs = (now - _fixMs) / 1000.0d;
        if (secs > 60) { return null; }   // too old to judge a new fix by
        return deadReckon(_fixLat, _fixLon, _s.trackDeg, _s.gsMps, secs);
    }

    // Distance in m from a new fix to the predicted position (-1 = nothing to compare).
    hidden function residualM(lat as Double, lon as Double, now as Number) as Double {
        var p = predictNow(now);
        if (p == null) { return -1.0d; }
        return Geo.distanceKm(p[0], p[1], lat, lon) * 1000.0d;
    }

    // When both sources have fixes that are further apart than their errors allow, the one
    // that fits the recent track worse is in doubt for 2 minutes.
    hidden function checkAgreement(fromWatch as Boolean, now as Number) as Void {
        if (!watchAvailable(now) || !phoneAvailable(now)) { return; }
        var other = fromWatch ? _p : _w;
        var mine = fromWatch ? _w : _p;
        var otherMs = fromWatch ? _phoneMs : _ownMs;
        var o = [other[0], other[1]] as Array<Double>;
        if (other[2] > 0 && other[3] >= 0) {
            o = deadReckon(other[0], other[1], other[3], other[2], (now - otherMs) / 1000.0d);
        }
        var d = Geo.distanceKm(o[0], o[1], mine[0], mine[1]) * 1000.0d;
        var allowed = 3.0d * (watchErrM(now) + phoneErrM(now)) + 50.0d;
        if (d <= allowed) { return; }
        var rw = _w[5];
        var rp = _p[5];
        if (rw < 0 || rp < 0) { return; }
        if (rw > rp) { _doubtWUntil = now + DOUBT_MS; } else { _doubtPUntil = now + DOUBT_MS; }
    }

    // The watch wants phone fixes: to compare (best fix), or because it has no good fix of
    // its own. The phone pauses its relay only when this is false.
    function needsPhone(now as Number) as Boolean {
        if (mode == MODE_PHONE_FIRST || gpsPaused) { return true; }
        var ew = watchErrM(now);
        if (ew < 0) { return true; }
        return mode == MODE_BEST ? ew > 25.0d : false;
    }

    // ------------------------------------------------ pausing the watch's GPS
    hidden function updatePause(now as Number) as Void {
        if (simulated) { return; }
        var allowed = pauseWatchGps && mode == MODE_BEST;
        if (gpsPaused) {
            var phoneGone = _phoneMs < 0 || now - _phoneMs > RESUME_GAP_MS;
            if (!allowed || phoneGone || now - _pausedAt >= RECHECK_EVERY_MS) {
                gpsPaused = false;
                if (_stoppedForPause) { _stoppedForPause = false; start(); }
                // After a routine check, pause again once the phone has stayed good for 2 min.
                _phoneGoodSince = (!allowed || phoneGone) ? -1 : now - PAUSE_AFTER_MS + RECHECK_FOR_MS;
                if (phoneGone) { WatchUi.showToast("Watch GPS on", null); }
            }
            return;
        }
        var pe = phoneErrM(now);
        if (allowed && _s.source == SRC_PHONE && pe >= 0 && pe <= PAUSE_GOOD_M) {
            if (_phoneGoodSince < 0) { _phoneGoodSince = now; }
            if (now - _phoneGoodSince >= PAUSE_AFTER_MS) {
                gpsPaused = true;
                _pausedAt = now;
                if (_started) { stop(); _stoppedForPause = true; }
                WatchUi.showToast("Watch GPS paused", null);
            }
        } else {
            _phoneGoodSince = -1;
        }
    }

    hidden function setSource(src as PosSource) as Void {
        if (_s.source == src) { return; }
        var had = _hasFix;
        var now = getApp().clockMs();
        var otherStopped = src == SRC_PHONE ? !watchAvailable(now) : !phoneAvailable(now);
        _s.source = src;
        if (had) { lastSwitchMs = now; }   // the first choice isn't a switch
        _betterSince = -1;
        if (had && !simulated) {
            var why;
            if (otherStopped) {
                why = src == SRC_PHONE ? "Phone GPS: no watch fix" : "Watch GPS: phone stopped";
            } else if (mode == MODE_BEST) {
                why = src == SRC_PHONE ? "Phone GPS: more accurate" : "Watch GPS: more accurate";
            } else {
                why = src == SRC_PHONE ? "Using phone GPS" : "Using watch GPS";
            }
            WatchUi.showToast(why, null);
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
        var app = getApp();
        utc.observe(app.epochS(), app.clockMs());
        updatePause(app.clockMs());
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

const MODE_BEST = 0;          // "posSource" setting: the more accurate fix
const MODE_WATCH_FIRST = 1;   // the watch's own GPS whenever it has a fix
const MODE_PHONE_FIRST = 2;   // the phone's whenever it sends fixes
const DAY_MS = 86400000;

// Milliseconds since UTC midnight, from the wall clock (whole seconds) and the millisecond
// timer. Each look at the wall clock says the true time is within [s, s + 1) seconds; the
// looks happen at different points within the second (timer ticks, GPS fixes, phone
// messages), so intersecting them narrows the offset to a few tens of milliseconds.
class UtcClock {
    hidden var _lo as Number = 0;     // bounds of (ms of day - timer ms)
    hidden var _hi as Number = 0;
    hidden var _set as Boolean = false;

    function initialize() {
    }

    function observe(epochS as Number, timerMs as Number) as Void {
        var lo = (epochS % 86400) * 1000 - timerMs;
        if (_set) {
            // Keep the new bounds next to the old ones across midnight.
            var mid = (_lo + _hi) / 2;
            while (lo - mid > DAY_MS / 2) { lo -= DAY_MS; }
            while (mid - lo > DAY_MS / 2) { lo += DAY_MS; }
            var nlo = lo > _lo - 1 ? lo : _lo - 1;                 // allow 1 ms of drift per look
            var nhi = lo + 1000 < _hi + 1 ? lo + 1000 : _hi + 1;
            if (nlo <= nhi) {
                _lo = nlo;
                _hi = nhi;
                return;
            }
        }
        _lo = lo;          // first look, or the clock was changed
        _hi = lo + 1000;
        _set = true;
    }

    function isSet() as Boolean { return _set; }

    function width() as Number { return _hi - _lo; }

    function msOfDay(timerMs as Number) as Number {
        var v = (timerMs + (_lo + _hi) / 2) % DAY_MS;
        return v < 0 ? v + DAY_MS : v;
    }

    // Age in ms of something stamped tmMs (ms of UTC day), allowing for midnight.
    function ageMs(tmMs as Number, timerMs as Number) as Number {
        var a = msOfDay(timerMs) - tmMs;
        if (a > DAY_MS / 2) { a -= DAY_MS; }
        if (a < -DAY_MS / 2) { a += DAY_MS; }
        return a;
    }
}
