import Toybox.Lang;
import Toybox.Test;

// Phone link: trip rows, phone fixes and packs sent by the phone.

(:test)
function testTripRowPacking(logger as Logger) as Boolean {
    var s = new FlightState();
    s.posLat = -35.3069; s.posLon = 149.1950;
    s.gpsAltM = 11278.0; s.hasAlt = true;
    s.cabinFt = 6400.0; s.hasCabin = true;
    s.phase = PHASE_CRUISE;
    s.heartRate = 72; s.spo2 = 94;
    s.source = SRC_PHONE;
    var r = encodeRow(s, 37);
    var a = r[2];
    var b = r[3];
    logger.debug("row " + r);
    return r[0] == -353069 && r[1] == 1491950
        && (a & 8191) == 3700 && ((a >> 13) & 2047) == 640 && ((a >> 24) & 3) == 1 && ((a >> 26) & 3) == 2
        && (b & 4095) == 37 && ((b >> 12) & 255) == 72 && ((b >> 20) & 127) == 94;
}

(:test)
function testTripRowSourceEstimate(logger as Logger) as Boolean {
    var s = new FlightState();
    s.estimated = true;
    var dr = (encodeRow(s, 0)[2] >> 24) & 3;
    s.routeEstimate = true;
    var re = (encodeRow(s, 0)[2] >> 24) & 3;
    return dr == 2 && re == 3;
}

(:test)
function testTripLogThins(logger as Logger) as Boolean {
    var log = new TripLog();
    var s = new FlightState();
    for (var m = 0; m <= 480; m++) { log.sample(s, m * 60); }
    // 481 samples: full at 480 rows, thinned to 240, then one more.
    logger.debug("rows " + log.rows.size() / 4 + " every " + log.everyS);
    return log.rows.size() == 241 * 4 && log.everyS == 120;
}

(:test)
function testPhonePackFlow(logger as Logger) as Boolean {
    var app = getApp();
    var link = new PhoneLink();
    link.handle({"t" => "p0", "n" => 1, "ix" => sampleIndex("2026-12-22")});
    var receiving = app.pack.busy() && app.state.downloading;
    link.handle({"t" => "pp", "i" => 1, "d" => samplePack("2026-12-22", 2)});
    var ok = receiving && !app.pack.busy() && app.pack.loaded && app.pack.date.equals("2026-12-22")
             && app.pack.ids.size() == 3 && app.pack.fromPhone() && !app.state.downloading;
    return ok;
}

(:test)
function testPhonePackBadPartKeepsOld(logger as Logger) as Boolean {
    var app = getApp();
    var link = new PhoneLink();
    link.handle({"t" => "p0", "n" => 1, "ix" => sampleIndex("2026-12-22")});
    link.handle({"t" => "pp", "i" => 1, "d" => samplePack("2026-12-22", 1)});
    link.handle({"t" => "p0", "n" => 1, "ix" => sampleIndex("2026-12-30")});
    link.handle({"t" => "pp", "i" => 1, "d" => {"v" => 1, "part" => 7, "zones" => []}});
    app.pack.load();
    return !app.pack.busy() && app.pack.date.equals("2026-12-22") && app.state.lastError.find("wrong part") != null;
}

(:test)
function testPhoneFixUsedWithoutOwnGps(logger as Logger) as Boolean {
    var s = new FlightState();
    var t = new Tracker(s);
    var used = t.ingestPhone(-35.5d, 148.9d, 230.0, 231.0, 11270.0, 14, -1);
    var bad = t.ingestPhone(-35.5d, 148.9d, 230.0, 231.0, 11270.0, 0, -1);   // no accuracy: rejected
    // No timestamp: taken as 1 s old, so moved 230 m along 231° and 3 m less accurate.
    return used && !bad && s.source == SRC_PHONE && s.phoneAccM == 17 && s.fixQuality == 4
        && (s.posLat + 35.5).abs() < 0.003 && (s.posLat + 35.5).abs() > 0.0005
        && (s.trackDeg - 231.0).abs() < 0.5 && s.hasAlt;
}

