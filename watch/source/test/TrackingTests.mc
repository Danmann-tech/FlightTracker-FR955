import Toybox.Lang;
import Toybox.Test;

// Run with: monkeyc ... --unit-test, then monkeydo <prg> fr955 -t

function near(a as Numeric, b as Numeric, tol as Numeric) as Boolean {
    var d = a - b;
    return (d < 0 ? -d : d) <= tol;
}

(:test)
function testDistanceKnownPairs(logger as Logger) as Boolean {
    // Same reference values as the Python tests.
    var lhrJfk = Geo.distanceKm(51.4775, -0.4614, 40.6413, -73.7781);
    var lhrHkg = Geo.distanceKm(51.4775, -0.4614, 22.3080, 113.9185);
    logger.debug("LHR-JFK " + lhrJfk + " LHR-HKG " + lhrHkg);
    return near(lhrJfk, 5540, 15) && near(lhrHkg, 9630, 30) && Geo.distanceKm(10, 20, 10, 20) == 0;
}

(:test)
function testDestinationRoundTrip(logger as Logger) as Boolean {
    var b = Geo.bearing(51.4775, -0.4614, 22.3080, 113.9185);
    var d = Geo.distanceKm(51.4775, -0.4614, 22.3080, 113.9185);
    var p = Geo.destination(51.4775, -0.4614, b, d);
    return Geo.distanceKm(p[0], p[1], 22.3080, 113.9185) < 0.05;
}

(:test)
function testDestinationAcrossAntimeridian(logger as Logger) as Boolean {
    var p = Geo.destination(0.0, 179.5, 90.0, 111.195);  // 1° east along the equator
    return near(p[0], 0.0, 1e-6) && near(p[1], -179.5, 1e-4);
}

(:test)
function testNearLon(logger as Logger) as Boolean {
    return near(Geo.nearLon(-178.0, 179.0), 182.0, 1e-9) && near(Geo.nearLon(10.0, 5.0), 10.0, 1e-9)
        && near(Geo.nearLon(190.0, -170.0), -170.0, 1e-9);
}

(:test)
function testPressureAltitude(logger as Logger) as Boolean {
    // ISA: 101325 Pa = 0 ft, 75262 Pa ≈ 8,000 ft, 79495 Pa ≈ 6,559 ft.
    var a0 = Geo.pressureAltFt(101325);
    var a8 = Geo.pressureAltFt(75262);
    var a66 = Geo.pressureAltFt(79495);
    logger.debug("0:" + a0 + " 8000:" + a8 + " 6559:" + a66);
    return near(a0, 0, 1) && near(a8, 7997, 5) && near(a66, 6559, 5);
}

(:test)
function testDeadReckoning(logger as Logger) as Boolean {
    // 480 kt due east for 10 min from 50N 0E ≈ 148 km along the great circle.
    var gs = 480.0 / Geo.KT_PER_MPS;
    var p = deadReckon(50.0, 0.0, 90.0, gs, 600);
    var d = Geo.distanceKm(50.0, 0.0, p[0], p[1]);
    logger.debug("DR " + p[0] + "," + p[1] + " d=" + d);
    return near(d, 148.16, 0.5) && p[1] > 2.0 && p[0] < 50.0;  // great circle bends south of the parallel
}

(:test)
function testDeadReckoningZeroSpeed(logger as Logger) as Boolean {
    var p = deadReckon(10.0, 20.0, 45.0, 0.0, 3600);
    return near(p[0], 10.0, 1e-9) && near(p[1], 20.0, 1e-9);
}

// Feed the phase detector a constant input for some seconds.
function feed(d as PhaseDetector, secs as Number, cabin as Float, rate as Float, gsKt as Float) as Phase {
    var p = d.current;
    for (var i = 0; i < secs; i++) {
        p = d.update(cabin, rate, gsKt, 1);
    }
    return p;
}

(:test)
function testPhaseNormalFlight(logger as Logger) as Boolean {
    var d = new PhaseDetector();
    var ok = feed(d, 120, 100.0, 0.0, 10.0) == PHASE_GROUND;            // taxi
    ok = ok && feed(d, 20, 300.0, 400.0, 150.0) == PHASE_GROUND;         // not yet held 30 s
    ok = ok && feed(d, 20, 1500.0, 400.0, 250.0) == PHASE_CLIMB;         // climbing
    ok = ok && feed(d, 40, 6800.0, 10.0, 480.0) == PHASE_CRUISE;         // level
    ok = ok && feed(d, 40, 5000.0, -300.0, 300.0) == PHASE_DESCENT;
    ok = ok && feed(d, 40, 150.0, 0.0, 20.0) == PHASE_GROUND;            // landed
    return ok;
}

(:test)
function testPhaseIgnoresShortBlips(logger as Logger) as Boolean {
    var d = new PhaseDetector();
    feed(d, 60, 6800.0, 0.0, 480.0);  // starts on ground reference 6800 → becomes cruise via GPS speed
    var p1 = d.current;
    feed(d, 10, 6800.0, -400.0, 480.0);  // 10 s of turbulence-like descent rate
    var p2 = feed(d, 5, 6800.0, 0.0, 480.0);
    logger.debug("p1=" + p1 + " p2=" + p2);
    return p1 == PHASE_CRUISE && p2 == PHASE_CRUISE;
}

(:test)
function testPhaseWithoutGps(logger as Logger) as Boolean {
    // No GPS speed (gsKt < 0): phase from cabin pressure alone.
    var d = new PhaseDetector();
    var ok = feed(d, 40, 200.0, 0.0, -1.0) == PHASE_GROUND;
    ok = ok && feed(d, 40, 2000.0, 450.0, -1.0) == PHASE_CLIMB;
    ok = ok && feed(d, 40, 7000.0, 20.0, -1.0) == PHASE_CRUISE;
    return ok;
}

(:test)
function testFormatting(logger as Logger) as Boolean {
    return Ui.thousands(37000).equals("37,000") && Ui.thousands(480).equals("480")
        && Ui.thousands(1234567).equals("1,234,567") && Ui.thousands(-5410).equals("-5,410")
        && Ui.hhmm(22320).equals("6:12") && Ui.hhmm(59).equals("0:00");
}
