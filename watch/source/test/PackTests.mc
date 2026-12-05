import Toybox.Lang;
import Toybox.Test;

// Index + one part, as tools/zonepack writes them.
function sampleIndex(date as String) as Dictionary {
    return {"v" => 1, "date" => date, "built" => "2026-12-05T12:00Z",
            "route" => {"o" => "EGLL", "d" => "OMDB", "p" => [51477, -461, 25253, 55364]},
            "nz" => 2, "parts" => ["pack-1.json"], "src" => ["test"]};
}

function samplePack(date as String, nZones as Number) as Dictionary {
    var zones = [] as Array<Dictionary>;
    for (var i = 0; i < nZones; i++) {
        zones.add({"id" => "CZIB-T" + i, "t" => "C", "n" => "FIR T" + i, "s" => "EASA",
                   "f" => 0, "fr" => 0, "c" => 99999, "cr" => 2,
                   "p" => [33000, 44000, 33000, 46000, 35000, 46000, 35000, 44000]});
    }
    zones.add({"id" => "OA-12345678", "t" => "R", "n" => "XX-R 12", "s" => "OpenAIP",
               "f" => 0, "fr" => 0, "c" => 26000, "cr" => 2,
               "p" => [10000, 20000, 10000, 21000, 11000, 21000]});
    return {"v" => 1, "part" => 1, "zones" => zones};
}

(:test)
function testValidateAcceptsGood(logger as Logger) as Boolean {
    return validateIndex(sampleIndex("2026-12-04")) == null && validatePart(samplePack("x", 2), 1) == null;
}

(:test)
function testValidateRejectsBad(logger as Logger) as Boolean {
    var ok = validateIndex(null) != null && validatePart(null, 1) != null;
    var p = sampleIndex("2026-12-04");
    p["v"] = 2;
    ok = ok && validateIndex(p) != null;
    p = sampleIndex("2026-12-04");
    p.remove("date");
    ok = ok && validateIndex(p) != null;
    p = sampleIndex("2026-12-04");
    var rt = p["route"] as Dictionary;
    rt["p"] = [1, 2, 3];
    ok = ok && validateIndex(p) != null;
    p = sampleIndex("2026-12-04");
    p["parts"] = [1];
    ok = ok && validateIndex(p) != null;
    var part = samplePack("x", 1);
    var z0 = (part["zones"] as Array)[0] as Dictionary;
    z0["p"] = [1, 2, 3, 4];  // only two points
    ok = ok && validatePart(part, 1) != null;
    ok = ok && validatePart(samplePack("x", 1), 2) != null;  // wrong part number
    return ok;
}

(:test)
function testBaseUrl(logger as Logger) as Boolean {
    return baseUrl("https://u.github.io/r/abc/pack.json").equals("https://u.github.io/r/abc/")
        && baseUrl("pack.json").equals("pack.json");
}

(:test)
function testZoneParsingAndBand(logger as Logger) as Boolean {
    var p = samplePack("2026-12-04", 1);
    var zs = p["zones"] as Array;
    var c = new Zone(zs[0] as Dictionary);
    var r = new Zone(zs[1] as Dictionary);
    logger.debug("bands: " + c.band() + " | " + r.band());
    return c.type == ZONE_ADVISORY && r.type == ZONE_RESTRICTED
        && c.band().equals("all levels") && r.band().equals("SFC–FL260")
        && c.minLat == 33000 && c.maxLat == 35000 && c.minLon == 44000 && c.maxLon == 46000;
}

(:test)
function testLevelText(logger as Logger) as Boolean {
    return level(0, 0).equals("SFC") && level(9500, 2).equals("FL95") && level(5000, 1).equals("5,000 ft")
        && level(2500, 0).equals("2,500 ft AGL") && level(99999, 2).equals("UNL");
}

(:test)
function testStoreAndReloadSwitchesSlots(logger as Logger) as Boolean {
    // Zone ids: part 1 has CZIB-T0, CZIB-T1, OA-12345678; part 2 has OA-12345678 again.
    var a = new ZonePack();
    a.beginStore();
    a.storeZones((samplePack("", 2)["zones"]) as Array);   // part 1
    a.storeZones((samplePack("", 0)["zones"]) as Array);   // part 2
    a.finishStore(sampleIndex("2026-12-01"));
    var ok = a.load() && a.date.equals("2026-12-01") && a.zones.size() == 4 && a.ids.size() == 3;
    // A second pack replaces the first completely.
    a.beginStore();
    a.storeZones((samplePack("", 1)["zones"]) as Array);
    a.finishStore(sampleIndex("2026-12-04"));
    var b = new ZonePack();
    ok = ok && b.load() && b.date.equals("2026-12-04") && b.zones.size() == 2;
    ok = ok && b.origin.equals("EGLL") && b.dest.equals("OMDB") && b.route.size() == 4;
    ok = ok && b.idList().equals("CZIB-T0,OA-12345678") && b.idIndex("OA-12345678") == 2 && b.idIndex("nope") == 0;
    logger.debug("ids " + b.idList());
    return ok;
}

(:test)
function testInterruptedDownloadKeepsOldPack(logger as Logger) as Boolean {
    var a = new ZonePack();
    a.beginStore();
    a.storeZones((samplePack("", 1)["zones"]) as Array);
    a.finishStore(sampleIndex("2026-12-01"));
    // New download writes some zones, then fails before finishStore.
    a.beginStore();
    a.storeZones((samplePack("", 5)["zones"]) as Array);
    var b = new ZonePack();
    var ok = b.load() && b.date.equals("2026-12-01") && b.zones.size() == 2;
    // The next download starts clean in the same spare slot.
    a.beginStore();
    a.storeZones((samplePack("", 0)["zones"]) as Array);
    a.finishStore(sampleIndex("2026-12-04"));
    ok = ok && b.load() && b.date.equals("2026-12-04") && b.zones.size() == 1;
    return ok;
}
