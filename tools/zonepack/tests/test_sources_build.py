import datetime as dt
import json
from pathlib import Path

import pytest

from zonepack import advisories as adv
from zonepack import build as bld
from zonepack import geo
from zonepack import pack as pk
from zonepack import publish as pub
from zonepack import sources as src

ROOT = Path(__file__).resolve().parents[1]
EGLL = (51.4775, -0.4614)
VHHH = (22.3080, 113.9185)


# ---------- advisories ----------

@pytest.mark.parametrize("text,floor,expect", [
    ("all", True, (0, pk.REF_GND)),
    ("all", False, (pk.UNLIMITED_FT, pk.REF_STD)),
    ("SFC", True, (0, pk.REF_GND)),
    ("FL260", False, (26000, pk.REF_STD)),
    ("fl 95", False, (9500, pk.REF_STD)),
    ("5000ft", True, (5000, pk.REF_MSL)),
    (12000, False, (12000, pk.REF_MSL)),
    ("UNL", False, (pk.UNLIMITED_FT, pk.REF_STD)),
])
def test_parse_level(text, floor, expect):
    assert adv.parse_level(text, is_floor=floor) == expect


def test_parse_level_rejects_garbage():
    with pytest.raises(adv.AdvisoryError):
        adv.parse_level("high", is_floor=False)


def test_example_file_loads():
    af = adv.load(ROOT / "advisories.example.yaml")
    assert af.reviewed == dt.date(2026, 12, 4)
    assert len(af.advisories) == 3
    act = adv.active(af)
    assert [a.id for a in act] == ["EXAMPLE-EASA-1", "EXAMPLE-FAA-1"]
    assert all(a.is_example for a in act)
    faa = act[1]
    assert (faa.floor_ft, faa.floor_ref, faa.ceiling_ft, faa.ceiling_ref) == (0, pk.REF_GND, 26000, pk.REF_STD)


def test_missing_fields_and_reviewed(tmp_path):
    f = tmp_path / "a.yaml"
    f.write_text("advisories: []\n")
    with pytest.raises(adv.AdvisoryError, match="reviewed"):
        adv.load(f)
    f.write_text("reviewed: 2026-12-01\nadvisories:\n  - id: X\n    issuer: EASA\n")
    with pytest.raises(adv.AdvisoryError, match="missing"):
        adv.load(f)


# ---------- sources ----------

def _feature(fid, lon0, lat0, lon1, lat1):
    ring = [[lon0, lat0], [lon1, lat0], [lon1, lat1], [lon0, lat1], [lon0, lat0]]
    return {"type": "Feature", "properties": {"id": fid},
            "geometry": {"type": "MultiPolygon", "coordinates": [[ring]]}}


def test_parse_firs_merges_and_falls_back_to_subsectors():
    gj = {"type": "FeatureCollection", "features": [
        _feature("AAAA", 0, 0, 1, 1), _feature("AAAA", 2, 2, 3, 3),
        _feature("BBBB-N", 0, 5, 1, 6), _feature("BBBB-S", 0, 4, 1, 5)]}
    firs = src.parse_firs(json.dumps(gj).encode())
    assert len(firs["AAAA"]) == 2
    assert firs["AAAA"][0][0] == (0.0, 0.0) and len(firs["AAAA"][0]) == 4  # (lat, lon), not closed
    rings, note = src.lookup_fir(firs, "bbbb")
    assert len(rings) == 2 and "sub-sectors" in note
    rings, note = src.lookup_fir(firs, "CCCC")
    assert rings == [] and "not found" in note


