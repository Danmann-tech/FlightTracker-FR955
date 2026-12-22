import Toybox.Application.Storage;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// One zone from the pack (format: tools/zonepack/src/zonepack/pack.py).
// Coordinates stay as integers in 1/1000 degree, flat [lat, lon, ...], ring not
// closed, longitudes unwrapped along the route.
class Zone {
    var id as String;
    var type as ZoneType;
    var name as String;
    var source as String;
    var floorFt as Number;
    var floorRef as Number;   // 0 GND, 1 MSL, 2 STD
    var ceilFt as Number;
    var ceilRef as Number;
    var pts as Array<Number>;     // as stored (drawing)
    var ptsF as Array<Float>;     // same, as Float (point-in-polygon without conversions)
    var minLat as Number = 0;
    var maxLat as Number = 0;
    var minLon as Number = 0;
    var maxLon as Number = 0;
    var cLat as Float = 0.0;    // bounding-box centre, degrees (cLon unwrapped like pts)
    var cLon as Float = 0.0;
    var radKm as Float = 0.0;   // centre to farthest corner

    function initialize(d as Dictionary) {
        id = d["id"] as String;
        var t = d["t"] as String;
        type = t.equals("R") ? ZONE_RESTRICTED : t.equals("P") ? ZONE_PROHIBITED : t.equals("D") ? ZONE_DANGER : ZONE_ADVISORY;
        name = d["n"] as String;
        source = d["s"] as String;
        floorFt = d["f"] as Number;
        floorRef = d["fr"] as Number;
        ceilFt = d["c"] as Number;
        ceilRef = d["cr"] as Number;
        pts = d["p"] as Array<Number>;
        ptsF = new [pts.size()] as Array<Float>;
        for (var i = 0; i < pts.size(); i++) { ptsF[i] = pts[i].toFloat(); }
        minLat = 90000; maxLat = -90000; minLon = 999999; maxLon = -999999;
        for (var i = 0; i + 1 < pts.size(); i += 2) {
            var la = pts[i];
            var lo = pts[i + 1];
            if (la < minLat) { minLat = la; }
            if (la > maxLat) { maxLat = la; }
            if (lo < minLon) { minLon = lo; }
            if (lo > maxLon) { maxLon = lo; }
        }
        cLat = (minLat + maxLat) / 2000.0;
        cLon = (minLon + maxLon) / 2000.0;
        radKm = Geo.distanceKm(cLat, cLon, maxLat / 1000.0, maxLon / 1000.0).toFloat();
        var r2 = Geo.distanceKm(cLat, cLon, minLat / 1000.0, maxLon / 1000.0).toFloat();
        if (r2 > radKm) { radKm = r2; }
    }

    // "all levels", "SFC–FL260", "FL100–UNL", "2,500 ft–FL95"
    function band() as String {
        if (floorFt == 0 && floorRef == 0 && ceilFt >= 99999) { return "all levels"; }
        return level(floorFt, floorRef) + "–" + level(ceilFt, ceilRef);
    }
}

function level(ft as Number, ref as Number) as String {
    if (ft >= 99999) { return "UNL"; }
    if (ft == 0 && ref == 0) { return "SFC"; }
    if (ref == 2) { return "FL" + (ft / 100); }
    return Ui.thousands(ft) + (ref == 0 ? " ft AGL" : " ft");
}

// Checks the downloaded index (tools/zonepack: pack.split). Null if fine,
// otherwise a short reason.
function validateIndex(d as Dictionary?) as String? {
    if (d == null) { return "empty response"; }
    if (!(d["v"] instanceof Number) || (d["v"] as Number) != 1) { return "unknown pack version"; }
    if (!(d["date"] instanceof String)) { return "missing data date"; }
    var r = d["route"];
    if (!(r instanceof Dictionary) || !((r as Dictionary)["p"] instanceof Array)) { return "missing route"; }
    var rp = (r as Dictionary)["p"] as Array;
    if (rp.size() < 4 || rp.size() % 2 != 0) { return "bad route"; }
    var parts = d["parts"];
    if (!(parts instanceof Array)) { return "missing parts"; }
    var pa = parts as Array;
    for (var i = 0; i < pa.size(); i++) {
        if (!(pa[i] instanceof String)) { return "bad part name"; }
    }
    return null;
}

