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
    var used = t.ingestPhone(-35.5d, 148.9d, 230.0, 231.0, 11270.0, 14);
    var bad = t.ingestPhone(-35.5d, 148.9d, 230.0, 231.0, 11270.0, 0);   // no accuracy: rejected
    return used && !bad && s.source == SRC_PHONE && s.phoneAccM == 14 && s.fixQuality == 4
        && (s.posLat + 35.5).abs() < 0.001 && (s.trackDeg - 231.0).abs() < 0.5 && s.hasAlt;
}

(:test)
function testOwnGpsWinsOverPhone(logger as Logger) as Boolean {
    var s = new FlightState();
    var t = new Tracker(s);
    t.markOwnFixForTest();
    return !t.ingestPhone(-35.5d, 148.9d, 230.0, 231.0, 11270.0, 14) && s.source == SRC_WATCH;
}
