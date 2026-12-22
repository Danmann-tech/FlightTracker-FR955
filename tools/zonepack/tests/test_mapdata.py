import json

from zonepack import mapdata as md
from zonepack import publish as pub


def _fc(features):
    return json.dumps({"type": "FeatureCollection", "features": features}).encode()


def _poly(ring, props=None):
    return {"type": "Feature", "properties": props or {},
            "geometry": {"type": "Polygon", "coordinates": [[[lon, lat] for lat, lon in ring + ring[:1]]]}}


def _line(pts, props=None):
    return {"type": "Feature", "properties": props or {},
            "geometry": {"type": "LineString", "coordinates": [[lon, lat] for lat, lon in pts]}}


def test_clips_to_corridor_and_encodes_ints():
    land = _fc([_poly([(-40, 140), (-40, 155), (-30, 155), (-30, 140)], {"NAME": "Australia"}),
                _poly([(10, 10), (10, 11), (11, 11), (11, 10)])])            # far away: dropped
    rivers = _fc([_line([(-36.0, 146.0), (-36.0, 147.0)], {"featurecla": "River", "scalerank": 3}),
                  _line([(-36.5, 146.0), (-36.5, 147.0)], {"scalerank": 9})])   # too minor
    data = {"countries": land, "rivers": rivers, "lakes": None, "states": None}
    m = md.build_map([(-35.3069, 149.195), (-37.6733, 144.8433)], 200, lambda k: data.get(k))
    assert m["v"] == 1 and len(m["land"]) == 1 and len(m["rivers"]) == 1 and m["lakes"] == [] and m["states"] == []
    ring = m["land"][0]
    assert all(isinstance(v, int) for v in ring) and len(ring) % 2 == 0
    lats = ring[0::2]
    assert min(lats) >= m["bbox"][0] - 1 and max(lats) <= m["bbox"][2] + 1
    s, w, n, e = m["bbox"]
    assert s < -37673 and n > -35307 and w < 144843 and e > 149195


def test_antimeridian_route_keeps_lons_unwrapped():
    # Fiji-ish route across 180: land on both sides comes back on the route's side.
    land = _fc([_poly([(-19, 177), (-19, 179.9), (-16, 179.9), (-16, 177)]),
                _poly([(-19, -179.9), (-19, -178), (-16, -178), (-16, -179.9)])])
    m = md.build_map([(-17.75, 177.44), (-18.0, -178.5)], 150, lambda k: land if k == "countries" else None)
    lons = [v for r in m["land"] for v in r[1::2]]
    assert len(m["land"]) == 2
    assert min(lons) > 170000 and max(lons) < 190000     # -178 became 182


def test_publish_copies_map(tmp_path):
    out = tmp_path / "out"
    out.mkdir()
    (out / "pack.json").write_text(json.dumps({"v": 1, "parts": ["pack-1.json"], "map": "pack-map.json"}))
    (out / "pack-1.json").write_text("{}")
    (out / "pack-map.json").write_text("{}")
    tok = tmp_path / "tok"
    tok.write_text("abcdefghijklmnopqrstuv\n")
    url = pub.publish(out / "pack.json", tmp_path / "site", "https://x.github.io/r", tok)
    assert url == "https://x.github.io/r/abcdefghijklmnopqrstuv/pack.json"
    assert (tmp_path / "site" / "abcdefghijklmnopqrstuv" / "pack-map.json").exists()
