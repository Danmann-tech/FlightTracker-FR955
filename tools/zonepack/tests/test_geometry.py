import json
import math

import pytest
from shapely.geometry import Point, Polygon

from zonepack import corridor as cor
from zonepack import geo
from zonepack import pack as pk
from zonepack import simplify as simp

EGLL = (51.4775, -0.4614)
VHHH = (22.3080, 113.9185)
KJFK = (40.6413, -73.7781)
RJAA = (35.7647, 140.3864)
KLAX = (33.9416, -118.4085)


# ---------- great circle ----------

def test_distance_known_pairs():
    assert geo.distance_km(EGLL, KJFK) == pytest.approx(5540, abs=15)
    assert geo.distance_km(EGLL, VHHH) == pytest.approx(9630, abs=30)
    assert geo.distance_km(EGLL, EGLL) == 0


def test_destination_round_trip():
    brg = geo.initial_bearing(EGLL, VHHH)
    d = geo.distance_km(EGLL, VHHH)
    p = geo.destination(EGLL, brg, d)
    assert geo.distance_km(p, VHHH) < 0.01


def test_great_circle_points_lie_on_circle_and_spacing():
    pts = geo.great_circle(EGLL, VHHH, step_km=100)
    assert pts[0] == pytest.approx(EGLL) and pts[-1] == pytest.approx(VHHH)
    for p in pts:
        assert abs(geo.cross_track_km(p, EGLL, VHHH)) < 0.01
    for a, b in zip(pts, pts[1:]):
        assert geo.distance_km(a, b) <= 100.0 + 1e-6
    total = sum(geo.distance_km(a, b) for a, b in zip(pts, pts[1:]))
    assert total == pytest.approx(geo.distance_km(EGLL, VHHH), rel=1e-6)


def test_great_circle_goes_north_of_rhumb_line():
    # London–Hong Kong great circle passes well north of a straight lat/lon line.
    mid = geo.interpolate(EGLL, VHHH, 0.5)
    assert mid[0] > (EGLL[0] + VHHH[0]) / 2 + 5


def test_route_with_waypoint_joins_legs():
    wp = (41.0, 29.0)
    r = geo.route_line([EGLL, wp, VHHH], step_km=200)
    assert any(geo.distance_km(p, wp) < 1e-6 for p in r)
    assert len(r) == len(set(r))


def test_unwrap_antimeridian():
    pts = geo.unwrap_lons(geo.great_circle(RJAA, KLAX, step_km=200))
    for a, b in zip(pts, pts[1:]):
        assert abs(a[1] - b[1]) < 10
    assert pts[-1][1] == pytest.approx(KLAX[1] + 360)


def test_distance_to_segment():
    a, b = (0.0, 0.0), (0.0, 10.0)
    assert geo.distance_to_segment_km((1.0, 5.0), a, b) == pytest.approx(111.2, abs=0.5)
    # Beyond the end: distance to the endpoint, not to the infinite great circle.
    assert geo.distance_to_segment_km((0.0, 12.0), a, b) == pytest.approx(222.4, abs=0.5)
    assert geo.distance_to_segment_km((0.0, -1.0), a, b) == pytest.approx(111.2, abs=0.5)


# ---------- corridor and clipping ----------

@pytest.fixture(scope="module")
def lhr_hkg():
    route = geo.route_line([EGLL, VHHH], step_km=50)
    return route, cor.corridor(route, 150)


def test_corridor_contains_points_within_half_width(lhr_hkg):
    route, c = lhr_hkg
    for i in range(5, len(route) - 5, 17):
        a, b = route[i], route[i + 1]
        brg = geo.initial_bearing(a, b)
        for side in (-90, 90):
            inside = geo.destination(a, brg + side, 140)
            outside = geo.destination(a, brg + side, 165)
            assert c.contains(Point(inside[1], inside[0])), inside
            assert not c.contains(Point(outside[1], outside[0])), outside


