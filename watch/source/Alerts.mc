import Toybox.Lang;
import Toybox.Math;

// ---------------------------------------------------------------- geometry
// Zone outlines are integers in 1/1000 degree with longitudes unwrapped along
// the route; the aircraft's longitude is shifted next to each zone first.

// Ray casting on Float 1/1000-degree coordinates (integer products would
// overflow 32 bits). Hot loop: keep it minimal.
function pointInRing(pts as Array<Float>, latM as Float, lonM as Float) as Boolean {
    var inside = false;
    var n = pts.size();
    var yj = pts[n - 2];
    var xj = pts[n - 1];
    for (var i = 0; i < n; i += 2) {
        var yi = pts[i];
        var xi = pts[i + 1];
        if ((yi > latM) != (yj > latM)) {
            if (lonM < xi + (latM - yi) * (xj - xi) / (yj - yi)) { inside = !inside; }
        }
        yj = yi;
        xj = xi;
    }
    return inside;
}

function insideZone(z as Zone, lat as Float, lon as Float) as Boolean {
    var latM = lat * 1000.0;
    var lonM = Geo.nearLon(lon, z.cLon).toFloat() * 1000.0;
    if (latM < z.minLat || latM > z.maxLat || lonM < z.minLon || lonM > z.maxLon) { return false; }
    return pointInRing(z.ptsF, latM, lonM);
}

// Distance from a point to the zone's outline in km (flat-earth around the point).
function edgeDistanceKm(z as Zone, lat as Float, lon as Float) as Float {
    var ky = 0.111195;                                   // km per 1/1000 degree of latitude
    var kx = ky * Math.cos(Math.toRadians(lat)).toFloat();
    var py = lat * 1000.0;
    var px = Geo.nearLon(lon, z.cLon).toFloat() * 1000.0;
    var pts = z.pts;
    var n = pts.size();
    var best = 1.0e9;
    var j = n - 2;
    for (var i = 0; i < n; i += 2) {
        var ax = (pts[j + 1] - px) * kx;
        var ay = (pts[j] - py) * ky;
        var bx = (pts[i + 1] - px) * kx;
        var by = (pts[i] - py) * ky;
        var dx = bx - ax;
        var dy = by - ay;
        var l2 = dx * dx + dy * dy;
        var t = l2 > 0 ? -(ax * dx + ay * dy) / l2 : 0.0;
        if (t < 0) { t = 0.0; } else if (t > 1) { t = 1.0; }
        var cx = ax + t * dx;
        var cy = ay + t * dy;
        var d2 = cx * cx + cy * cy;
        if (d2 < best) { best = d2; }
        j = i;
    }
    return Math.sqrt(best).toFloat();
}

// Altitude band check. Flight levels are pressure altitudes and GPS gives
// geometric altitude, so they can differ by several hundred feet: marginFt
// widens the band both ways. AGL ceilings get 5,000 ft extra because the
// terrain height is unknown (AGL floors are used as if MSL, which is lower).
function inBand(z as Zone, altFt as Float, hasAlt as Boolean, marginFt as Number) as Boolean {
    if (!hasAlt) { return true; }   // unknown altitude: assume in band
    var ceil = z.ceilFt >= 99999 ? 1.0e9 : z.ceilFt.toFloat();
    if (z.ceilRef == 0 && z.ceilFt < 99999) { ceil += 5000.0; }
    return altFt >= z.floorFt - marginFt && altFt <= ceil + marginFt;
}

// ---------------------------------------------------------------- engine
class ZoneStatus {
    var inside as Boolean = false;     // committed (after hysteresis)
    var enteredS as Number = 0;
    var w1Done as Boolean = false;
    var w2Done as Boolean = false;
    var lastAheadS as Number = -100000;
    var entryS as Number = -1;         // look-ahead result: seconds to entry, -1 = not ahead
    var entryInBand as Boolean = true;
    var exitS as Number = -1;          // while inside: seconds to exit, -1 = beyond horizon
    var scanS as Number = -1;          // results of the scan in progress
    var scanInBand as Boolean = true;
    var scanExit as Number = -1;

    function initialize() {
    }
}

