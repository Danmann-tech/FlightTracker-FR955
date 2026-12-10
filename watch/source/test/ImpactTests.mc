import Toybox.Lang;
import Toybox.Test;

// Feed ImpactLogic one sample per second; returns the events as "kind@t".
function impactRun(l as ImpactLogic, from as Number, to as Number, mean as Float, peak as Float,
                   phase as Phase, gsKt as Float, log as Array<String>) as Void {
    for (var t = from; t < to; t++) {
        var ev = l.update(mean, peak, phase, gsKt, t);
        if (ev == IMPACT_TOUCHDOWN) { log.add("touchdown@" + t); }
        if (ev == IMPACT_TAKEOFF) { log.add("takeoff@" + t); }
    }
}

(:test)
function testJoltInDescentAtSpeedIsNotTouchdown(logger as Logger) as Boolean {
    // Turbulence or an arm movement at 300 kt while descending: no touchdown.
    var l = new ImpactLogic();
    var log = [] as Array<String>;
    impactRun(l, 0, 5, 0.0, 600.0, PHASE_DESCENT, 300.0, log);
    impactRun(l, 5, 300, 0.0, 50.0, PHASE_DESCENT, 280.0, log);
    return log.size() == 0;
}

(:test)
function testJoltOnFinalWithoutStopIsNotTouchdown(logger as Logger) as Boolean {
    // A jolt at 150 kt on final, still flying 2 min later: candidate dropped.
    var l = new ImpactLogic();
    var log = [] as Array<String>;
    impactRun(l, 0, 1, 0.0, 700.0, PHASE_DESCENT, 150.0, log);
    impactRun(l, 1, 200, 0.0, 50.0, PHASE_DESCENT, 145.0, log);
    return log.size() == 0;
}

(:test)
function testRealLandingIsConfirmedOnce(logger as Logger) as Boolean {
    var l = new ImpactLogic();
    var log = [] as Array<String>;
    impactRun(l, 0, 1, 0.0, 800.0, PHASE_DESCENT, 135.0, log);    // wheels on
    impactRun(l, 1, 30, 0.0, 300.0, PHASE_DESCENT, 110.0, log);   // braking
    impactRun(l, 30, 40, 0.0, 450.0, PHASE_DESCENT, 60.0, log);   // below 80 kt: confirmed
    impactRun(l, 40, 400, 0.0, 500.0, PHASE_GROUND, 15.0, log);   // taxi bumps: no repeat
    logger.debug("landing " + log.toString());
    return log.size() == 1 && log[0].equals("touchdown@30");
}

(:test)
function testLandingWithoutGps(logger as Logger) as Boolean {
    // No GPS: confirmed when the cabin-pressure phase says ground.
    var l = new ImpactLogic();
    var log = [] as Array<String>;
    impactRun(l, 0, 1, 0.0, 800.0, PHASE_DESCENT, -1.0, log);
    impactRun(l, 1, 50, 0.0, 100.0, PHASE_DESCENT, -1.0, log);
    impactRun(l, 50, 60, 0.0, 100.0, PHASE_GROUND, -1.0, log);
    var noGround = new ImpactLogic();
    var log2 = [] as Array<String>;
    impactRun(noGround, 0, 1, 0.0, 800.0, PHASE_DESCENT, -1.0, log2);   // jolt, phase never ground
    impactRun(noGround, 1, 200, 0.0, 100.0, PHASE_DESCENT, -1.0, log2);
    return log.size() == 1 && log[0].equals("touchdown@50") && log2.size() == 0;
}

(:test)
function testTakeoffRollConfirmedBySpeed(logger as Logger) as Boolean {
    var l = new ImpactLogic();
    var log = [] as Array<String>;
    impactRun(l, 0, 20, 40.0, 100.0, PHASE_GROUND, 60.0, log);    // accelerating roll
    impactRun(l, 20, 25, 40.0, 100.0, PHASE_GROUND, 150.0, log);  // rotation speed
    // Bumpy taxi that never speeds up: no takeoff.
    var taxi = new ImpactLogic();
    var log2 = [] as Array<String>;
    impactRun(taxi, 0, 300, 40.0, 100.0, PHASE_GROUND, 15.0, log2);
    logger.debug("takeoff " + log.toString());
    return log.size() == 1 && log[0].equals("takeoff@20") && log2.size() == 0;
}
