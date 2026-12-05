import Toybox.Lang;

// Everything the screens show. Stage 3 fills it with demo values; later
// stages replace fillDemo() with GPS, barometer and zone-pack data.
enum Phase {
    PHASE_GROUND,
    PHASE_CLIMB,
    PHASE_CRUISE,
    PHASE_DESCENT
}

enum ZoneType {
    ZONE_ADVISORY,   // "C" in the pack
    ZONE_RESTRICTED, // "R"
    ZONE_PROHIBITED, // "P"
    ZONE_DANGER      // "D"
}

class FlightState {
    // Tracking
    var gpsAltM as Float = 0.0;
    var hasAlt as Boolean = false;
    var gsMps as Float = 0.0;
    var trackDeg as Float = 0.0;
    var fixQuality as Number = 0;   // Position.QUALITY_* (0..4)
    var estimated as Boolean = false;
    var secsSinceFix as Number = 0;
    var cabinFt as Float = 0.0;
    var hasCabin as Boolean = false;
    var phase as Phase = PHASE_GROUND;
    var recording as Boolean = false;
    var paused as Boolean = false;
    var lapCount as Number = 1;

    // Route
    var origin as String = "----";
    var dest as String = "----";
    var routeKm as Float = 0.0;
    var hasDest as Boolean = false;
    var destLat as Float = 0.0;
    var destLon as Float = 0.0;
    var distLeftKm as Float = 0.0;
    var timeLeftS as Number = 0;
    // Flat [lat, lon, lat, lon, ...] in degrees. Longitudes are unwrapped (see pack format).
    var routePts as Array<Float> = [] as Array<Float>;
    var flownPts as Array<Float> = [] as Array<Float>;
    var posLat as Float = 0.0;
    var posLon as Float = 0.0;

    // Zone pack
    var hasPack as Boolean = false;
    var packDate as String = "";
    var zoneCount as Number = 0;
    var packBytes as Number = 0;
    // Zone outlines in 1/1000 degree (integers, as in the pack), flat [lat, lon, ...].
    var zonePolys as Array<Array<Number> > = [] as Array<Array<Number> >;
    var lastError as String = "";
    var downloading as Boolean = false;

    // Next / current zone
    var nzValid as Boolean = false;
    var nzInside as Boolean = false;
    var nzId as String = "";
    var nzSource as String = "";
    var nzName as String = "";
    var nzBand as String = "";
    var nzType as ZoneType = ZONE_ADVISORY;
    var nzMinutes as Number = 0;
    var nzKm as Number = 0;
    var nzIndex as Number = 0;
    var nzOnRoute as Number = 0;
    var nzInBand as Boolean = true;

    function initialize() {
    }

    // Tracking values from the approved mock-up (debug screens only).
    function fillDemoTracking() as Void {
        gpsAltM = 11278.0; hasAlt = true;
        gsMps = 480.0 * 0.514444;
        trackDeg = 87.0;
        fixQuality = 3;
        cabinFt = 6800.0; hasCabin = true;
        phase = PHASE_CRUISE;
        distLeftKm = 5410.0;
        timeLeftS = 6 * 3600 + 12 * 60;
        flownPts = [51.48, -0.46, 55.46, 12.49, 57.81, 27.69, 58.17, 44.06, 57.4, 51.0] as Array<Float>;
        posLat = 57.4; posLon = 51.0;
    }

    // Route and zones from the mock-up, for debug screens when no pack is stored.
    function fillDemoPack() as Void {
        origin = "EGLL"; dest = "VHHH";
        routeKm = 9640.0;
        hasDest = true; destLat = 22.31; destLon = 113.92;
        routePts = [51.48, -0.46, 55.46, 12.49, 57.81, 27.69, 58.17, 44.06, 56.46, 59.82,
                    52.97, 73.58, 48.16, 84.95, 42.43, 94.2, 36.09, 101.83, 29.33, 108.29,
                    22.31, 113.92] as Array<Float>;

        hasPack = true;
        packDate = "2026-12-04";
        zoneCount = 14;
        packBytes = 28 * 1024;
        zonePolys = [
            [59500, 54000, 59000, 61000, 55000, 62000, 54000, 57000, 55500, 53500] as Array<Number>,
            [46000, 30000, 45500, 36000, 42500, 36500, 43000, 30500] as Array<Number>
        ] as Array<Array<Number> >;

        nzValid = true;
        nzInside = false;
        nzId = "CZIB-XXXX";
        nzSource = "EASA";
        nzName = "FIR XXXX";
        nzBand = "all levels";
        nzType = ZONE_ADVISORY;
        nzMinutes = 22;
        nzKm = 176;
        nzIndex = 1;
        nzOnRoute = 3;
        nzInBand = true;
    }
}