// Checks one downloaded part.
function validatePart(d as Dictionary?, expected as Number) as String? {
    if (d == null) { return "empty part"; }
    if (!(d["part"] instanceof Number) || (d["part"] as Number) != expected) { return "wrong part"; }
    var zs = d["zones"];
    if (!(zs instanceof Array)) { return "missing zones"; }
    var za = zs as Array;
    for (var i = 0; i < za.size(); i++) {
        var z = za[i];
        if (!(z instanceof Dictionary)) { return "bad zone " + i; }
        var zd = z as Dictionary;
        if (!(zd["id"] instanceof String) || !(zd["p"] instanceof Array) || !(zd["f"] instanceof Number)
            || !(zd["c"] instanceof Number) || !(zd["t"] instanceof String)) {
            return "bad zone " + i;
        }
        var p = zd["p"] as Array;
        if (p.size() < 6 || p.size() % 2 != 0) { return "bad outline in zone " + i; }
    }
    var ps = d["places"];
    if (ps != null) {
        if (!(ps instanceof Array)) { return "bad places"; }
        var pa = ps as Array;
        for (var i = 0; i < pa.size(); i++) {
            var r = pa[i];
            if (!(r instanceof Array) || (r as Array).size() != 5 || !((r as Array)[0] instanceof String)
                || !((r as Array)[2] instanceof Number) || !((r as Array)[3] instanceof Number)) {
                return "bad place " + i;
            }
        }
    }
    return null;
}

// "https://x/y/pack.json" -> "https://x/y/"
function baseUrl(url as String) as String {
    var chars = url.toCharArray();
    for (var i = chars.size() - 1; i >= 0; i--) {
        if (chars[i] == '/') { return url.substring(0, i + 1) as String; }
    }
    return url;
}

// Download over HTTPS through the phone: the index first, then each part.
// The watch rejects responses above about 15 KB, so packs come in parts of
// at most 8 KB. Zones go straight into the spare storage slot (A/B) as parts
// arrive; the active slot switches only after the last part, so a failed or
// partial download never replaces a good pack.
class ZonePack {
    var zones as Array<Zone> = [] as Array<Zone>;
    var ids as Array<String> = [] as Array<String>;   // unique ids, order of first appearance
    var date as String = "";
    var origin as String = "";
    var dest as String = "";
    var route as Array<Number> = [] as Array<Number>;
    var loaded as Boolean = false;
    var places as Places = new Places();
    var border as Array = [];        // [[km, "Country"], ...] ("" = water)
    var tz as Array = [];            // [[km, offset minutes], ...]
    var dtz as Number = 0;           // destination UTC offset, minutes
    var hasTz as Boolean = false;
    var progress as String = "";   // "part 2 of 4" while downloading

    hidden var _callback as Method(ok as Boolean, msg as String) as Void?;
    hidden var _busy as Boolean = false;
    hidden var _base as String = "";
    hidden var _index as Dictionary?;
    hidden var _parts as Array<String> = [] as Array<String>;
    hidden var _part as Number = 0;
    hidden var _slot as String = "";
    hidden var _n as Number = 0;
    hidden var _pn as Number = 0;

    function initialize() {
    }

    // ------------------------------------------------ download
    function download(url as String, callback as Method(ok as Boolean, msg as String) as Void) as Void {
        if (_busy) { return; }
        if (url.equals("")) {
            callback.invoke(false, "No pack URL in settings");
            return;
        }
        if (url.find("https://") != 0 && !isDebugUrl(url)) {
            callback.invoke(false, "Pack URL must start https://");
            return;
        }
        _callback = callback;
        _busy = true;
        _base = baseUrl(url);
        _part = 0;
        progress = "index";
        request(url, method(:onIndex));
    }

    hidden function request(url as String, cb as Method(code as Number, data as Dictionary or String or Null) as Void) as Void {
        Communications.makeWebRequest(url, null, {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        }, cb);
    }

    function cancel() as Void {
        if (_busy) {
            if (!progress.equals("") && _base.equals("")) {
                finish(false, "Cancelled");
                return;
            }
            Communications.cancelAllRequests();
            finish(false, "Cancelled");
        }
    }

    hidden function finish(ok as Boolean, msg as String) as Void {
        _busy = false;
        _index = null;
        _base = "";
        progress = "";
        var cb = _callback;
        _callback = null;
        if (!ok && !_slot.equals("")) {
            clearSlot(_slot);   // drop a half-written pack; the active one is untouched
            _slot = "";
        }
        if (cb != null) { cb.invoke(ok, msg); }
    }

    function onIndex(code as Number, data as Dictionary or String or Null) as Void {
        if (_callback == null) { return; }  // cancelled
        if (code != 200) { finish(false, errorText(code)); return; }
        if (!(data instanceof Dictionary)) { finish(false, "Not a zone pack"); return; }
        var err = acceptIndex(data as Dictionary);
        if (err != null) { finish(false, err); return; }
        nextPart();
    }