// Pure logic: no screen, vibration or clock. The app calls update() once a
// second and shows the returned alerts; the unit tests drive it with
// synthetic tracks.
//
// The look-ahead is spread over several ticks (a budget of vertex checks each) so
// no single call comes near the watchdog limit (240,000 instructions on fr955).
class AlertEngine {
    const ENTER_KM = 0.5;         // must be this far inside before "entering"
    const EXIT_KM = 2.0;          // and this far outside before "left"
    const MAX_SAMPLES = 400;
    const REARM_S = 600;          // a zone gone from the warning window this long can warn again
    const LOOKAHEAD_EVERY_S = 10;
    const BUDGET = 2000;          // vertex checks per tick (measured: stays far below the watchdog)

    // Look-ahead tuning (tests use smaller values)
    var horizonS as Number = 7200;     // 2 h
    var fineUntilS as Number = 2100;   // fine steps for the first 35 min, then 4x coarser
    var stepKm as Float = 5.0;         // fine step length (smaller zones may be missed)

    // Settings
    var warn1Min as Number = 30;
    var warn2Min as Number = 10;
    var entryOn as Boolean = true;
    var exitOn as Boolean = true;
    var marginFt as Number = 500;
    var enabled as Boolean = true;
    var dataDate as String = "";

    // Results for the next-zone page and the FIT file
    var nextIdx as Number = -1;       // index into zones of the piece shown, -1 = none
    var nextInside as Boolean = false;
    var nextS as Number = -1;         // entry (outside) or exit (inside) time
    var nextKm as Number = 0;
    var nextInBand as Boolean = true;
    var aheadCount as Number = 0;     // distinct zones ahead within the horizon
    var aheadRank as Number = 0;      // 1-based rank of the one shown
    var insideId as String = "";      // committed inside zone (for FIT), "" = none

    hidden var _zones as Array<Zone> = [] as Array<Zone>;
    hidden var _ids as Array<String> = [] as Array<String>;
    hidden var _pieces as Dictionary<String, Array<Number> > = {} as Dictionary<String, Array<Number> >;  // id -> zone indices
    hidden var _status as Dictionary<String, ZoneStatus> = {} as Dictionary<String, ZoneStatus>;
    hidden var _sLat as Array<Float>;
    hidden var _sLon as Array<Float>;
    hidden var _sT as Array<Number>;
    hidden var _n as Number = 0;
    hidden var _lastLookS as Number = -100000;
    hidden var _scanPos as Number = -1;     // next piece to scan, -1 = no scan running
    hidden var _lat0 as Float = 0.0;        // where the samples start
    hidden var _lon0 as Float = 0.0;
    hidden var _trk0 as Float = 0.0;
    hidden var _gs0 as Float = 0.0;
    hidden var _alt0 as Float = 0.0;
    hidden var _hasAlt0 as Boolean = false;
    hidden var _startIn as Array<Boolean> = [] as Array<Boolean>;
    hidden var _insNow as Array<Boolean> = [] as Array<Boolean>;   // per piece, this tick
    hidden var _exitPos as Number = 0;
    hidden var _si as Number = 0;
    hidden var _budget as Number = 0;

    function initialize() {
        _sLat = new [MAX_SAMPLES] as Array<Float>;
        _sLon = new [MAX_SAMPLES] as Array<Float>;
        _sT = new [MAX_SAMPLES] as Array<Number>;
    }

    function setZones(zones as Array<Zone>, date as String) as Void {
        _zones = zones;
        dataDate = date;
        _status = {} as Dictionary<String, ZoneStatus>;
        _ids = [] as Array<String>;
        _pieces = {} as Dictionary<String, Array<Number> >;
        for (var i = 0; i < zones.size(); i++) {
            var id = zones[i].id;
            if (!_status.hasKey(id)) {
                _status[id] = new ZoneStatus();
                _ids.add(id);
                _pieces[id] = [] as Array<Number>;
            }
            (_pieces[id] as Array<Number>).add(i);
        }
        _lastLookS = -100000;
        _scanPos = -1;
        _startIn = new [zones.size()] as Array<Boolean>;
        _insNow = new [zones.size()] as Array<Boolean>;
        nextIdx = -1;
        insideId = "";
    }

