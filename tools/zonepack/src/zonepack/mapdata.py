"""Offline base map for the iPhone companion app's live map.

There is no internet in flight, so the phone downloads a small vector map of
the route corridor together with the pack. It is drawn from the same Natural
Earth files as the places (public domain): land (country polygons, which also
give the coastline and national borders), lakes, rivers and, if available,
state/province borders.

map.json:
  {"v": 1, "bbox": [south, west, north, east],
   "land":   [[lat, lon, lat, lon, ...], ...]   outer rings, not closed
   "lakes":  [[...], ...]                       outer rings
   "rivers": [[...], ...]                       lines
   "states": [[...], ...]}                      lines
Coordinates are integers in 1/1000 degree; longitudes are unwrapped along the
route like the pack's route, so a route over the antimeridian stays continuous.
"""
from __future__ import annotations

import json
from typing import Callable, Iterable, Sequence

from . import geo
from .geo import LatLon

SCALE = 1000
STATES_FILE = "ne_10m_admin_1_states_provinces_lines"


def corridor_geometry(route: Sequence[LatLon], half_width_km: float):
    """Buffer around the route in unwrapped (lon, lat) degrees, widened with latitude."""
    from shapely.geometry import LineString, Point
    from shapely.ops import unary_union
    import math
    pts = geo.unwrap_lons(geo.route_line(route, 50.0))
    if len(pts) < 2:
        return Point(pts[0][1], pts[0][0]).buffer(half_width_km / 111.0)
    parts = []
    for a, b in zip(pts, pts[1:]):
        lat = (a[0] + b[0]) / 2
        k = 1.0 / max(0.2, math.cos(math.radians(lat)))
        seg = LineString([(a[1], a[0]), (b[1], b[0])])
        parts.append(seg.buffer(half_width_km / 111.0 * k, quad_segs=4))
    return unary_union(parts)


def _shifted(corr, off: float):
    from shapely.affinity import translate
    from shapely.geometry import box
    c = translate(corr, xoff=-off).intersection(box(-180, -90, 180, 90))
    return None if c.is_empty else c


def _encode_line(coords: Iterable, off: float) -> list[int]:
    out: list[int] = []
    for x, y, *_ in coords:
        out += [round(y * SCALE), round((x + off) * SCALE)]
    return out


def _collect(geom, off: float, polygons: bool) -> list[list[int]]:
    """Encode the parts of a clipped geometry: polygon exterior rings or lines."""
    out = []
    gtype = geom.geom_type
    if gtype in ("GeometryCollection", "MultiPolygon", "MultiLineString"):
        for g in geom.geoms:
            out += _collect(g, off, polygons)
    elif polygons and gtype == "Polygon":
        ring = list(geom.exterior.coords)[:-1]
        if len(ring) >= 3:
            out.append(_encode_line(ring, off))
    elif not polygons and gtype == "LineString":
        if len(geom.coords) >= 2:
            out.append(_encode_line(geom.coords, off))
    return out


def clip_layer(features: Iterable[dict], corr, tol_deg: float, polygons: bool,
               keep: Callable[[dict], bool] = lambda p: True) -> list[list[int]]:
    """Clip GeoJSON features to the corridor (handling the antimeridian) and simplify."""
    from shapely.geometry import shape
    from shapely.strtree import STRtree
    geoms = []
    for f in features:
        if not f.get("geometry") or not keep(f.get("properties") or {}):
            continue
        try:
            g = shape(f["geometry"])
        except (ValueError, TypeError):
            continue
        if not g.is_valid:
            g = g.buffer(0) if polygons else g
        geoms.append(g)
    if not geoms:
        return []
    tree = STRtree(geoms)
    out: list[list[int]] = []
    for off in (-360.0, 0.0, 360.0):
        c = _shifted(corr, off)
        if c is None:
            continue
        for i in tree.query(c):
            g = geoms[i].intersection(c)
            if g.is_empty:
                continue
            g = g.simplify(tol_deg, preserve_topology=polygons)
            if not g.is_empty:
                out += _collect(g, off, polygons)
    return out


def _rank_ok(max_rank: float) -> Callable[[dict], bool]:
    def keep(p: dict) -> bool:
        r = p.get("scalerank", p.get("SCALERANK"))
        try:
            return r is None or float(r) <= max_rank
        except (TypeError, ValueError):
            return True
    return keep


def build_map(route: Sequence[LatLon], half_width_km: float, load: Callable[[str], bytes | None],
              tol_deg: float = 0.01) -> dict:
    """load(name) returns a Natural Earth GeoJSON file's bytes, or None if unavailable."""
    corr = corridor_geometry(route, half_width_km)

    def feats(name: str) -> list[dict]:
        data = load(name)
        return json.loads(data)["features"] if data else []

    minx, miny, maxx, maxy = corr.bounds
    m = {
        "v": 1,
        "bbox": [round(miny * SCALE), round(minx * SCALE), round(maxy * SCALE), round(maxx * SCALE)],
        "land": clip_layer(feats("countries"), corr, tol_deg, True),
        "lakes": clip_layer(feats("lakes"), corr, tol_deg, True, _rank_ok(6)),
        "rivers": clip_layer(feats("rivers"), corr, tol_deg, False, _rank_ok(6)),
        "states": clip_layer(feats("states"), corr, tol_deg, False),
    }
    return m


def dumps(m: dict) -> str:
    return json.dumps(m, separators=(",", ":"))