    // Checks the index and opens the spare slot. Null if fine, else the reason.
    // Shared by the web download and packs sent by the phone.
    function acceptIndex(data as Dictionary) as String? {
        var err = validateIndex(data);
        if (err != null) { return "Bad pack: " + err; }
        _index = data;
        _parts = data["parts"] as Array<String>;
        try {
            beginStore();
        } catch (e instanceof Lang.Exception) {
            return "Storage full";
        }
        _part = 0;
        return null;
    }

    // Checks and stores the next part. Null if fine, else the reason.
    function acceptPart(data as Dictionary) as String? {
        var err = validatePart(data, _part + 1);
        if (err != null) { return "Bad pack: " + err; }
        try {
            storeZones(data["zones"] as Array);
            var pl = data["places"];
            if (pl instanceof Array) { storePlaces(pl as Array); }
        } catch (e instanceof Lang.Exception) {
            return "Storage full";
        }
        _part++;
        progress = "part " + _part + " of " + _parts.size();
        return null;
    }

    function partsDone() as Boolean { return _part >= _parts.size(); }

    function partCount() as Number { return _parts.size(); }

    // After the last part: switch slots and load. Null if fine.
    function complete() as String? {
        try {
            finishStore(_index as Dictionary);
        } catch (e instanceof Lang.Exception) {
            return "Storage full";
        }
        load();
        return null;
    }

    // ------------------------------------------------ from the phone
    // The phone sends the index, then each part; the watch confirms each.
    function beginPhone(index as Dictionary, callback as Method(ok as Boolean, msg as String) as Void) as String? {
        if (_busy) { cancel(); }
        _callback = callback;
        _busy = true;
        progress = "index";
        var err = acceptIndex(index);
        if (err != null) { finish(false, err); }
        return err;
    }

    function phonePart(data as Dictionary) as String? {
        if (!_busy) { return "Not receiving"; }
        var err = acceptPart(data);
        if (err != null) { finish(false, err); return err; }
        if (partsDone()) {
            err = complete();
            if (err != null) { finish(false, err); return err; }
            Storage.setValue("pk.src", "phone");
            finish(true, ids.size() + " zones from phone");
        }
        return null;
    }

    function failPhone(msg as String) as Void {
        if (_busy) { finish(false, msg); }
    }

    function busy() as Boolean { return _busy; }

    function fromPhone() as Boolean {
        var v = Storage.getValue("pk.src");
        return (v instanceof String) && (v as String).equals("phone");
    }

    hidden function nextPart() as Void {
        if (partsDone()) {
            var err = complete();
            if (err != null) { finish(false, err); return; }
            Storage.setValue("pk.src", "web");
            finish(true, ids.size() + " zones loaded");
            return;
        }
        progress = "part " + (_part + 1) + " of " + _parts.size();
        WatchUi.requestUpdate();
        request(_base + _parts[_part], method(:onPart));
    }

    function onPart(code as Number, data as Dictionary or String or Null) as Void {
        if (_callback == null) { return; }
        if (code != 200) { finish(false, errorText(code) + ", " + progress); return; }
        if (!(data instanceof Dictionary)) { finish(false, "Not a zone pack part"); return; }
        var err = acceptPart(data as Dictionary);
        if (err != null) { finish(false, err); return; }
        data = null;  // free the parsed part before the next request
        nextPart();
    }

    function errorText(code as Number) as String {
        switch (code) {
            case Communications.BLE_CONNECTION_UNAVAILABLE: return "Phone not connected (-104)";
            case Communications.NETWORK_REQUEST_TIMED_OUT: return "Timed out (-300)";
            case Communications.NETWORK_RESPONSE_TOO_LARGE: return "Part too large (-402)";
            case Communications.NETWORK_RESPONSE_OUT_OF_MEMORY: return "Part too large (-403)";
            case Communications.SECURE_CONNECTION_REQUIRED: return "Needs https (-1001)";
            case Communications.INVALID_HTTP_BODY_IN_NETWORK_RESPONSE: return "Not JSON (-400)";
            case Communications.UNSUPPORTED_CONTENT_TYPE_IN_RESPONSE: return "Not JSON (-1002)";
            case 404: return "Pack not found (404)";
        }
        return "Download failed (" + code + ")";
    }

    // ------------------------------------------------ storage
    hidden function slot() as String {
        var s = Storage.getValue("pk.slot");
        return (s instanceof String) ? s : "";
    }

    hidden function clearSlot(sl as String) as Void {
        var n = Storage.getValue(sl + ".n");
        // Zones may have been written without ".n" (interrupted download): also
        // delete keys until the first missing one.
        var i = 0;
        while (true) {
            var k = sl + ".z" + i;
            if (Storage.getValue(k) == null && (!(n instanceof Number) || i >= n)) { break; }
            Storage.deleteValue(k);
            i++;
        }
        var j = 0;
        while (Storage.getValue(sl + ".p" + j) != null) {
            Storage.deleteValue(sl + ".p" + j);
            j++;
        }
        Storage.deleteValue(sl + ".n");
        Storage.deleteValue(sl + ".pn");
        Storage.deleteValue(sl + ".meta");
        Storage.deleteValue(sl + ".route");
        Storage.deleteValue(sl + ".x");
    }