(:test)
function testWatchKeptWhenPhoneOnlySlightlyBetter(logger as Logger) as Boolean {
    // Watch in use with a good fix (about 20 m); a 14 m phone fix (17 m after 1 s) is not
    // 30 % better, so the watch stays, however long it lasts.
    var app = getApp();
    var s = new FlightState();
    var t = new Tracker(s);
    var used = false;
    for (var k = 0; k < 6; k++) {
        app.replayMs = 100000 + k * 5000;
        t.ingestWatch(-35.5d, 148.9d, 0.0, null, null, 4);
        if (t.ingestPhone(-35.5d, 148.9d, 0.0, null, null, 14, -1)) { used = true; }
    }
    app.replayMs = -1;
    return !used && s.source == SRC_WATCH;
}

// ------------------------------------------------ choosing the more accurate fix

(:test)
function testUtcClockNarrows(logger as Logger) as Boolean {
    // True time = timer + 999,800 ms. Looks at the whole-second wall clock at different
    // points within the second narrow the estimate.
    var c = new UtcClock();
    var looks = [500, 1200, 1950, 2190, 2210, 2730] as Array<Number>;
    for (var i = 0; i < looks.size(); i++) {
        var T = looks[i];
        c.observe((T + 999800) / 1000, T);
    }
    var est = c.msOfDay(3000);
    logger.debug("width " + c.width() + " est " + est);
    return c.width() < 40 && (est - 1002800).abs() < 40;
}

(:test)
function testUtcClockAcrossMidnight(logger as Logger) as Boolean {
    var c = new UtcClock();
    c.observe(86399, 0);                     // 23:59:59 UTC
    var a = c.ageMs(86399900, 600);          // stamped 23:59:59.9, now just after midnight
    return c.msOfDay(600) < 1000 && a > -400 && a < 800;
}

(:test)
function testPhoneFixMovedForwardByAge(logger as Logger) as Boolean {
    var app = getApp();
    app.replayMs = 10000;
    var s = new FlightState();
    var t = new Tracker(s);
    t.utc.observe(36000, 10000);             // 10:00:00 UTC at timer 10,000 ms
    var nowMs = t.utc.msOfDay(10000);
    // 250 m/s due east, 2 s old: moved 500 m east. 10 m + 3 m/s x 2 s = 16 m.
    var used = t.ingestPhone(0.0d, 0.0d, 250.0, 90.0, null, 10, nowMs - 2000);
    var stale = t.ingestPhone(0.0d, 0.0d, 250.0, 90.0, null, 10, nowMs - 20000);
    app.replayMs = -1;
    logger.debug("lon " + s.posLon + " acc " + s.phoneAccM);
    return used && !stale && (s.posLon - 0.0044916).abs() < 0.0002 && s.posLat.abs() < 0.0001 && s.phoneAccM == 16;
}

(:test)
function testBestFixSwitchesAfterHold(logger as Logger) as Boolean {
    var app = getApp();
    var s = new FlightState();
    var t = new Tracker(s);
    var ms = 100000;
    app.replayMs = ms;
    var first = t.ingestWatch(0.0d, 0.0d, 0.0, null, null, 3);        // usable: about 80 m
    var early = false;
    var at = -1;
    for (var k = 0; k < 5 && at < 0; k++) {
        app.replayMs = ms + k * 5000;
        t.ingestWatch(0.0d, 0.0d, 0.0, null, null, 3);
        var used = t.ingestPhone(0.0d, 0.0d, 0.0, null, null, 10, -1);   // about 13 m
        if (used) { at = k * 5000; }
        if (used && k * 5000 < 15000) { early = true; }
    }
    app.replayMs = -1;
    logger.debug("first " + first + " switched at " + at);
    return first && !early && at == 15000 && s.source == SRC_PHONE;
}

