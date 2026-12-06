"""Cities, landmarks, countries and time zones along the route.

Sources:
* Natural Earth (public domain, https://www.naturalearthdata.com): populated
  places, mountains, geography points and regions, lakes, rivers, countries.
* timezonefinder (MIT) with timezone-boundary-builder data (ODbL,
  © OpenStreetMap contributors), plus Python's zoneinfo for the UTC offset on
  the flight date (so daylight-saving time is right).

Pack fields (see pack.py for the rest):
  places (in parts): [[name, kind, latM, lonM, extra], ...]
      kind: "c" city, "C" capital, "m" mountain (extra = elevation m),
            "r" river, "l" lake, "i" island, "k" cape, "w" waterfall,
            "g" range/desert/plateau/other region; extra 0 when unused.
  border (index): [[km, "Country"], ...]  country from km along the route ("" = water)
  tz (index):     [[km, offset minutes], ...]
  dtz (index):    destination UTC offset in minutes on the flight date
"""
from __future__ import annotations

import datetime as dt
import json
import unicodedata
from dataclasses import dataclass
from typing import Callable, Iterable, Sequence

from . import geo
from .geo import LatLon

NE_BASE = "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/"
NE_FILES = {
    "cities": "ne_10m_populated_places_simple",
    "peaks": "ne_10m_geography_regions_elevation_points",
    "points": "ne_10m_geography_regions_points",
    "regions": "ne_10m_geography_regions_polys",
    "lakes": "ne_10m_lakes",
    "rivers": "ne_10m_rivers_lake_centerlines",
    "countries": "ne_10m_admin_0_countries",
}
ATTRIBUTION_NE = "Places and countries: Natural Earth, public domain"
ATTRIBUTION_TZ = "Time zones: timezone-boundary-builder, ODbL, (c) OpenStreetMap contributors"

CITY_MIN_POP = 250_000
NAME_MAX = 16
ABBREVIATIONS = [(" Mountains", " Mtns"), (" Mountain", " Mtn"), (" Reservoir", " Res."),
                 (" Peninsula", " Pen."), ("Mount ", "Mt "), (" River", " R."), (" Islands", " Is."),
                 (" Island", " I.")]
RIVER_STEP_KM = 75.0


@dataclass
class Place:
    name: str
    kind: str
    lat: float
    lon: float
    extra: int = 0
    rank: float = 0.0   # lower = more important (for trimming)


def watch_name(name: str | None, fallback: str | None = None) -> str:
    """A name the watch fonts can draw: Latin-1 only, at most NAME_MAX chars."""
    s = (name or fallback or "").strip()
    if any(ord(ch) > 255 for ch in s):
        if fallback and all(ord(ch) <= 255 for ch in fallback):
            s = fallback.strip()
        else:
            s = "".join(ch for ch in unicodedata.normalize("NFKD", s) if ord(ch) <= 255 and not unicodedata.combining(ch))
    s = " ".join(s.split())
    for long, short in ABBREVIATIONS:
        if len(s) <= NAME_MAX:
            break
        s = s.replace(long, short)
    if len(s) > NAME_MAX:
        s = s[: NAME_MAX - 1].rstrip() + "."
    return s


def _prop(p: dict, key: str):
    """Natural Earth files differ in key case."""
    if key in p:
        return p[key]
    up = key.upper()
    return p.get(up)


# ---------------------------------------------------------------- parsing

def parse_cities(geojson: bytes, min_pop: int = CITY_MIN_POP) -> list[Place]:
    out = []
    for f in json.loads(geojson)["features"]:
        p = f["properties"]
        cla = str(_prop(p, "featurecla") or "")
        capital = cla.startswith("Admin-0 capital")
        pop = int(_prop(p, "pop_max") or 0)
        if not capital and pop < min_pop:
            continue
        lon, lat = f["geometry"]["coordinates"][:2]
        out.append(Place(watch_name(_prop(p, "name"), _prop(p, "nameascii")), "C" if capital else "c",
                         float(lat), float(lon), 0, -pop))
    return out