    // Three steps, also used directly by the unit tests.
    function beginStore() as Void {
        _slot = slot().equals("A") ? "B" : "A";
        clearSlot(_slot);
        _n = 0;
        _pn = 0;
    }

    // One stored value per part's places (each part is <= 8 KB, the limit is 32 KB).
    function storePlaces(rows as Array) as Void {
        if (rows.size() == 0) { return; }
        Storage.setValue(_slot + ".p" + _pn, rows as Array<Storage.ValueType>);
        _pn++;
    }

    function storeZones(zs as Array) as Void {
        for (var i = 0; i < zs.size(); i++) {
            Storage.setValue(_slot + ".z" + _n, zs[i] as Dictionary<String, Storage.ValueType>);
            _n++;
        }
    }

    function finishStore(index as Dictionary) as Void {
        var r = index["route"] as Dictionary;
        Storage.setValue(_slot + ".route", r["p"] as Array<Number>);
        Storage.setValue(_slot + ".meta", {
            "date" => index["date"] as String,
            "o" => r["o"] as String,
            "d" => r["d"] as String,
            "built" => (index["built"] instanceof String) ? index["built"] as String : ""
        });
        var x = {} as Dictionary<String, Storage.ValueType>;
        if (index["border"] instanceof Array) { x["border"] = index["border"] as Array<Storage.ValueType>; }
        if (index["tz"] instanceof Array) { x["tz"] = index["tz"] as Array<Storage.ValueType>; }
        if (index["dtz"] instanceof Number) { x["dtz"] = index["dtz"] as Number; }
        Storage.setValue(_slot + ".x", x);
        Storage.setValue(_slot + ".pn", _pn);
        Storage.setValue(_slot + ".n", _n);
        var old = slot();
        Storage.setValue("pk.slot", _slot);   // switch only when everything is written
        if (!old.equals("") && !old.equals(_slot)) { clearSlot(old); }
        _slot = "";
    }

    function load() as Boolean {
        var sl = slot();
        zones = [] as Array<Zone>;
        ids = [] as Array<String>;
        loaded = false;
        if (sl.equals("")) { return false; }
        var meta = Storage.getValue(sl + ".meta");
        var n = Storage.getValue(sl + ".n");
        var r = Storage.getValue(sl + ".route");
        if (!(meta instanceof Dictionary) || !(n instanceof Number) || !(r instanceof Array)) { return false; }
        var m = meta as Dictionary;
        date = m["date"] as String;
        origin = m["o"] as String;
        dest = m["d"] as String;
        route = r as Array<Number>;
        for (var i = 0; i < (n as Number); i++) {
            var zd = Storage.getValue(sl + ".z" + i);
            if (zd instanceof Dictionary) {
                var z = new Zone(zd as Dictionary);
                zones.add(z);
                if (ids.indexOf(z.id) < 0) { ids.add(z.id); }
            }
        }
        places = new Places();
        var pn = Storage.getValue(sl + ".pn");
        if (pn instanceof Number) {
            for (var j = 0; j < (pn as Number); j++) {
                var rows = Storage.getValue(sl + ".p" + j);
                if (rows instanceof Array) { places.addRows(rows as Array); }
            }
        }
        var x = Storage.getValue(sl + ".x");
        border = [];
        tz = [];
        dtz = 0;
        hasTz = false;
        if (x instanceof Dictionary) {
            var xd = x as Dictionary;
            if (xd["border"] instanceof Array) { border = xd["border"] as Array; }
            if (xd["tz"] instanceof Array) { tz = xd["tz"] as Array; hasTz = tz.size() > 0; }
            if (xd["dtz"] instanceof Number) { dtz = xd["dtz"] as Number; }
        }
        loaded = true;
        return true;
    }

    // Comma-separated unique ids for the FIT session summary.
    function idList() as String {
        var s = "";
        for (var i = 0; i < ids.size(); i++) {
            s += (i > 0 ? "," : "") + ids[i];
        }
        return s;
    }

    // 1-based index into ids (0 = none), as recorded in the FIT zone_index field.
    function idIndex(id as String) as Number {
        return ids.indexOf(id) + 1;
    }
}

// Debug builds may fetch from http://localhost (simulator only).
(:debug)
function isDebugUrl(url as String) as Boolean {
    return url.find("http://localhost") == 0 || url.find("http://127.0.0.1") == 0;
}

(:release)
function isDebugUrl(url as String) as Boolean {
    return false;
}
