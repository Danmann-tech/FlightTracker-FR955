import Toybox.Application.Storage;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Messages with the iPhone companion app (protocol: docs/phone-protocol.md).
// Every message is a Dictionary with a type in "t".
//
// Phone -> watch: "hi" keep-alive, "fx" GPS fix, "p0"/"pp"/"px" zone pack.
// Watch -> phone: "st" status, "ak" pack acknowledgement, "rq" pack request,
//                 "rl" relay request, "tr" trip record chunks.
//
// The watch never waits for the phone: everything here is fire-and-forget,
// one transmit at a time, and the app works the same without a phone.
class PhoneLink {
    const LINK_TIMEOUT_MS = 90000;   // no message for this long: phone app gone
    const STATUS_EVERY_MS = 10000;
    const PACK_TIMEOUT_MS = 60000;   // pack transfer: no part for this long = failed
    const ROWS_PER_CHUNK = 60;

    hidden var _lastRxMs as Number = -1;
    hidden var _lastStatusMs as Number = -1;
    hidden var _lastPartMs as Number = -1;
    hidden var _queue as Array<Dictionary> = [] as Array<Dictionary>;
    hidden var _sending as Boolean = false;
    hidden var _registered as Boolean = false;
    hidden var _tripChunks as Number = 0;   // trip chunks still waiting for delivery
    var fixes as Number = 0;

    function initialize() {
    }

    function start() as Void {
        if (!(Communications has :registerForPhoneAppMessages)) { return; }
        Communications.registerForPhoneAppMessages(method(:onMessage));
        _registered = true;
    }

    function linked() as Boolean {
        return _lastRxMs >= 0 && getApp().clockMs() - _lastRxMs < LINK_TIMEOUT_MS;
    }

    function onMessage(msg as Communications.PhoneAppMessage) as Void {
        var d = msg.data;
        if (!(d instanceof Dictionary)) { return; }
        handle(d as Dictionary);
    }

    // Also called directly by the unit tests.
    function handle(d as Dictionary) as Void {
        var app = getApp();
        var s = app.state;
        var t = d["t"];
        if (!(t instanceof String)) { return; }
        var wasLinked = linked();
        _lastRxMs = app.clockMs();
        // Messages arrive at random points within the second, which sharpens the UTC clock.
        app.tracker.utc.observe(app.epochS(), _lastRxMs);
        s.phoneLink = true;
        if (t.equals("hi")) {
            s.relayOn = d["relay"] == true;
            sendStatus();
            if (!wasLinked) { resendTrip(); }
        } else if (t.equals("fx")) {
            onFix(d);
        } else if (t.equals("p0")) {
            onPackIndex(d);
        } else if (t.equals("pp")) {
            onPackPart(d);
        } else if (t.equals("px")) {
            app.pack.failPhone("Cancelled on phone");
        }
        WatchUi.requestUpdate();
    }

    hidden function onFix(d as Dictionary) as Void {
        var la = d["la"];
        var lo = d["lo"];
        var ac = d["ac"];
        if (!(la instanceof Number) || !(lo instanceof Number) || !(ac instanceof Number)) { return; }
        var sp = d["sp"];
        var hd = d["hd"];
        var al = d["al"];
        var va = d["va"];
        var tm = d["tm"];
        var s = getApp().state;
        s.relayOn = true;
        // Altitude only with a usable vertical accuracy, like a 3-D fix on the watch.
        var altM = (al instanceof Number && va instanceof Number && (va as Number) > 0 && (va as Number) <= 100)
                   ? (al as Number).toFloat() : null;
        var used = getApp().tracker.ingestPhone(
            (la as Number).toDouble() / 100000.0d, (lo as Number).toDouble() / 100000.0d,
            sp instanceof Number ? (sp as Number) / 10.0 : null,
            hd instanceof Number && (hd as Number) >= 0 ? (hd as Number) / 10.0 : null,
            altM, ac as Number,
            tm instanceof Number && (tm as Number) >= 0 && (tm as Number) < DAY_MS ? tm as Number : -1);
        if (used) { fixes++; }
    }

    // ------------------------------------------------ zone pack from the phone
    hidden function onPackIndex(d as Dictionary) as Void {
        var app = getApp();
        var ix = d["ix"];
        if (!(ix instanceof Dictionary)) { ack(0, "Not a zone pack"); return; }
        var s = app.state;
        s.downloading = true;
        s.lastError = "";
        s.rxPart = 0;
        s.rxParts = d["n"] instanceof Number ? d["n"] as Number : 0;
        s.rxKb = "";
        var err = app.pack.beginPhone(ix as Dictionary, app.method(:onDownloaded));
        _lastPartMs = app.clockMs();
        ack(0, err);
    }

