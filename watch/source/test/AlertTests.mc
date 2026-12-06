import Toybox.Lang;
import Toybox.Test;

// Box zone in degrees.
function boxZone(id as String, t as String, lat0 as Float, lon0 as Float, lat1 as Float, lon1 as Float,
                 f as Number, fr as Number, c as Number, cr as Number) as Zone {
    var p = [(lat0 * 1000).toNumber(), (lon0 * 1000).toNumber(), (lat0 * 1000).toNumber(), (lon1 * 1000).toNumber(),
             (lat1 * 1000).toNumber(), (lon1 * 1000).toNumber(), (lat1 * 1000).toNumber(), (lon0 * 1000).toNumber()];
    return new Zone({"id" => id, "t" => t, "n" => "FIR " + id, "s" => "EASA",
                     "f" => f, "fr" => fr, "c" => c, "cr" => cr, "p" => p});
}

// ---------------------------------------------------------------- geometry

(:test)
function testPointInRingSquareAndConcave(logger as Logger) as Boolean {
    var sq = [0.0, 0.0, 0.0, 1000.0, 1000.0, 1000.0, 1000.0, 0.0] as Array<Float>;
    var ok = pointInRing(sq, 500.0, 500.0) && !pointInRing(sq, 500.0, 1500.0) && !pointInRing(sq, -1.0, 500.0);
    // L-shape: the notch (top right) is outside.
    var l = [0.0, 0.0, 0.0, 2000.0, 1000.0, 2000.0, 1000.0, 1000.0, 2000.0, 1000.0, 2000.0, 0.0] as Array<Float>;
    ok = ok && pointInRing(l, 500.0, 1500.0) && pointInRing(l, 1500.0, 500.0) && !pointInRing(l, 1500.0, 1500.0);
    return ok;
}

(:test)
function testInsideZoneAcrossAntimeridian(logger as Logger) as Boolean {
    // Zone from 179°E to 181°E (= 179°W) in the pack's unwrapped longitudes.
    var z = new Zone({"id" => "X", "t" => "C", "n" => "X", "s" => "EASA", "f" => 0, "fr" => 0, "c" => 99999, "cr" => 2,
                      "p" => [10000, 179000, 10000, 181000, 12000, 181000, 12000, 179000]});
    return insideZone(z, 11.0, -179.5) && insideZone(z, 11.0, 179.5) && !insideZone(z, 11.0, -178.5);
}

(:test)
function testEdgeDistance(logger as Logger) as Boolean {
    var z = boxZone("E", "C", 0.0, 0.0, 1.0, 1.0, 0, 0, 99999, 2);
    var c = edgeDistanceKm(z, 0.5, 0.5);
    var o = edgeDistanceKm(z, 0.5, 1.1);
    logger.debug("centre " + c + " outside " + o);
    return near(c, 55.6, 0.5) && near(o, 11.1, 0.3);
}

(:test)
function testAltitudeBand(logger as Logger) as Boolean {
    var z = boxZone("B", "R", 0.0, 0.0, 1.0, 1.0, 0, 0, 26000, 2);   // SFC–FL260
    var ok = inBand(z, 25800.0, true, 500) && inBand(z, 26400.0, true, 500) && !inBand(z, 27000.0, true, 500);
    ok = ok && inBand(z, 37000.0, false, 500);                         // unknown altitude: assume in band
    var agl = boxZone("A", "D", 0.0, 0.0, 1.0, 1.0, 0, 0, 3000, 0);  // SFC–3,000 ft AGL
    ok = ok && inBand(agl, 7500.0, true, 500) && !inBand(agl, 9000.0, true, 500);
    var high = boxZone("H", "C", 0.0, 0.0, 1.0, 1.0, 25000, 2, 99999, 2);  // FL250 and above
    ok = ok && !inBand(high, 20000.0, true, 500) && inBand(high, 24600.0, true, 500);
    return ok;
}

// ---------------------------------------------------------------- engine

// Small horizon and coarse steps keep each test call under the simulator's
// watchdog limit; the logic is the same.
function testEngine(zones as Array<Zone>) as AlertEngine {
    var e = new AlertEngine();
    e.horizonS = 2400;
    e.fineUntilS = 2400;
    e.stepKm = 15.0;
    e.setZones(zones, "2026-12-04");
    return e;
}

// Fly due east along 1°N at 480 kt; zone is the box 0–2°N, 10–12°E.
// Starts 45 min before the boundary. Returns the alerts as "kind@t" text.
function flyEast(e as AlertEngine, fromS as Number, toS as Number, stepS as Number, altFt as Float,
                 log as Array<String>) as Void {
    var gs = 480.0 / Geo.KT_PER_MPS;
    var startLon = 10.0 - gs * 2700 / 1000.0 / 111.195;   // 45 min west of the zone
    for (var t = fromS; t <= toS; t += stepS) {
        var p = deadReckon(1.0, startLon, 90.0, gs, t);
        var ev = e.update(p[0].toFloat(), p[1].toFloat(), 90.0, gs, altFt, true, t);
        for (var i = 0; i < ev.size(); i++) {
            var k = ev[i].kind;
            var name = k == ALERT_AHEAD ? "ahead" + ev[i].minutes : k == ALERT_ENTRY ? "entry" : k == ALERT_EXIT ? "exit" : "other";
            log.add(name + "@" + t);
        }
    }
}