def _box(lat0, lon0, lat1, lon1):
    return [(lat0, lon0), (lat0, lon1), (lat1, lon1), (lat1, lon0)]


def test_clip_far_zone_is_empty(lhr_hkg):
    _, c = lhr_hkg
    assert cor.clip_ring(_box(-40, -60, -30, -50), c) == []


def test_clip_crossing_zone_stays_inside_both(lhr_hkg):
    route, c = lhr_hkg
    mid = route[len(route) // 2]
    zone = _box(mid[0] - 8, mid[1] - 3, mid[0] + 8, mid[1] + 3)
    parts = cor.clip_ring(zone, c)
    assert len(parts) == 1
    clipped = Polygon([(lon, lat) for lat, lon in parts[0]])
    zp = Polygon([(lon, lat) for lat, lon in zone])
    assert clipped.area < zp.area
    assert zp.buffer(1e-6).contains(clipped)
    assert c.buffer(1e-6).contains(clipped)
    assert clipped.contains(Point(mid[1], mid[0]))


def test_clip_zone_across_antimeridian():
    route = geo.route_line([RJAA, KLAX], step_km=50)
    c = cor.corridor(route, 150)
    # Find where the route crosses 180° and put a zone there, written in
    # ordinary ±180 longitudes (it wraps from 179 to -179).
    cross = min(route, key=lambda p: abs(abs(p[1]) - 180))
    lat = cross[0]
    zone = [(lat - 3, 178.0), (lat - 3, -178.0), (lat + 3, -178.0), (lat + 3, 178.0)]
    parts = cor.clip_ring(zone, c)
    assert len(parts) == 1
    lons = [lon for _, lon in parts[0]]
    assert max(lons) - min(lons) < 10  # one continuous piece, not split


# ---------- simplification ----------

def _circle(center, r_km, n):
    return [geo.destination(center, 360 * i / n, r_km) for i in range(n)]


def test_dp_removes_collinear_points():
    line = [(float(x), 0.0) for x in range(11)]
    assert simp.douglas_peucker(line, 0.01) == [(0.0, 0.0), (10.0, 0.0)]


def test_dp_respects_tolerance():
    pts = [(x / 10, math.sin(x / 10)) for x in range(100)]
    out = simp.douglas_peucker(pts, 0.05)
    assert len(out) < len(pts)
    for p in pts:
        assert min(simp._seg_dist(p, a, b) for a, b in zip(out, out[1:])) <= 0.05 + 1e-9


def test_simplify_ring_reduces_vertices():
    ring = _circle((30.0, 50.0), 200, 400)
    out = simp.simplify_ring(ring, 2.0, conservative=False)
    assert 10 < len(out) < 100


def test_conservative_simplification_contains_original():
    ring = _circle((30.0, 50.0), 200, 400)
    out = simp.simplify_ring(ring, 5.0, conservative=True, rounding_km=pk.ROUNDING_KM)
    poly = Polygon([(lon, lat) for lat, lon in out])
    for lat, lon in ring:
        assert poly.contains(Point(lon, lat))
    # ...and it is not much bigger than tolerance allows.
    for lat, lon in out:
        d = geo.distance_km((lat, lon), (30.0, 50.0))
        assert d < 200 + 5 * 3.5  # mitre corners can stick out up to mitre_limit × tol


def test_simplify_never_collapses_below_triangle():
    tiny = _circle((10.0, 10.0), 0.5, 20)
    out = simp.simplify_ring(tiny, 50.0, conservative=False)
    assert len(out) >= 3


# ---------- encoding and size limits ----------

def test_encode_ring_rounds_and_dedups():
    ring = [(10.00001, 20.00001), (10.00002, 20.00002), (11.0, 21.0), (12.0, 20.0), (10.0, 20.0)]
    assert pk.encode_ring(ring) == [10000, 20000, 11000, 21000, 12000, 20000]


def _zones_along(route, n, verts):
    zs = []
    for i in range(n):
        center = route[(i + 1) * len(route) // (n + 1)]
        zs.append(pk.Zone(f"Z{i}", "R", f"Zone {i}", "TEST", 0, pk.REF_GND, 24500, pk.REF_STD,
                          [_circle(center, 120, verts)]))
    return zs


def test_pack_json_shape():
    route = geo.route_line([EGLL, VHHH], step_km=100)
    zs = _zones_along(route, 2, 60)
    p = pk.build_pack("2026-12-04", "EGLL", "VHHH", route, zs, 2.0)
    s = pk.dumps(p)
    back = json.loads(s)
    assert back["v"] == 1 and back["date"] == "2026-12-04"
    assert back["route"]["o"] == "EGLL"
    assert len(back["zones"]) == 2
    z = back["zones"][0]
    assert set(z) == {"id", "t", "n", "s", "f", "fr", "c", "cr", "p"}
    assert all(isinstance(v, int) for v in z["p"]) and len(z["p"]) % 2 == 0
    assert " " not in s.replace("Zone ", "")  # compact separators


def test_fit_to_budget_meets_limit():
    route = geo.route_line([EGLL, VHHH], step_km=100)
    zs = _zones_along(route, 12, 800)
    budget = 4_000
    pack, rep = pk.fit_to_budget("2026-12-04", "EGLL", "VHHH", route, zs, budget, tol_km=0.2)
    assert rep.total_bytes <= budget
    assert len(pk.dumps(pack).encode()) == rep.total_bytes
    assert rep.largest_zone_bytes <= pk.STORAGE_VALUE_LIMIT
    assert rep.tolerance_km > 0.2  # had to simplify more than the start value
    assert "Pack size" in rep.text(budget)


def test_fit_to_budget_raises_when_impossible():
    route = geo.route_line([EGLL, VHHH], step_km=100)
    zs = _zones_along(route, 12, 800)
    with pytest.raises(pk.BudgetError):
        pk.fit_to_budget("2026-12-04", "EGLL", "VHHH", route, zs, 500, max_tol_km=5)


def test_split_into_parts_respects_size_and_order():
    route = geo.route_line([EGLL, VHHH], step_km=100)
    zs = _zones_along(route, 12, 200)
    pack, _ = pk.fit_to_budget("2026-12-04", "EGLL", "VHHH", route, zs, 60_000, tol_km=0.2, part_bytes=2500)
    index, parts = pk.split(pack, "pack", part_bytes=2500)
    assert "zones" not in index and index["nz"] == len(pack["zones"])
    assert index["parts"] == [n for n, _ in parts] and len(parts) > 1
    assert index["parts"][0] == "pack-1.json"
    for _, p in parts:
        assert len(pk.dumps(p).encode()) <= 2500
    rejoined = [z for _, p in parts for z in p["zones"]]
    assert rejoined == pack["zones"]
    assert [p["part"] for _, p in parts] == list(range(1, len(parts) + 1))


def test_split_rejects_zone_bigger_than_a_part():
    route = geo.route_line([EGLL, VHHH], step_km=100)
    pack = pk.build_pack("2026-12-04", "EGLL", "VHHH", route, _zones_along(route, 1, 800), 0.05)
    with pytest.raises(pk.BudgetError):
        pk.split(pack, "pack", part_bytes=500)


def test_fit_to_budget_keeps_each_zone_within_a_part():
    route = geo.route_line([EGLL, VHHH], step_km=100)
    zs = _zones_along(route, 2, 2000)
    pack, rep = pk.fit_to_budget("2026-12-04", "EGLL", "VHHH", route, zs, 100_000, tol_km=0.01, part_bytes=1500)
    assert rep.largest_zone_bytes <= 1500 - pk.PART_OVERHEAD
    pk.split(pack, "pack", part_bytes=1500)  # must not raise