    // Samples along the current track (great circle from the current position).
    hidden function buildSamples(lat as Float, lon as Float, trackDeg as Float, gsMps as Float) as Void {
        var fine = (stepKm * 1000.0 / gsMps).toNumber();
        if (fine < 5) { fine = 5; }
        var t = 0;
        _n = 0;
        while (_n < MAX_SAMPLES) {
            t += t < fineUntilS ? fine : fine * 4;
            if (t > horizonS) { break; }
            var p = Geo.destination(lat, lon, trackDeg, gsMps * t / 1000.0);
            _sLat[_n] = p[0].toFloat();
            _sLon[_n] = p[1].toFloat();
            _sT[_n] = t;
            _n++;
        }
        _lat0 = lat;
        _lon0 = lon;
        _trk0 = trackDeg;
        _gs0 = gsMps;
    }

    hidden function alertFor(kind as AlertKind, z as Zone) as AlertInfo {
        var a = new AlertInfo(kind);
        a.zoneType = z.type;
        a.source = z.source;
        a.id = z.type == ZONE_ADVISORY ? z.id : z.name;
        a.name = z.name;
        a.band = z.band();
        a.dataDate = dataDate;
        return a;
    }

    // ------------------------------------------------ look-ahead scanner
    // Resumable: each call does at most BUDGET vertex checks (one point-in-
    // polygon test costs one check per vertex), then continues on the next
    // tick. A scan: build samples, find entry times for pieces we are not
    // in (prefiltered by distance and bounding box), find exit times for
    // pieces we are in, then publish everything at once.

    hidden function pipCost(z as Zone) as Number {
        return z.pts.size() / 2;
    }

    // Returns false when the budget ran out (state saved in _scanPos/_si).
    hidden function scanEntries() as Boolean {
        var nz = _zones.size();
        var reach = _gs0 * horizonS / 1000.0;
        while (_scanPos < nz) {
            var z = _zones[_scanPos];
            var st = _status[z.id] as ZoneStatus;
            if (_si == 0) {
                if (_startIn[_scanPos] || Geo.distanceKm(_lat0, _lon0, z.cLat, z.cLon) - z.radKm > reach) {
                    _scanPos++;
                    continue;
                }
            }
            var c = pipCost(z);
            var found = -1;
            while (_si < _n) {
                if (_budget <= 0) { return false; }
                _budget -= 1;   // the bounding-box test itself
                var latM = _sLat[_si] * 1000.0;
                var lonM = Geo.nearLon(_sLon[_si], z.cLon).toFloat() * 1000.0;
                if (latM >= z.minLat && latM <= z.maxLat && lonM >= z.minLon && lonM <= z.maxLon) {
                    _budget -= c;
                    if (pointInRing(z.ptsF, latM, lonM)) { found = _si; break; }
                }
                _si++;
            }
            if (found >= 0) {
                // Bisection between the previous sample (outside) and this one.
                var lo = found == 0 ? 0 : _sT[found - 1];
                var hi = _sT[found];
                while (hi - lo > 5) {
                    var m = (lo + hi) / 2;
                    var p = Geo.destination(_lat0, _lon0, _trk0, _gs0 * m / 1000.0);
                    _budget -= c;
                    if (insideZone(z, p[0].toFloat(), p[1].toFloat())) { hi = m; } else { lo = m; }
                }
                var band = inBand(z, _alt0, _hasAlt0, marginFt);
                if (st.scanS < 0 || (band && !st.scanInBand) || (band == st.scanInBand && hi < st.scanS)) {
                    st.scanS = hi;
                    st.scanInBand = band;
                }
            }
            _scanPos++;
            _si = 0;
        }
        return true;
    }

    // Exit times for the pieces that contain the start point.
    hidden function scanExits() as Boolean {
        var nz = _zones.size();
        while (_exitPos < nz) {
            if (!_startIn[_exitPos]) { _exitPos++; continue; }
            var z = _zones[_exitPos];
            var st = _status[z.id] as ZoneStatus;
            var c = pipCost(z);
            var out = -1;
            while (_si < _n) {
                if (_budget <= 0) { return false; }
                _budget -= c;
                if (!insideZone(z, _sLat[_si], _sLon[_si])) { out = _sT[_si]; break; }
                _si++;
            }
            // An id with several pieces: the furthest-reaching piece wins;
            // -2 marks "stays inside beyond the horizon".
            if (out < 0) { st.scanExit = -2; }
            else if (st.scanExit != -2 && out > st.scanExit) { st.scanExit = out; }
            _exitPos++;
            _si = 0;
        }
        return true;
    }