def parse_points(geojson: bytes, max_rank: int) -> list[Place]:
    kinds = {"mountain": "m", "spot elevation": "m", "island": "i", "island group": "i",
             "cape": "k", "waterfall": "w", "plateau": "g", "plain": "g", "pass": "m"}
    out = []
    for f in json.loads(geojson)["features"]:
        p = f["properties"]
        kind = kinds.get(str(_prop(p, "featurecla") or "").lower())
        rank = _prop(p, "scalerank")
        if not kind or rank is None or float(rank) > max_rank:
            continue
        name = watch_name(_prop(p, "name_en") or _prop(p, "name"))
        if not name:
            continue
        lon, lat = f["geometry"]["coordinates"][:2]
        out.append(Place(name, kind, float(lat), float(lon), int(_prop(p, "elevation") or 0), float(rank)))
    return out


def _label_point(geom: dict) -> tuple[float, float]:
    from shapely.geometry import shape
    g = shape(geom)
    pt = g.representative_point()
    return pt.y, pt.x


def parse_regions(geojson: bytes, max_rank: int) -> list[Place]:
    kinds = {"range/mtn": "g", "desert": "g", "plateau": "g", "delta": "g", "basin": "g",
             "island": "i", "island group": "i", "peninsula": "k", "pen/cape": "k", "valley": "g"}
    out = []
    for f in json.loads(geojson)["features"]:
        p = f["properties"]
        kind = kinds.get(str(_prop(p, "featurecla") or "").lower())
        rank = _prop(p, "scalerank")
        if not kind or rank is None or float(rank) > max_rank or not f.get("geometry"):
            continue
        name = watch_name(_prop(p, "name_en") or _prop(p, "name"))
        if not name:
            continue
        lat, lon = _label_point(f["geometry"])
        out.append(Place(name, kind, lat, lon, 0, float(rank)))
    return out


def parse_lakes(geojson: bytes, max_rank: int) -> list[Place]:
    out = []
    for f in json.loads(geojson)["features"]:
        p = f["properties"]
        rank = _prop(p, "scalerank")
        if rank is None or float(rank) > max_rank or not f.get("geometry"):
            continue
        name = watch_name(_prop(p, "name_en") or _prop(p, "name"))
        if not name:
            continue
        lat, lon = _label_point(f["geometry"])
        out.append(Place(name, "l", lat, lon, 0, float(rank)))
    return out


def parse_rivers(geojson: bytes, max_rank: int, near: Callable[[LatLon], bool],
                 step_km: float = RIVER_STEP_KM) -> list[Place]:
    """Rivers become points every step_km along their course (only near the route);
    the watch shows the nearest point of each river by name."""
    out = []
    for f in json.loads(geojson)["features"]:
        p = f["properties"]
        rank = _prop(p, "scalerank")
        if str(_prop(p, "featurecla") or "") != "River" or rank is None or float(rank) > max_rank:
            continue
        name = watch_name(_prop(p, "name_en") or _prop(p, "name"))
        if not name:
            continue
        g = f["geometry"]
        lines = [g["coordinates"]] if g["type"] == "LineString" else g["coordinates"]
        for line in lines:
            acc = step_km
            prev = None
            for lon, lat, *_ in line:
                pt = (float(lat), float(lon))
                if prev is not None:
                    acc += geo.distance_km(prev, pt)
                if acc >= step_km and near(pt):
                    out.append(Place(name, "r", pt[0], pt[1], 0, float(rank)))
                    acc = 0.0
                prev = pt
    return out


# ---------------------------------------------------------------- selection

def near_route(route: Sequence[LatLon], max_km: float) -> Callable[[LatLon], bool]:
    """Fast test 'within max_km of the route' (bounding-box prefilter, then exact)."""
    pts = geo.unwrap_lons(route)
    lats = [p[0] for p in pts]
    pad_lat = max_km / 111.0 + 0.5
    lat_lo, lat_hi = min(lats) - pad_lat, max(lats) + pad_lat

    def test(p: LatLon) -> bool:
        if not (lat_lo <= p[0] <= lat_hi):
            return False
        return geo.distance_to_route_km(p, route) <= max_km
    return test