    hidden function onPackPart(d as Dictionary) as Void {
        var app = getApp();
        var i = d["i"] instanceof Number ? d["i"] as Number : 0;
        var part = d["d"];
        var err = null as String?;
        if (!app.pack.busy()) {
            err = "Not receiving";
        } else if (!(part instanceof Dictionary)) {
            err = "Not a zone pack part";
            app.pack.failPhone(err);
        } else {
            var s = app.state;
            s.rxPart = i;
            if (d["kb"] instanceof String) { s.rxKb = d["kb"] as String; }
            err = app.pack.phonePart(part as Dictionary);
        }
        _lastPartMs = app.clockMs();
        ack(i, err);
    }

    hidden function ack(i as Number, err as String?) as Void {
        send({"t" => "ak", "i" => i, "ok" => err == null ? 1 : 0, "m" => err == null ? "" : err});
    }

    function cancelledOnWatch() as Void {
        ack(getApp().state.rxPart, "Cancelled on watch");
    }

    // ------------------------------------------------ requests from the watch menu
    function requestPack() as Void {
        var s = getApp().state;
        send({"t" => "rq", "o" => s.origin, "d" => s.dest});
        WatchUi.showToast(linked() ? "Asked phone for pack" : "Open the phone app", null);
    }

    function requestRelay(on as Boolean) as Void {
        send({"t" => "rl", "on" => on ? 1 : 0});
        WatchUi.showToast(linked() ? (on ? "Asked phone to relay" : "Asked phone to stop") : "Open the phone app", null);
    }

    // ------------------------------------------------ status (1 Hz from the app)
    function tick() as Void {
        var app = getApp();
        var now = app.clockMs();
        var s = app.state;
        if (s.phoneLink && !linked()) {
            s.phoneLink = false;
            s.relayOn = false;
        }
        if (app.pack.busy() && s.rxParts > 0 && _lastPartMs >= 0 && now - _lastPartMs > PACK_TIMEOUT_MS) {
            app.pack.failPhone("Phone stopped sending");
        }
        if (linked() && (_lastStatusMs < 0 || now - _lastStatusMs >= STATUS_EVERY_MS)) {
            sendStatus();
        }
    }

    function sendStatus() as Void {
        var app = getApp();
        var s = app.state;
        _lastStatusMs = app.clockMs();
        var hasPos = app.tracker.hasFix() || s.routeEstimate;
        send({
            "t" => "st",
            "pos" => hasPos ? 1 : 0,
            "la" => (s.posLat * 100000.0).toNumber(),
            "lo" => (Geo.normLon(s.posLon.toDouble()) * 100000.0d).toNumber(),
            "al" => s.hasAlt ? s.gpsAltM.toNumber() : null,
            "sp" => (s.gsMps * 10.0).toNumber(),
            "hd" => (s.trackDeg * 10.0).toNumber(),
            "q" => s.fixQuality,
            "src" => positionSource(s) as Number,
            "own" => app.tracker.ownFixAgeS(),
            "sm" => app.tracker.mode,
            "we" => errOut(app.tracker.watchErrM(_lastStatusMs)),
            "pe" => errOut(app.tracker.phoneErrM(_lastStatusMs)),
            "gp" => app.tracker.gpsPaused ? 1 : 0,
            "np" => app.tracker.needsPhone(_lastStatusMs) ? 1 : 0,
            "trk" => app.tracking ? 1 : 0,
            "ph" => s.phase as Number,
            "cab" => s.hasCabin ? s.cabinFt.toNumber() : null,
            "hr" => s.heartRate,
            "o" => s.origin,
            "d" => s.dest,
            "pd" => s.packDate,
            "nz" => s.zoneCount,
            "bat" => s.batteryPct.toNumber()
        });
    }

    // ------------------------------------------------ trip record
    // Sent after Save & exit. Kept in Storage until the phone has it, so a
    // trip saved without the phone nearby goes over the next time they meet.
    function sendTrip(header as Dictionary, rows as Array<Number>) as Void {
        try {
            Storage.setValue("trip.h", header as Dictionary<String, Storage.ValueType>);
            Storage.setValue("trip.r", rows as Array<Storage.ValueType>);
        } catch (e instanceof Lang.Exception) {
            System.println("trip not stored: " + e.getErrorMessage());
        }
        queueTrip(header, rows);
    }

    hidden function resendTrip() as Void {
        if (_tripChunks > 0) { return; }
        var h = Storage.getValue("trip.h");
        var r = Storage.getValue("trip.r");
        if (h instanceof Dictionary && r instanceof Array) {
            queueTrip(h as Dictionary, r as Array<Number>);
        }
    }

    hidden function queueTrip(header as Dictionary, rows as Array<Number>) as Void {
        var nRows = rows.size() / TRIP_ROW;
        var n = (nRows + ROWS_PER_CHUNK - 1) / ROWS_PER_CHUNK;
        if (n < 1) { n = 1; }
        _tripChunks = n;
        for (var k = 0; k < n; k++) {
            var a = k * ROWS_PER_CHUNK * TRIP_ROW;
            var b = a + ROWS_PER_CHUNK * TRIP_ROW;
            if (b > rows.size()) { b = rows.size(); }
            var m = {"t" => "tr", "id" => header["start"], "k" => k, "n" => n,
                     "r" => rows.slice(a, b)} as Dictionary;
            if (k == 0) { m["h"] = header; }
            _queue.add(m);
        }
        pump();
    }

