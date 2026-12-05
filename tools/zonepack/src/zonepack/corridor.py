"""Route corridor and clipping of zone polygons to it.

Shapely works in a planar (x = longitude, y = latitude) frame. To keep routes
that cross the antimeridian in one piece, the frame uses *unwrapped*
longitudes: the route's longitudes are made continuous, and every zone polygon
is shifted by a multiple of 360° to line up with the route before clipping.
The pack therefore may contain longitudes outside [-180, 180]; the watch
unwraps its own position the same way (see docs/pack-format.md).

Not supported: routes that pass within ~300 km of a pole (the lat/lon frame
breaks down there).
"""
from __future__ import annotations

from typing import Sequence

from shapely.geometry import MultiPolygon, Polygon
from shapely.ops import unary_union
from shapely.validation import make_valid

from . import geo
from .geo import LatLon

DISC_SEGMENTS = 16


def _disc(center: LatLon, radius_km: float, ref_lon: float) -> list[tuple[float, float]]:
    pts = []
    for i in range(DISC_SEGMENTS):
        lat, lon = geo.destination(center, 360.0 * i / DISC_SEGMENTS, radius_km)
        pts.append((geo.near_lon(lon, ref_lon), lat))
    return pts


def corridor(route: Sequence[LatLon], half_width_km: float) -> Polygon | MultiPolygon:
    """Area within half_width_km of the (densified) route, in the unwrapped frame.

    Built as the union of one quadrilateral per route segment plus a disc at
    every route point, so that turns at waypoints are covered.
    """
    if half_width_km <= 0:
        raise ValueError("half_width_km must be positive")
    pts = geo.unwrap_lons(route)
    parts = []
    for (a, b) in zip(pts, pts[1:]):
        brg = geo.initial_bearing(a, b)
        brg_back = geo.initial_bearing(b, a)
        corners = []
        for p, left, right in ((a, brg - 90, brg + 90), (b, brg_back + 90, brg_back - 90)):
            for side in (left, right):
                lat, lon = geo.destination(p, side, half_width_km)
                corners.append((geo.near_lon(lon, p[1]), lat))
        # a-left, a-right, b-right(from a's point of view), b-left
        quad = Polygon([corners[0], corners[1], corners[3], corners[2]])
        parts.append(make_valid(quad))
    for p in pts:
        parts.append(Polygon(_disc(p, half_width_km, p[1])))
    return unary_union(parts)


def ring_to_frame(ring: Sequence[LatLon], ref_lon: float) -> list[tuple[float, float]]:
    """(lat, lon) ring → unwrapped (x, y) ring, shifted to lie near ref_lon."""
    unwrapped = geo.unwrap_lons(ring)
    mean_lon = sum(lon for _, lon in unwrapped) / len(unwrapped)
    shift = geo.near_lon(mean_lon, ref_lon) - mean_lon
    return [(lon + shift, lat) for lat, lon in unwrapped]


def clip_ring(ring: Sequence[LatLon], corr: Polygon | MultiPolygon) -> list[list[LatLon]]:
    """Clip a zone outline to the corridor.

    Returns zero or more outer rings as (lat, lon) lists in the unwrapped frame
    (not closed: the last point is not a repeat of the first). Holes in the
    result are dropped, which can only make a zone bigger, never smaller.
    """
    if len(ring) < 3:
        return []
    minx, _, maxx, _ = corr.bounds
    ref = (minx + maxx) / 2
    base = ring_to_frame(ring, ref)
    out: list[list[LatLon]] = []
    # A very wide corridor or zone can line up with more than one 360° copy.
    for k in (-1, 0, 1):
        poly = make_valid(Polygon([(x + 360.0 * k, y) for x, y in base]))
        inter = poly.intersection(corr)
        for g in getattr(inter, "geoms", [inter]):
            if isinstance(g, Polygon) and not g.is_empty and g.area > 0:
                coords = list(g.exterior.coords)[:-1]
                out.append([(y, x) for x, y in coords])
            elif isinstance(g, MultiPolygon):
                for gg in g.geoms:
                    coords = list(gg.exterior.coords)[:-1]
                    out.append([(y, x) for x, y in coords])
    return out
