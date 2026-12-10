import Toybox.Lang;
import Toybox.Test;

function estRun(e as RouteEstimator, from as Number, to as Number, phase as Phase, total as Float) as Void {
    for (var t = from; t < to; t++) { e.update(t, phase, total); }
}

(:test)
function testRouteEstimateWaitsForTakeoff(logger as Logger) as Boolean {
    var e = new RouteEstimator();
    estRun(e, 0, 1200, PHASE_GROUND, 2000.0);      // 20 min of taxi and waiting
    return !e.active() && e.alongKm == 0.0;
}

(:test)
function testRouteEstimateClimbAndCruise(logger as Logger) as Boolean {
    var e = new RouteEstimator();
    estRun(e, 0, 100, PHASE_GROUND, 5000.0);
    estRun(e, 100, 100 + 1170, PHASE_CLIMB, 5000.0);   // phase seen 30 s after takeoff
    // 20 min after takeoff: average (160+450)/2 kt for 20 min ≈ 188 km
    var at20 = e.alongKm;
    estRun(e, 1270, 1270 + 3600, PHASE_CRUISE, 5000.0);
    // plus 1 h at 450 kt ≈ 833 km
    logger.debug("20 min " + at20 + " km, +1 h " + e.alongKm + " km");
    return near(at20, 188, 6) && near(e.alongKm - at20, 833, 3) && e.active();
}

(:test)
function testRouteEstimateDescentAndLanding(logger as Logger) as Boolean {
    var e = new RouteEstimator();
    estRun(e, 0, 10, PHASE_GROUND, 900.0);
    estRun(e, 10, 1210, PHASE_CLIMB, 900.0);          // 20 min climb: ~188 km
    estRun(e, 1210, 1810, PHASE_CRUISE, 900.0);       // +10 min: ~+139 km
    var before = e.alongKm;
    e.update(1810, PHASE_DESCENT, 900.0);              // cabin descent: jump to 900 - 230
    var jumped = e.alongKm;
    estRun(e, 1811, 2400, PHASE_DESCENT, 900.0);
    estRun(e, 2400, 2500, PHASE_GROUND, 900.0);       // landed
    logger.debug("before " + before + " jumped " + jumped + " end " + e.alongKm);
    return before < 670 && near(jumped, 670, 1) && e.alongKm == 900.0 && e.gsKt == 0.0;
}

(:test)
function testRouteEstimateNeverPassesDestination(logger as Logger) as Boolean {
    var e = new RouteEstimator();
    estRun(e, 0, 5, PHASE_GROUND, 300.0);
    estRun(e, 5, 3 * 3600, PHASE_CRUISE, 300.0);      // short route, long "cruise"
    return e.alongKm == 300.0;
}

(:test)
function testRoutePointAt(logger as Logger) as Boolean {
    var r = new RouteAlong();
    r.setRoute([0.0, 0.0, 0.0, 10.0, 10.0, 10.0] as Array<Float>);   // east along the equator, then north
    var p0 = routePointAt(r, 0.0);
    var mid = routePointAt(r, 556.0);                 // half of the first leg
    var leg2 = routePointAt(r, 1112.0 + 556.0);       // half of the second leg
    var end = routePointAt(r, 99999.0);               // clamped to the destination
    logger.debug("mid " + mid + " leg2 " + leg2 + " end " + end);
    return near(p0[0], 0, 1e-3) && near(mid[1], 5.0, 0.02) && near(mid[2], 90, 0.5)
        && near(leg2[0], 5.0, 0.05) && near(leg2[1], 10.0, 1e-3) && near(leg2[2], 0, 0.5)
        && near(end[0], 10.0, 1e-3) && near(end[1], 10.0, 1e-3);
}