    hidden function lookAhead(lat as Float, lon as Float, trackDeg as Float, gsMps as Float,
                              altFt as Float, hasAlt as Boolean, nowS as Number) as Void {
        var nz = _zones.size();
        _budget = BUDGET;
        if (_scanPos < 0) {
            if (nowS - _lastLookS < LOOKAHEAD_EVERY_S) { return; }
            _lastLookS = nowS;
            buildSamples(lat, lon, trackDeg, gsMps);
            _alt0 = altFt;
            _hasAlt0 = hasAlt;
            // Which pieces contain the start point: from this tick's inside check.
            for (var i = 0; i < nz; i++) { _startIn[i] = _insNow[i]; }
            for (var k = 0; k < _ids.size(); k++) {
                var st = _status[_ids[k]] as ZoneStatus;
                st.scanS = -1;
                st.scanExit = -1;
            }
            _scanPos = 0;
            _exitPos = 0;
            _si = 0;
            return;   // building samples is this tick's work
        }
        if (_scanPos < nz) {
            if (!scanEntries()) { return; }
            _si = 0;
        }
        if (!scanExits()) { return; }
        // Publish, corrected for the time the scan took.
        var age = nowS - _lastLookS;
        for (var k = 0; k < _ids.size(); k++) {
            var st = _status[_ids[k]] as ZoneStatus;
            st.entryS = st.scanS >= 0 ? (st.scanS - age > 0 ? st.scanS - age : 0) : -1;
            st.entryInBand = st.scanInBand;
            if (st.inside) {
                st.exitS = st.scanExit >= 0 ? (st.scanExit - age > 0 ? st.scanExit - age : 0) : -1;
            }
        }
        _scanPos = -1;
    }