def test_parse_openaip_items():
    poly = {"type": "Polygon", "coordinates": [[[10, 50], [11, 50], [11, 51], [10, 50]]]}
    items = [
        {"_id": "abc123456789", "name": "ED-R 1 TEST", "type": 1, "geometry": poly,
         "lowerLimit": {"value": 0, "unit": 1, "referenceDatum": 0},
         "upperLimit": {"value": 100, "unit": 6, "referenceDatum": 2}},
        {"_id": "d1", "name": "D AREA", "type": 2, "geometry": poly,
         "lowerLimit": {"value": 300, "unit": 0, "referenceDatum": 1},
         "upperLimit": {"value": 5000, "unit": 1, "referenceDatum": 1}},
        {"_id": "ctr", "name": "SOME CTR", "type": 4, "geometry": poly},
    ]
    z = src.parse_openaip_items(items)
    assert [x.type for x in z] == ["R", "D"]
    assert (z[0].floor_ft, z[0].floor_ref, z[0].ceiling_ft, z[0].ceiling_ref) == (0, pk.REF_GND, 10000, pk.REF_STD)
    assert z[1].floor_ft == 984 and z[1].floor_ref == pk.REF_MSL
    assert z[0].id == "OA-56789" or z[0].id.startswith("OA-")
    assert z[0].rings[0][0] == (50.0, 10.0)


def test_fetch_openaip_pages_and_caches(tmp_path):
    poly = {"type": "Polygon", "coordinates": [[[10, 50], [11, 50], [11, 51], [10, 50]]]}
    calls = []

    def fake(url, params, headers):
        calls.append((params["page"], headers["x-openaip-api-key"], params["type"]))
        item = {"_id": f"id{params['page']}", "name": "R", "type": 1, "geometry": poly}
        return json.dumps({"items": [item], "page": params["page"], "totalPages": 2}).encode()

    cache = src.Cache(tmp_path)
    z = src.fetch_openaip(cache, api_key="k", fetch=fake, pause_s=0)
    assert len(z) == 2 and [c[0] for c in calls] == [1, 2]
    assert calls[0][1] == "k" and calls[0][2] == [1, 2, 3]
    z2 = src.fetch_openaip(cache, api_key="k", fetch=fake, pause_s=0)  # from cache
    assert len(z2) == 2 and len(calls) == 2


def test_openaip_requires_key(tmp_path, monkeypatch):
    monkeypatch.delenv("OPENAIP_API_KEY", raising=False)
    with pytest.raises(src.SourceError, match="OPENAIP_API_KEY"):
        src.fetch_openaip(src.Cache(tmp_path))


def test_parse_airports():
    csv_bytes = (b"id,ident,type,name,latitude_deg,longitude_deg,gps_code,icao_code\n"
                 b"1,EGLL,large_airport,Heathrow,51.4706,-0.461941,EGLL,EGLL\n"
                 b"2,VHHH,large_airport,Hong Kong,22.308901,113.915001,VHHH,VHHH\n")
    a = src.parse_airports(csv_bytes, ["egll", "VHHH"])
    assert a["EGLL"] == (51.4706, -0.461941)


# ---------- build ----------

def _firs_on_route():
    mid = geo.interpolate(EGLL, VHHH, 0.5)
    far = (-30.0, -60.0)
    box = lambda c, d: [(c[0] - d, c[1] - d), (c[0] - d, c[1] + d), (c[0] + d, c[1] + d), (c[0] + d, c[1] - d)]
    return {"MIDF": [box(mid, 4)], "FARF": [box(far, 2)]}


def _advfile(tmp_path, reviewed="2026-12-04", status="active"):
    f = tmp_path / "adv.yaml"
    f.write_text(f"""reviewed: {reviewed}
advisories:
  - id: CZIB-TEST-1
    issuer: EASA
    firs: [MIDF, NOPE]
    floor: all
    ceiling: all
    status: {status}
    issued: 2026-01-01
    source_url: https://example.invalid
    description: test
  - id: CZIB-TEST-2
    issuer: FAA
    firs: [FARF]
    floor: SFC
    ceiling: FL260
    status: active
    issued: 2026-01-01
    source_url: https://example.invalid
    description: test
""")
    return adv.load(f)


