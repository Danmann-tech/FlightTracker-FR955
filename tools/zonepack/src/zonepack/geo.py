"""Spherical geometry on a mean-radius Earth.

Points are (lat, lon) tuples in degrees. Distances are in km.
A sphere is accurate to about 0.5 %, which is plenty for corridors that are
hundreds of km wide and alerts that are minutes ahead.
"""
from __future__ import annotations

import math
from typing import Iterable, Sequence

EARTH_RADIUS_KM = 6371.0088

LatLon = tuple[float, float]


def _vec(p: LatLon) -> tuple[float, float, float]:
    lat, lon = math.radians(p[0]), math.radians(p[1])
    c = math.cos(lat)
    return (c * math.cos(lon), c * math.sin(lon), math.sin(lat))


def _latlon(v: Sequence[float]) -> LatLon:
    x, y, z = v
    return (math.degrees(math.atan2(z, math.hypot(x, y))), math.degrees(math.atan2(y, x)))


def distance_km(a: LatLon, b: LatLon) -> float:
    """Great-circle distance (haversine)."""
    la1, la2 = math.radians(a[0]), math.radians(b[0])
    dla = la2 - la1
    dlo = math.radians(b[1] - a[1])
    h = math.sin(dla / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin(dlo / 2) ** 2
    return 2 * EARTH_RADIUS_KM * math.asin(min(1.0, math.sqrt(h)))


def initial_bearing(a: LatLon, b: LatLon) -> float:
    """True bearing from a to b in degrees [0, 360)."""
    la1, la2 = math.radians(a[0]), math.radians(b[0])
    dlo = math.radians(b[1] - a[1])
    y = math.sin(dlo) * math.cos(la2)
    x = math.cos(la1) * math.sin(la2) - math.sin(la1) * math.cos(la2) * math.cos(dlo)
    return math.degrees(math.atan2(y, x)) % 360.0


def destination(p: LatLon, bearing_deg: float, dist_km: float) -> LatLon:
    """Point reached from p after dist_km along the given initial bearing."""
    la1, lo1 = math.radians(p[0]), math.radians(p[1])
    brg = math.radians(bearing_deg)
    d = dist_km / EARTH_RADIUS_KM
    la2 = math.asin(math.sin(la1) * math.cos(d) + math.cos(la1) * math.sin(d) * math.cos(brg))
    lo2 = lo1 + math.atan2(
        math.sin(brg) * math.sin(d) * math.cos(la1),
        math.cos(d) - math.sin(la1) * math.sin(la2),
    )
    return (math.degrees(la2), (math.degrees(lo2) + 540.0) % 360.0 - 180.0)


def interpolate(a: LatLon, b: LatLon, f: float) -> LatLon:
    """Point at fraction f (0..1) along the great circle from a to b (slerp)."""
    va, vb = _vec(a), _vec(b)
    dot = max(-1.0, min(1.0, sum(x * y for x, y in zip(va, vb))))
    omega = math.acos(dot)
    if omega < 1e-12:
        return a
    s = math.sin(omega)
    wa, wb = math.sin((1 - f) * omega) / s, math.sin(f * omega) / s
    return _latlon([wa * x + wb * y for x, y in zip(va, vb)])


def great_circle(a: LatLon, b: LatLon, step_km: float = 50.0) -> list[LatLon]:
    """Points along the great circle from a to b, at most step_km apart, endpoints included."""
    if step_km <= 0:
        raise ValueError("step_km must be positive")
    d = distance_km(a, b)
    n = max(1, math.ceil(d / step_km))
    return [interpolate(a, b, i / n) for i in range(n + 1)]


def route_line(points: Sequence[LatLon], step_km: float = 50.0) -> list[LatLon]:
    """Great-circle legs through origin, waypoints and destination, densified."""
    if len(points) < 2:
        raise ValueError("a route needs at least two points")
    out: list[LatLon] = []
    for a, b in zip(points, points[1:]):
        leg = great_circle(a, b, step_km)
        out.extend(leg if not out else leg[1:])
    return out


def unwrap_lons(points: Iterable[LatLon]) -> list[LatLon]:
    """Make longitudes continuous (no 360° jumps), so lines that cross the
    antimeridian stay in one piece. Results can lie outside [-180, 180]."""
    out: list[LatLon] = []
    prev = None
    for lat, lon in points:
        if prev is not None:
            lon = near_lon(lon, prev)
        out.append((lat, lon))
        prev = lon
    return out


def near_lon(lon: float, ref: float) -> float:
    """lon shifted by a multiple of 360° to lie within 180° of ref."""
    return lon - 360.0 * round((lon - ref) / 360.0)


def cross_track_km(p: LatLon, a: LatLon, b: LatLon) -> float:
    """Signed distance of p from the great circle through a and b (positive = right)."""
    d13 = distance_km(a, p) / EARTH_RADIUS_KM
    t13 = math.radians(initial_bearing(a, p))
    t12 = math.radians(initial_bearing(a, b))
    return math.asin(max(-1.0, min(1.0, math.sin(d13) * math.sin(t13 - t12)))) * EARTH_RADIUS_KM


def distance_to_segment_km(p: LatLon, a: LatLon, b: LatLon) -> float:
    """Shortest distance from p to the great-circle arc a–b."""
    dab = distance_km(a, b)
    if dab < 1e-9:
        return distance_km(p, a)
    xt = cross_track_km(p, a, b)
    d13 = distance_km(a, p) / EARTH_RADIUS_KM
    cos_xt = math.cos(xt / EARTH_RADIUS_KM)
    along = math.acos(max(-1.0, min(1.0, math.cos(d13) / cos_xt))) * EARTH_RADIUS_KM if cos_xt else 0.0
    # Point is "behind" a if the bearing difference is more than 90°.
    if abs(((initial_bearing(a, p) - initial_bearing(a, b)) + 180) % 360 - 180) > 90:
        along = -along
    if 0 <= along <= dab:
        return abs(xt)
    return min(distance_km(p, a), distance_km(p, b))


def distance_to_route_km(p: LatLon, route: Sequence[LatLon]) -> float:
    return min(distance_to_segment_km(p, a, b) for a, b in zip(route, route[1:]))
