import datetime as dt
import json

from zonepack import geo
from zonepack import pack as pk
from zonepack import places as pl

EGLL = (51.4775, -0.4614)
VHHH = (22.3080, 113.9185)


def _fc(features):
    return json.dumps({"type": "FeatureCollection", "features": features}).encode()


def _pt(props, lat, lon):
    return {"type": "Feature", "properties": props, "geometry": {"type": "Point", "coordinates": [lon, lat]}}


def test_watch_name_latin1_and_length():
    assert pl.watch_name("Kazan") == "Kazan"
    assert pl.watch_name("Brasília") == "Brasília"              # Latin-1 is fine
    assert pl.watch_name("Łódź", "Lodz") == "Lodz"              # falls back to the ASCII name
    assert pl.watch_name("Łódź") == "odz" or pl.watch_name("Łódź").isascii()
    assert pl.watch_name("Nanling Mountains") == "Nanling Mtns"
    assert pl.watch_name("Kama Reservoir") == "Kama Reservoir"        # fits: unchanged
    assert pl.watch_name("Kuybyshev Reservoir") == "Kuybyshev Res."
    long = pl.watch_name("Naberezhnye Chelny")
    assert len(long) <= pl.NAME_MAX and long.endswith(".")


def test_parse_cities_keeps_big_and_capitals():
    fc = _fc([
        _pt({"featurecla": "Populated place", "name": "Big", "pop_max": 300000}, 10, 10),
        _pt({"featurecla": "Populated place", "name": "Small", "pop_max": 90000}, 10, 11),
        _pt({"featurecla": "Admin-0 capital", "name": "Cap", "pop_max": 50000}, 10, 12),
    ])
    c = pl.parse_cities(fc)
    assert [(x.name, x.kind) for x in c] == [("Big", "c"), ("Cap", "C")]


def test_select_near_route_and_limit():
    route = geo.route_line([EGLL, VHHH], 100)
    near = pl.near_route(route, 500)
    mid = geo.interpolate(EGLL, VHHH, 0.5)
    far = (-30.0, -60.0)
    places = [pl.Place("A", "c", mid[0], mid[1], 0, -2), pl.Place("B", "c", far[0], far[1], 0, -3),
              pl.Place("C", "c", mid[0] + 1, mid[1], 0, -1)]
    assert [p.name for p in pl.select(places, near, 10)] == ["A", "C"]   # by rank, far one dropped
    assert [p.name for p in pl.select(places, near, 1)] == ["A"]


def test_rivers_become_points_near_route():
    route = geo.route_line([(0.0, 0.0), (0.0, 20.0)], 100)
    near = pl.near_route(route, 100)
    line = [[x / 10, 0.5] for x in range(0, 101)]          # 10° of river along 0.5°N
    fc = _fc([{"type": "Feature", "properties": {"featurecla": "River", "name": "Test River", "scalerank": 2},
               "geometry": {"type": "LineString", "coordinates": line}}])
    pts = pl.parse_rivers(fc, 5, near, step_km=75)
    assert 12 <= len(pts) <= 17 and all(p.kind == "r" and p.name == "Test River" for p in pts)


def test_segments_and_borders():
    assert pl.segments([(0, "A"), (10, "A"), (20, "B"), (30, ""), (40, "")]) == [[0, "A"], [20, "B"], [30, ""]]
    # A 20 km hop over water inside Sweden disappears; the long stretch stays.
    seq = [(0, "Sweden"), (100, ""), (120, "Sweden"), (300, ""), (500, "Latvia")]
    assert pl.segments(seq, min_km=40) == [[0, "Sweden"], [300, ""], [500, "Latvia"]]
    route = [(0.0, 0.0), (0.0, 10.0)]
    b = pl.borders(route, lambda lat, lon: "West" if lon < 5 else "East", step_km=10)
    assert b[0] == [0, "West"] and b[1][1] == "East" and abs(b[1][0] - 556) < 15


def test_time_zones_with_daylight_saving():
    route = geo.route_line([EGLL, VHHH], 100)
    winter, d_w = pl.time_zones(route, dt.datetime(2026, 12, 8, 12, tzinfo=dt.timezone.utc))
    summer, d_s = pl.time_zones(route, dt.datetime(2026, 7, 8, 12, tzinfo=dt.timezone.utc))
    assert winter[0] == [0, 0] and summer[0] == [0, 60]      # London GMT / BST
    assert d_w == 480 and d_s == 480                          # Hong Kong has no DST
    assert all(isinstance(km, int) for km, _ in winter)


def test_split_with_places():
    route = geo.route_line([EGLL, VHHH], 100)
    p = pk.build_pack("2026-12-04", "EGLL", "VHHH", route, [], 1.0)
    rows = [[f"City {i}", "c", 50000 + i, 10000 + i, 0] for i in range(600)]
    index, parts = pk.split(p, "pack", 4000, rows)
    assert index["np"] == 600 and index["nz"] == 0
    got = [r for _, part in parts for r in part.get("places", [])]
    assert got == rows
    for _, part in parts:
        assert len(pk.dumps(part).encode()) <= 4000 and part["zones"] == []