    // Call about once a second. Returns the alerts to show now (usually none).
    function update(lat as Float, lon as Float, trackDeg as Float, gsMps as Float,
                    altFt as Float, hasAlt as Boolean, nowS as Number) as Array<AlertInfo> {
        var out = [] as Array<AlertInfo>;
        var nz = _zones.size();
        if (nz == 0) { nextIdx = -1; insideId = ""; return out; }
        var moving = gsMps > 30.0;   // ~60 kt: no look-ahead while taxiing

        // Inside now? Edge distances only for pieces near the aircraft.
        var geoInside = {} as Dictionary<String, Boolean>;   // any piece, ignoring band
        var depth = {} as Dictionary<String, Float>;          // deepest in-band inside piece
        var outDist = {} as Dictionary<String, Float>;        // nearest edge when outside
        for (var i = 0; i < nz; i++) {
            var z = _zones[i];
            var st = _status[z.id] as ZoneStatus;
            _insNow[i] = false;
            var near = Geo.distanceKm(lat, lon, z.cLat, z.cLon) <= z.radKm + EXIT_KM + 1.0;
            if (!near) {
                if (!outDist.hasKey(z.id)) { outDist[z.id] = 1.0e6; }
                continue;
            }
            var ins = insideZone(z, lat, lon);
            _insNow[i] = ins;
            if (ins) {
                geoInside[z.id] = true;
                // Depth only matters before entry is confirmed.
                if (!st.inside && inBand(z, altFt, hasAlt, marginFt)) {
                    var ed = edgeDistanceKm(z, lat, lon);
                    if (!depth.hasKey(z.id) || ed > (depth[z.id] as Float)) { depth[z.id] = ed; }
                }
            } else if (st.inside) {
                // Distance outside only matters when leaving.
                var ed = edgeDistanceKm(z, lat, lon);
                if (!outDist.hasKey(z.id) || ed < (outDist[z.id] as Float)) { outDist[z.id] = ed; }
            }
        }

        if (moving) {
            lookAhead(lat, lon, trackDeg, gsMps, altFt, hasAlt, nowS);
        } else {
            _scanPos = -1;
            for (var k = 0; k < _ids.size(); k++) {
                var st0 = _status[_ids[k]] as ZoneStatus;
                st0.entryS = -1;
            }
        }

        // State machine per id.
        insideId = "";
        var maxWarn = warn1Min > warn2Min ? warn1Min : warn2Min;
        for (var k = 0; k < _ids.size(); k++) {
            var id = _ids[k];
            var st = _status[id] as ZoneStatus;
            var z = firstPiece(id);
            if (!st.inside && depth.hasKey(id) && (depth[id] as Float) >= ENTER_KM) {
                st.inside = true;
                st.enteredS = nowS;
                st.w1Done = true;
                st.w2Done = true;
                st.exitS = -1;
                // Start a fresh scan so the exit time follows within a few ticks.
                _scanPos = -1;
                _lastLookS = -100000;
                if (enabled && entryOn) {
                    var a = alertFor(ALERT_ENTRY, z);
                    a.minutes = -1;   // exit time not known yet
                    out.add(a);
                }
            } else if (st.inside && !geoInside.hasKey(id) && outDist.hasKey(id) && (outDist[id] as Float) >= EXIT_KM) {
                st.inside = false;
                st.w1Done = false;
                st.w2Done = false;
                st.lastAheadS = -100000;
                if (enabled && exitOn) {
                    var a = alertFor(ALERT_EXIT, z);
                    a.minutes = (nowS - st.enteredS + 30) / 60;
                    out.add(a);
                }
            }
            if (st.inside) {
                if (insideId.equals("")) { insideId = id; }
                continue;
            }
            // Warnings, only for zones whose band we are in.
            var m = st.entryS >= 0 ? (st.entryS + 30) / 60 : -1;
            if (m >= 0 && st.entryInBand && m <= maxWarn + 5) {
                st.lastAheadS = nowS;
                var fire = 0;
                if (warn1Min > 0 && m <= warn1Min && !st.w1Done) {
                    fire = (warn2Min > 0 && m <= warn2Min) ? 2 : 1;
                } else if (warn2Min > 0 && m <= warn2Min && !st.w2Done) {
                    fire = 2;
                }
                if (fire > 0) {
                    st.w1Done = true;
                    if (fire == 2) { st.w2Done = true; }
                    if (enabled) {
                        var a = alertFor(ALERT_AHEAD, z);
                        a.minutes = m;
                        a.km = (gsMps * st.entryS / 1000.0).toNumber();
                        out.add(a);
                    }
                }
            } else if (nowS - st.lastAheadS > REARM_S) {
                // Out of the warning window for a while (course change): may warn again.
                st.w1Done = false;
                st.w2Done = false;
            }
        }

        summarize(gsMps);
        return out;
    }

    hidden function firstPiece(id as String) as Zone {
        return _zones[(_pieces[id] as Array<Number>)[0]];
    }

    // Fills next* for the next-zone page: the zone we are in, else the earliest ahead.
    hidden function summarize(gsMps as Float) as Void {
        nextIdx = -1;
        aheadCount = 0;
        aheadRank = 0;
        if (!insideId.equals("")) {
            var st = _status[insideId] as ZoneStatus;
            nextIdx = (_pieces[insideId] as Array<Number>)[0];
            nextInside = true;
            nextS = st.exitS;
            nextKm = st.exitS >= 0 ? (gsMps * st.exitS / 1000.0).toNumber() : 0;
            nextInBand = true;
            return;
        }
        var bestS = -1;
        var bestId = "";
        for (var k = 0; k < _ids.size(); k++) {
            var st = _status[_ids[k]] as ZoneStatus;
            if (st.entryS < 0) { continue; }
            aheadCount++;
            if (bestS < 0 || st.entryS < bestS) {
                bestS = st.entryS;
                bestId = _ids[k];
            }
        }
        if (bestS < 0) { return; }
        var stb = _status[bestId] as ZoneStatus;
        nextIdx = (_pieces[bestId] as Array<Number>)[0];
        nextInside = false;
        nextS = bestS;
        nextKm = (gsMps * bestS / 1000.0).toNumber();
        nextInBand = stb.entryInBand;
        aheadRank = 1;
    }

    // For tests: seconds to entry for an id (-1 = not ahead).
    function entrySecondsFor(id as String) as Number {
        return _status.hasKey(id) ? (_status[id] as ZoneStatus).entryS : -1;
    }
}