(:test)
function testSwitchesAtOnceWhenSourceStops(logger as Logger) as Boolean {
    var app = getApp();
    var s = new FlightState();
    var t = new Tracker(s);
    app.replayMs = 100000;
    t.ingestPhone(0.0d, 0.0d, 0.0, null, null, 10, -1);
    t.ingestWatch(0.0d, 0.0d, 0.0, null, null, 3);
    var phoneFirst = s.source == SRC_PHONE;
    app.replayMs = 110500;                    // phone silent for 10.5 s
    var used = t.ingestWatch(0.0d, 0.0d, 0.0, null, null, 3);
    app.replayMs = -1;
    return phoneFirst && used && s.source == SRC_WATCH;
}

(:test)
function testWatchFirstIgnoresBetterPhone(logger as Logger) as Boolean {
    var app = getApp();
    var s = new FlightState();
    var t = new Tracker(s);
    t.mode = MODE_WATCH_FIRST;
    var anyUsed = false;
    for (var k = 0; k < 8; k++) {
        app.replayMs = 100000 + k * 5000;
        t.ingestWatch(0.0d, 0.0d, 0.0, null, null, 2);           // poor
        if (t.ingestPhone(0.0d, 0.0d, 0.0, null, null, 5, -1)) { anyUsed = true; }
    }
    app.replayMs = -1;
    return !anyUsed && s.source == SRC_WATCH;
}

(:test)
function testDisagreementPutsPhoneInDoubt(logger as Logger) as Boolean {
    var app = getApp();
    var s = new FlightState();
    var t = new Tracker(s);
    app.replayMs = 100000;
    t.ingestWatch(0.0d, 0.0d, 0.0, null, null, 4);
    app.replayMs = 101000;
    t.ingestWatch(0.0d, 0.0d, 0.0, null, null, 4);           // fits the track
    t.ingestPhone(0.045d, 0.0d, 0.0, null, null, 10, -1);     // 5 km away
    var now = app.clockMs();
    var ok = t.inDoubt(false, now) && !t.inDoubt(true, now);
    app.replayMs = -1;
    return ok;
}

(:test)
function testNeedsPhone(logger as Logger) as Boolean {
    var app = getApp();
    app.replayMs = 100000;
    var s = new FlightState();
    var t = new Tracker(s);
    var none = t.needsPhone(100000);                       // no fix of its own
    t.ingestWatch(0.0d, 0.0d, 0.0, null, null, 4);         // good: about 20 m
    var good = t.needsPhone(100000);
    var t2 = new Tracker(new FlightState());
    t2.ingestWatch(0.0d, 0.0d, 0.0, null, null, 3);        // usable: about 80 m
    var usable = t2.needsPhone(100000);
    t2.mode = MODE_WATCH_FIRST;
    var watchFirst = t2.needsPhone(100000);
    app.replayMs = -1;
    return none && !good && usable && !watchFirst;
}

(:test)
function testPausesAndResumesWatchGps(logger as Logger) as Boolean {
    var app = getApp();
    var s = new FlightState();
    var t = new Tracker(s);
    t.pauseWatchGps = true;
    var pausedAt = -1;
    for (var sec = 0; sec <= 320 && pausedAt < 0; sec++) {
        app.replayMs = 100000 + sec * 1000;
        if (sec % 5 == 0) { t.ingestPhone(0.0d, 0.0d, 0.0, null, null, 9, -1); }
        t.tick(false);
        if (t.gpsPaused) { pausedAt = sec; }
    }
    // Phone stops: the watch GPS comes back within about 20 s.
    var resumedAfter = -1;
    for (var k = 1; k <= 30 && resumedAfter < 0; k++) {
        app.replayMs = 100000 + (pausedAt + k) * 1000;
        t.tick(false);
        if (!t.gpsPaused) { resumedAfter = k; }
    }
    app.replayMs = -1;
    logger.debug("paused at " + pausedAt + " s, resumed after " + resumedAfter + " s");
    return pausedAt >= 300 && pausedAt <= 306 && resumedAfter > 0 && resumedAfter <= 25 && t.needsPhone(0) == true;
}