def select(places: Iterable[Place], near: Callable[[LatLon], bool], limit: int) -> list[Place]:
    chosen = [p for p in places if near((p.lat, p.lon))]
    chosen.sort(key=lambda p: p.rank)
    return chosen[:limit]


def encode(places: Sequence[Place]) -> list[list]:
    return [[p.name, p.kind, round(p.lat * 1000), round(p.lon * 1000), p.extra] for p in places]


# ---------------------------------------------------------------- along the route

def route_km(route: Sequence[LatLon]) -> list[float]:
    """Cumulative km at each route point."""
    out = [0.0]
    for a, b in zip(route, route[1:]):
        out.append(out[-1] + geo.distance_km(a, b))
    return out


def samples_along(route: Sequence[LatLon], step_km: float) -> list[tuple[float, LatLon]]:
    cum = route_km(route)
    out = []
    for i, (a, b) in enumerate(zip(route, route[1:])):
        seg = cum[i + 1] - cum[i]
        n = max(1, int(seg // step_km))
        for k in range(n):
            out.append((cum[i] + seg * k / n, geo.interpolate(a, b, k / n)))
    out.append((cum[-1], route[-1]))
    return out


def segments(values: Iterable[tuple[float, object]], min_km: float = 0.0) -> list[list]:
    """[(km, v), ...] → [[km, v], ...] keeping only the points where v changes.
    Stretches shorter than min_km (a fjord, a short hop over water) are merged
    into the one before them."""
    raw: list[list] = []
    for km, v in values:
        if not raw or raw[-1][1] != v:
            raw.append([round(km), v])
    if min_km <= 0 or len(raw) < 3:
        return raw
    out: list[list] = [raw[0]]
    for i in range(1, len(raw)):
        nxt = raw[i + 1][0] if i + 1 < len(raw) else None
        short = nxt is not None and nxt - raw[i][0] < min_km
        if short:
            continue                      # absorbed by the previous stretch
        if raw[i][1] == out[-1][1]:
            continue                      # same as before after dropping a short one
        out.append(raw[i])
    return out


def countries_index(geojson: bytes):
    """Returns lookup(lat, lon) → country name ("" over water)."""
    from shapely.geometry import Point, shape
    from shapely.strtree import STRtree
    feats = json.loads(geojson)["features"]
    geoms, names = [], []
    for f in feats:
        p = f["properties"]
        geoms.append(shape(f["geometry"]))
        names.append(watch_name(_prop(p, "NAME") or _prop(p, "ADMIN")))
    tree = STRtree(geoms)

    def lookup(lat: float, lon: float) -> str:
        pt = Point(lon, lat)
        for i in tree.query(pt):
            if geoms[i].covers(pt):
                return names[i]
        return ""
    return lookup


def borders(route: Sequence[LatLon], lookup: Callable[[float, float], str], step_km: float = 10.0,
            min_km: float = 40.0) -> list[list]:
    return segments(((km, lookup(p[0], geo.near_lon(p[1], 0.0))) for km, p in samples_along(route, step_km)), min_km)


def tz_offset_minutes(tzname: str, when: dt.datetime) -> int:
    from zoneinfo import ZoneInfo
    off = when.astimezone(ZoneInfo(tzname)).utcoffset()
    return int(off.total_seconds() // 60) if off is not None else 0


def time_zones(route: Sequence[LatLon], when: dt.datetime, step_km: float = 25.0) -> tuple[list[list], int]:
    """Offsets along the route on the flight date, and the destination's offset."""
    from timezonefinder import TimezoneFinder
    tf = TimezoneFinder()

    def off(p: LatLon) -> int:
        name = tf.timezone_at(lat=p[0], lng=geo.near_lon(p[1], 0.0))
        return tz_offset_minutes(name, when) if name else round(geo.near_lon(p[1], 0.0) / 15) * 60

    segs = segments(((km, off(p)) for km, p in samples_along(route, step_km)), 40.0)
    return segs, off(route[-1])
