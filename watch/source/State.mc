import Toybox.Lang;

// Everything the screens show. Stage 3 fills it with demo values; later
// stages replace fillDemo() with GPS, barometer and zone-pack data.
enum Phase {
    PHASE_GROUND,
    PHASE_CLIMB,
    PHASE_CRUISE,
    PHASE_DESCENT
}

// Where the position came from (FIT field position_source, trip record).
enum PosSource {
    SRC_WATCH,     // the watch's own GPS
    SRC_PHONE,     // iPhone GPS relayed by the companion app
    SRC_DR,        // dead reckoning from the last fix
    SRC_ROUTE      // route estimate (no fix yet)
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
    var routeEstimate as Boolean = false;   // no GPS fix ever: position from the planned route
    var secsSinceFix as Number = 0;
    var source as PosSource = SRC_WATCH;   // of the last real fix
    var phoneAccM as Number = 0;           // accuracy of the last phone fix
    var phoneLink as Boolean = false;      // companion app heard from recently
    var relayOn as Boolean = false;        // the phone says its relay is on
    var packFromPhone as Boolean = false;
    var rxPart as Number = 0;              // pack from phone: parts received
    var rxParts as Number = 0;
    var rxKb as String = "";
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

    // Places, route position, time, body (stage 7)
    var cities as Array<NearItem> = [] as Array<NearItem>;
    var cityAhead as NearItem? = null;
    var marks as Array<NearItem> = [] as Array<NearItem>;
    var markAhead as NearItem? = null;
    var country as String? = null;        // null = unknown, "" = over water
    var nextCountry as String? = null;
    var nextBorderS as Number = -1;
    var tzOffset as Number = 0;            // minutes
    var hasTz as Boolean = false;
    var destOffset as Number = 0;
    var sunEvent as Number = 0;            // 0 none in the next 16 h, 1 sunrise, 2 sunset
    var sunInS as Number = 0;
    var alongKm as Float = 0.0;
    var routeTotalKm as Float = 0.0;
    var flownKm as Float = 0.0;
    var elapsedS as Number = 0;
    var batteryPct as Float = 0.0;
    var batteryHours as Float = -1.0;
    var heartRate as Number = 0;           // 0 = none
    var spo2 as Number = 0;                // 0 = none
    var spo2AgeS as Number = -1;
    var maxAltM as Float = 0.0;
    var maxGsMps as Float = 0.0;
    var zonesEntered as Number = 0;
    var citiesPassed as Number = 0;
    var countriesSeen as Number = 0;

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

    // Values for the stage 7 pages (mock-up v5), debug screens only.
    function fillDemoExtras() as Void {
        cities = [new NearItem("Izhevsk", 147, 114, 27), new NearItem("Kirov", 155, 330, -117),
                  new NearItem("Nab. Chelny", 203, 155, 68)] as Array<NearItem>;
        cityAhead = new NearItem("Perm", 319, 76, -12);
        marks = [new NearItem("Vyatka R.", 114, 312, -125), new NearItem("Volga R.", 213, 214, 127),
                 new NearItem("Kama Reservoir", 339, 65, -22)] as Array<NearItem>;
        markAhead = new NearItem("Ural Mtns", 569, 56, -31);
        country = "Russia"; nextCountry = "Kazakhstan"; nextBorderS = 7800;
        tzOffset = 240; hasTz = true; destOffset = 480;
        sunEvent = 2; sunInS = 4500;
        alongKm = 3308.0; routeTotalKm = 9630.0; flownKm = 3308.0; elapsedS = 4 * 3600 + 21 * 60;
        batteryPct = 64.0; batteryHours = 16.0;
        heartRate = 72; spo2 = 93; spo2AgeS = 120;
        timeLeftS = 7 * 3600 + 7 * 60; distLeftKm = 6322.0;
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
