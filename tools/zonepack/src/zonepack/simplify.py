"""Douglas–Peucker simplification of zone outlines, with tolerance in km.

Rings are projected to a local sinusoidal plane (km) around their centre
meridian, simplified there, and projected back. With ``conservative=True``
(the default) the simplified outline is pushed outwards by the tolerance plus
the coordinate rounding error. Every point of the original zone is then
inside the simplified one: simplification can make an alert come a little
early, never late.
"""
from __future__ import annotations

import math
from typing import Sequence

from shapely.geometry import Polygon
from shapely.validation import make_valid

from .geo import EARTH_RADIUS_KM, LatLon

KM_PER_DEG = math.pi * EARTH_RADIUS_KM / 180.0


class _Projection:
    def __init__(self, ring: Sequence[LatLon]):
        self.lon0 = sum(p[1] for p in ring) / len(ring)

    def fwd(self, p: LatLon) -> tuple[float, float]:
        lat, lon = p
        return ((lon - self.lon0) * math.cos(math.radians(lat)) * KM_PER_DEG, lat * KM_PER_DEG)

    def inv(self, xy: tuple[float, float]) -> LatLon:
        x, y = xy
        lat = y / KM_PER_DEG
        c = math.cos(math.radians(lat))
        return (lat, self.lon0 + (x / (c * KM_PER_DEG) if c > 1e-9 else 0.0))


def _seg_dist(p, a, b) -> float:
    ax, ay = a
    bx, by = b
    px, py = p
    dx, dy = bx - ax, by - ay
    L2 = dx * dx + dy * dy
    if L2 == 0:
        return math.hypot(px - ax, py - ay)
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / L2))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def douglas_peucker(points: Sequence[tuple[float, float]], tol: float) -> list[tuple[float, float]]:
    """Open polyline DP (planar). Keeps the first and last point. Iterative."""
    n = len(points)
    if n <= 2:
        return list(points)
    keep = [False] * n
    keep[0] = keep[-1] = True
    stack = [(0, n - 1)]
    while stack:
        i, j = stack.pop()
        best, idx = -1.0, -1
        for k in range(i + 1, j):
            d = _seg_dist(points[k], points[i], points[j])
            if d > best:
                best, idx = d, k
        if idx != -1 and best > tol:
            keep[idx] = True
            stack.append((i, idx))
            stack.append((idx, j))
    return [p for p, k in zip(points, keep) if k]


def simplify_ring_xy(ring: Sequence[tuple[float, float]], tol: float) -> list[tuple[float, float]]:
    """Closed ring DP (planar, not closed on input or output)."""
    n = len(ring)
    if n <= 3:
        return list(ring)
    # Split the ring at vertex 0 and the vertex farthest from it.
    far = max(range(n), key=lambda k: math.hypot(ring[k][0] - ring[0][0], ring[k][1] - ring[0][1]))
    a = douglas_peucker(list(ring[: far + 1]), tol)
    b = douglas_peucker(list(ring[far:]) + [ring[0]], tol)
    out = a[:-1] + b[:-1]
    if len(out) < 3:  # collapsed: keep the three most spread-out original vertices
        third = max(range(n), key=lambda k: _seg_dist(ring[k], ring[0], ring[far]))
        out = [ring[i] for i in sorted({0, far, third})]
    return out


def simplify_ring(
    ring: Sequence[LatLon],
    tol_km: float,
    conservative: bool = True,
    rounding_km: float = 0.0,
) -> list[LatLon]:
    """Simplify a (lat, lon) ring. Returns a ring that is not closed."""
    if tol_km < 0:
        raise ValueError("tol_km must be >= 0")
    proj = _Projection(ring)
    xy = [proj.fwd(p) for p in ring]
    out = simplify_ring_xy(xy, tol_km)
    if conservative:
        grow = tol_km + rounding_km
        poly = make_valid(Polygon(out))
        if grow > 0:
            poly = poly.buffer(grow, join_style="mitre", mitre_limit=3.0)
        if poly.geom_type == "MultiPolygon":  # buffering joins pieces, but be safe
            poly = max(poly.geoms, key=lambda g: g.area)
        out = list(poly.exterior.coords)[:-1]
    return [proj.inv(p) for p in out]
