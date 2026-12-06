import Toybox.Lang;
import Toybox.Test;
import Toybox.Time;
import Toybox.Time.Gregorian;

function epoch(y as Number, mo as Number, d as Number, h as Number, mi as Number) as Number {
    return Gregorian.moment({:year => y, :month => mo, :day => d, :hour => h, :minute => mi, :second => 0}).value();
}

(:test)
function testSunElevationNoonEquinox(logger as Logger) as Boolean {
    // Equator, Greenwich, March equinox noon: sun nearly overhead.
    var e = sunElevation(0.0, 0.0, epoch(2026, 3, 20, 12, 7));
    // London, midsummer midnight: well below the horizon.
    var n = sunElevation(51.5, -0.1, epoch(2026, 6, 21, 0, 0));
    logger.debug("noon " + e + " midnight " + n);
    return e > 88.0 && n < -10.0;
}

(:test)
function testSunriseLondonMidsummer(logger as Logger) as Boolean {
    // Sunrise in London on 2026-06-21 is about 03:43 UTC (sea level, standing still).
    var from = epoch(2026, 6, 21, 2, 0);
    var ev = nextSunEvent(51.5, -0.1, 0.0, 0.0, 0.0, from, 6 * 3600);
    if (ev == null) { return false; }
    var t = from + (ev[1] as Number);
    var i = Gregorian.utcInfo(new Time.Moment(t), Time.FORMAT_SHORT);
    logger.debug("sunrise " + i.hour + ":" + i.min);
    return (ev[0] as Boolean) && i.hour == 3 && (i.min as Number) >= 38 && (i.min as Number) <= 48;
}

(:test)
function testHorizonDipAtAltitude(logger as Logger) as Boolean {
    // At 11 km the horizon is about 3° lower: sunrise comes earlier.
    var from = epoch(2026, 6, 21, 2, 0);
    var ground = nextSunEvent(51.5, -0.1, 0.0, 0.0, 0.0, from, 6 * 3600);
    var high = nextSunEvent(51.5, -0.1, 0.0, 0.0, 11000.0, from, 6 * 3600);
    if (ground == null || high == null) { return false; }
    var diff = (ground[1] as Number) - (high[1] as Number);
    logger.debug("earlier by " + diff + " s; horizon " + sunHorizon(11000.0));
    return near(sunHorizon(11000.0), -3.91, 0.05) && diff > 15 * 60 && diff < 40 * 60;
}

(:test)
function testCoordinateFormats(logger as Logger) as Boolean {
    return formatCoord(57.403, true, 0).equals("N 57°24.18'")
        && formatCoord(51.007, false, 0).equals("E 051°00.42'")
        && formatCoord(-33.8688, true, 1).equals("S 33°52'08\"")
        && formatCoord(-0.4614, false, 2).equals("W 000.46140°")
        && formatCoord(10.99999, true, 0).equals("N 11°00.00'");
}

(:test)
function testUtcLabel(logger as Logger) as Boolean {
    return utcLabel(480).equals("UTC+8") && utcLabel(330).equals("UTC+5:30") && utcLabel(-180).equals("UTC-3")
        && utcLabel(0).equals("UTC+0");
}

(:test)
function testAlongRouteAndSegments(logger as Logger) as Boolean {
    var r = new RouteAlong();
    r.setRoute([0.0, 0.0, 0.0, 10.0, 0.0, 20.0] as Array<Float>);   // along the equator
    var km = r.alongKm(0.5, 5.0);                                      // 5°E, a bit north
    var segs = [[0, "West"], [700, ""], [800, "East"]];
    logger.debug("total " + r.totalKm + " along " + km);
    var ok = near(r.totalKm, 2224, 3) && near(km, 556, 3);
    ok = ok && segmentAt(segs, 300.0).equals("West") && segmentAt(segs, 750.0).equals("")
        && segmentAt(segs, 2000.0).equals("East");
    var nx = nextChange(segs, 300.0) as Array;
    ok = ok && (nx[0] as Number) == 700 && (nx[1] as String).equals("") && nextChange(segs, 900.0) == null;
    return ok;
}

(:test)
function testBatteryForecast(logger as Logger) as Boolean {
    // 6 % used in 30 min → 12 %/h; 60 % left → 5 h.
    var h = forecast([0, 1800] as Array<Number>, [66.0, 60.0] as Array<Float>, 60.0);
    var early = forecast([0, 300] as Array<Number>, [66.0, 65.0] as Array<Float>, 65.0);   // only 5 min
    var flat = forecast([0, 3600] as Array<Number>, [60.0, 60.0] as Array<Float>, 60.0);  // charging/idle
    return near(h, 5.0, 0.01) && early < 0 && flat < 0;
}

(:test)
function testNearestPlacesSideAndDedup(logger as Logger) as Boolean {
    var p = new Places();
    p.addRows([["North", "c", 1000, 0, 0], ["South", "c", -2000, 0, 0], ["Ahead", "c", 0, 3000, 0],
               ["River X", "r", 500, 500, 0], ["River X", "r", 300, 200, 0], ["Hill", "m", -800, 100, 0]]);
    // At 0,0 flying east (090): North is left, South right, Ahead ahead.
    var r = nearestPlaces(p, true, 0.0, 0.0, 90.0, 3);
    var list = r[0] as Array<NearItem>;
    var ahead = r[1] as NearItem;
    var ok = list.size() == 3 && list[0].name.equals("North") && list[0].rel < 0
        && list[1].name.equals("South") && list[1].rel > 0 && ahead.name.equals("Ahead");
    ok = ok && compass16(list[0].bearing).equals("N") && compass16(list[1].bearing).equals("S");
    // Landmarks: the two river points count once (the nearer one).
    var m = nearestPlaces(p, false, 0.0, 0.0, 90.0, 3)[0] as Array<NearItem>;
    logger.debug("marks " + m.size() + " first " + m[0].name + " " + m[0].km);
    ok = ok && m.size() == 2 && m[0].name.equals("River X") && near(m[0].km, 40, 3);
    return ok;
}