def test_build_end_to_end(tmp_path):
    res = bld.build(origin="egll", dest="vhhh", route_points=[EGLL, VHHH],
                    advisories=_advfile(tmp_path), firs=_firs_on_route(),
                    fir_lookup=src.lookup_fir, budget_bytes=20_000,
                    attribution=["test attribution"], today=dt.date(2026, 12, 5))
    p = res.pack
    assert p["date"] == "2026-12-04" and p["route"]["o"] == "EGLL"
    assert [z["id"] for z in p["zones"]] == ["CZIB-TEST-1"]
    z = p["zones"][0]
    assert z["t"] == "C" and z["s"] == "EASA" and z["n"] == "FIR MIDF"
    assert any("NOPE" in w for w in res.warnings)
    assert any("CZIB-TEST-2" in n for n in res.notes)  # not near the route
    assert p["src"] == ["test attribution"]
    assert res.report.total_bytes == len(pk.dumps(p).encode()) <= 20_000
    # The clipped zone is at most corridor-wide plus the conservative margin.
    lats = z["p"][0::2]
    assert (max(lats) - min(lats)) / 1000 < 8.5


def test_build_warns_on_stale_and_examples(tmp_path):
    res = bld.build(origin="EGLL", dest="VHHH", route_points=[EGLL, VHHH],
                    advisories=_advfile(tmp_path, reviewed="2026-11-01", status="example"),
                    firs=_firs_on_route(), fir_lookup=src.lookup_fir,
                    today=dt.date(2026, 12, 5))
    assert any("reviewed 34 days ago" in w for w in res.warnings)
    assert any("EXAMPLE" in w for w in res.warnings)
    assert res.pack["zones"][0]["s"] == "EASA" or res.pack["zones"][0]["s"] == "EXAMPLE"


def test_parse_point():
    assert bld.parse_point("41.5,29", {}) == (41.5, 29.0)
    assert bld.parse_point("egll", {"EGLL": EGLL}) == EGLL
    with pytest.raises(ValueError):
        bld.parse_point("95,0", {})


# ---------- publish ----------

def test_publish_copies_index_and_parts(tmp_path):
    packf = tmp_path / "pack.json"
    packf.write_text('{"v":1,"parts":["pack-1.json","pack-2.json"]}')
    (tmp_path / "pack-1.json").write_text('{"part":1}')
    (tmp_path / "pack-2.json").write_text('{"part":2}')
    site, tok = tmp_path / "site", tmp_path / ".tok"
    url = pub.publish(packf, site, "https://u.github.io/r", tok)
    t = tok.read_text().strip()
    assert url.endswith(f"/{t}/pack.json")
    assert sorted(p.name for p in (site / t).iterdir()) == ["pack-1.json", "pack-2.json", "pack.json"]
    # Republishing a smaller pack removes parts that are no longer listed.
    packf.write_text('{"v":1,"parts":["pack-1.json"]}')
    pub.publish(packf, site, "https://u.github.io/r", tok)
    assert sorted(p.name for p in (site / t).iterdir()) == ["pack-1.json", "pack.json"]


def test_publish_uses_stable_random_path(tmp_path):
    packf = tmp_path / "pack.json"
    packf.write_text('{"v":1}')
    site, tok = tmp_path / "site", tmp_path / ".tok"
    url1 = pub.publish(packf, site, "https://u.github.io/r/", tok)
    url2 = pub.publish(packf, site, "https://u.github.io/r", tok)
    assert url1 == url2 and url1.startswith("https://u.github.io/r/") and url1.endswith("/pack.json")
    t = tok.read_text().strip()
    assert len(t) >= 30
    assert (site / t / "pack.json").read_text() == '{"v":1}'
    assert (site / ".nojekyll").exists() and "Disallow: /" in (site / "robots.txt").read_text()
    assert not (site / ".tok").exists()