    // ------------------------------------------------ sending
    hidden function send(m as Dictionary) as Void {
        if (!_registered) { return; }
        // Status messages replace an older one still waiting.
        if ("st".equals(m["t"])) {
            for (var i = 0; i < _queue.size(); i++) {
                if ("st".equals(_queue[i]["t"])) { _queue[i] = m; return; }
            }
        }
        if (_queue.size() >= 20) { _queue.remove(_queue[0]); }
        _queue.add(m);
        pump();
    }

    hidden function pump() as Void {
        if (_sending || _queue.size() == 0 || !_registered) { return; }
        _sending = true;
        Communications.transmit(_queue[0], null, new PhoneListener(self));
    }

    function onSent(ok as Boolean) as Void {
        _sending = false;
        if (_queue.size() == 0) { return; }
        var m = _queue[0];
        _queue.remove(m);
        if ("tr".equals(m["t"])) {
            if (!ok) {
                // Drop the rest of this trip; it stays in Storage for next time.
                var keep = [] as Array<Dictionary>;
                for (var i = 0; i < _queue.size(); i++) {
                    if (!"tr".equals(_queue[i]["t"])) { keep.add(_queue[i]); }
                }
                _queue = keep;
                _tripChunks = 0;
            } else {
                _tripChunks--;
                if (_tripChunks <= 0) {
                    Storage.deleteValue("trip.h");
                    Storage.deleteValue("trip.r");
                    _tripChunks = 0;
                }
            }
        }
        pump();
    }
}

class PhoneListener extends Communications.ConnectionListener {
    hidden var _link as PhoneLink;

    function initialize(link as PhoneLink) {
        ConnectionListener.initialize();
        _link = link;
    }

    function onComplete() as Void { _link.onSent(true); }

    function onError() as Void { _link.onSent(false); }
}

// Error estimate for the status message: whole metres, -1 = no fix from that source.
function errOut(e as Double) as Number {
    return e < 0 ? -1 : (e + 0.5d).toNumber();
}

function positionSource(s as FlightState) as PosSource {
    if (s.routeEstimate) { return SRC_ROUTE; }
    if (s.estimated) { return SRC_DR; }
    return s.source;
}

const TRIP_ROW = 4;   // Numbers per trip-record row

// One-minute samples for the trip record sent to the phone after the flight.
// Each row is four Numbers to keep memory low (about 8 KB for 8 hours):
//   [lat * 1e4, lon * 1e4, a, b]
//   a = altFt/10 (13 bits) | cabinFt/10 << 13 (11 bits) | source << 24 (2) | phase << 26 (2)
//   b = minute (12 bits) | heart rate << 12 (8 bits) | SpO2 << 20 (7 bits)
// When full, every other row is dropped and the interval doubles.
class TripLog {
    const MAX_ROWS = 480;

    var rows as Array<Number> = [] as Array<Number>;
    var everyS as Number = 60;
    hidden var _lastS as Number = -1;

    function initialize() {
    }

    function sample(s as FlightState, elapsedS as Number) as Void {
        if (_lastS >= 0 && elapsedS - _lastS < everyS) { return; }
        _lastS = elapsedS;
        if (rows.size() >= MAX_ROWS * TRIP_ROW) {
            var thin = [] as Array<Number>;
            for (var i = 0; i < rows.size(); i += 2 * TRIP_ROW) {
                for (var j = 0; j < TRIP_ROW; j++) { thin.add(rows[i + j]); }
            }
            rows = thin;
            everyS *= 2;
        }
        var row = encodeRow(s, elapsedS / 60);
        for (var j = 0; j < TRIP_ROW; j++) { rows.add(row[j]); }
    }
}

function clampN(v as Number, lo as Number, hi as Number) as Number {
    return v < lo ? lo : v > hi ? hi : v;
}

function encodeRow(s as FlightState, minute as Number) as Array<Number> {
    var altFt = s.hasAlt ? (s.gpsAltM * Geo.FT_PER_M).toNumber() : 0;
    var cabFt = s.hasCabin ? s.cabinFt.toNumber() : 0;
    var a = clampN(altFt / 10, 0, 8191) | (clampN(cabFt / 10, 0, 2047) << 13)
            | ((positionSource(s) as Number) << 24) | ((s.phase as Number) << 26);
    var b = clampN(minute, 0, 4095) | (clampN(s.heartRate, 0, 255) << 12) | (clampN(s.spo2, 0, 127) << 20);
    return [(s.posLat * 10000.0).toNumber(), (Geo.normLon(s.posLon.toDouble()) * 10000.0d).toNumber(), a, b] as Array<Number>;
}