(:test)
function testWarningsFireOnceAtTheRightTime(logger as Logger) as Boolean {
    var e = testEngine([boxZone("CZIB-T", "C", 0.0, 10.0, 2.0, 12.0, 0, 0, 99999, 2)]);
    var log = [] as Array<String>;
    flyEast(e, 0, 2400, 10, 37000.0, log);
    logger.debug("alerts: " + log.toString());
    // Entry is at t = 2700 s. 30-min warning when <= 30 min (t ≈ 900–960),
    // 10-min warning when <= 10 min (t ≈ 2100–2160).
    if (log.size() != 2) { return false; }
    var t30 = log[0].substring(log[0].find("@") + 1, log[0].length()).toNumber();
    var t10 = log[1].substring(log[1].find("@") + 1, log[1].length()).toNumber();
    return log[0].find("ahead30") == 0 && log[1].find("ahead10") == 0
        && t30 >= 880 && t30 <= 980 && t10 >= 2080 && t10 <= 2180;
}

(:test)
function testEntryAndExitWithHysteresis(logger as Logger) as Boolean {
    var e = testEngine([boxZone("CZIB-T", "C", 0.0, 10.0, 2.0, 12.0, 0, 0, 99999, 2)]);
    var log = [] as Array<String>;
    // From 2 min before the boundary to well past the far side (zone is ~222 km = 15 min wide).
    flyEast(e, 2580, 3900, 5, 37000.0, log);
    logger.debug("alerts: " + log.toString() + " inside=" + e.insideId);
    // Expect a 10-min warning (first seen inside the window), one entry just
    // after 2700 s (0.5 km in), one exit after ~3600 s + 2 km.
    var ok = log.size() == 3 && log[0].find("ahead") == 0 && log[1].find("entry@") == 0 && log[2].find("exit@") == 0;
    if (!ok) { return false; }
    var te = log[1].substring(6, log[1].length()).toNumber();
    var tx = log[2].substring(5, log[2].length()).toNumber();
    return te >= 2700 && te <= 2715 && tx >= 3600 && tx <= 3640;
}

(:test)
function testBoundaryJitterDoesNotRepeat(logger as Logger) as Boolean {
    var z = boxZone("CZIB-J", "C", 0.0, 10.0, 2.0, 12.0, 0, 0, 99999, 2);
    var e = testEngine([z]);
    var gs = 480.0 / Geo.KT_PER_MPS;
    var log = [] as Array<String>;
    // Wander across the western boundary, 1 km in and 1 km out, for 5 minutes:
    // exactly one entry (1 km in is past the 0.5 km threshold) and no exit,
    // because leaving needs 2 km.
    for (var t = 0; t < 300; t += 5) {
        var dx = (t / 5) % 2 == 0 ? 1.0 : -1.0;   // km east/west of the boundary
        var lon = 10.0 + dx / 111.195;
        var ev = e.update(1.0, lon.toFloat(), 90.0, gs, 37000.0, true, t);
        for (var i = 0; i < ev.size(); i++) { log.add(ev[i].kind.toString() + "@" + t); }
    }
    logger.debug("jitter alerts: " + log.toString());
    var entries = 0;
    var exits = 0;
    for (var i = 0; i < log.size(); i++) {
        if (log[i].find(ALERT_ENTRY.toString() + "@") == 0) { entries++; }
        if (log[i].find(ALERT_EXIT.toString() + "@") == 0) { exits++; }
    }
    return entries == 1 && exits == 0;
}

(:test)
function testAltitudeOutsideBandSuppressesAlerts(logger as Logger) as Boolean {
    // Restricted area SFC–FL250 under a cruise at FL370: nothing fires.
    var e = testEngine([boxZone("R-1", "R", 0.0, 10.0, 2.0, 12.0, 0, 0, 25000, 2)]);
    var log = [] as Array<String>;
    flyEast(e, 0, 2400, 20, 37000.0, log);
    flyEast(e, 2600, 3900, 10, 37000.0, log);
    logger.debug("alerts: " + log.toString());
    return log.size() == 0;
}

(:test)
function testAlertsCanBeSwitchedOff(logger as Logger) as Boolean {
    var e = testEngine([boxZone("CZIB-T", "C", 0.0, 10.0, 2.0, 12.0, 0, 0, 99999, 2)]);
    e.enabled = false;
    var log = [] as Array<String>;
    flyEast(e, 2580, 3000, 5, 37000.0, log);
    // Still tracked for the next-zone page and the FIT file.
    return log.size() == 0 && e.insideId.equals("CZIB-T");
}

(:test)
function testNextZoneSummary(logger as Logger) as Boolean {
    var e = testEngine([boxZone("Z-NEAR", "C", 0.0, 10.0, 2.0, 12.0, 0, 0, 99999, 2),
                        boxZone("Z-FAR", "D", 0.0, 13.0, 2.0, 14.0, 0, 0, 99999, 2)]);
    var log = [] as Array<String>;
    flyEast(e, 1500, 1520, 10, 37000.0, log);   // scan finishes within a couple of ticks
    logger.debug("next idx=" + e.nextIdx + " s=" + e.nextS + " ahead=" + e.aheadCount);
    // From t = 1500 s, Z-NEAR is ~1,200 s ahead; Z-FAR is also ahead (later).
    return e.nextIdx == 0 && !e.nextInside && near(e.nextS, 1185, 40) && e.aheadCount >= 1;
}
