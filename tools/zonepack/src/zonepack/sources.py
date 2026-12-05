"""External data: FIR polygons (VATSpy), airspaces (OpenAIP), airports (OurAirports).

Downloads are cached under the cache directory (default ``.cache/`` next to
the working directory) and reused for ``max_age_days``. Parsing is separate
from fetching, so tests run offline on small fixtures.

Licences and attribution:
* VATSpy data project, Boundaries.geojson: CC BY-SA 4.0
  https://github.com/vatsimnetwork/vatspy-data-project
* OpenAIP: CC BY-NC 4.0, attribution link to https://www.openaip.net required
* OurAirports: public domain, https://ourairports.com/data/
"""
from __future__ import annotations

import csv
import io
import json
import os
import time
from pathlib import Path
from typing import Callable, Iterable

from .geo import LatLon
from .pack import REF_GND, REF_MSL, REF_STD, UNLIMITED_FT, Zone

VATSPY_URL = "https://raw.githubusercontent.com/vatsimnetwork/vatspy-data-project/master/Boundaries.geojson"
OURAIRPORTS_URL = "https://davidmegginson.github.io/ourairports-data/airports.csv"
OPENAIP_URL = "https://api.core.openaip.net/api/airspaces"

ATTRIBUTION = {
    "vatspy": "FIR boundaries: VATSpy data project, CC BY-SA 4.0",
    "openaip": "Airspaces: OpenAIP (openaip.net), CC BY-NC 4.0",
    "ourairports": "Airports: OurAirports, public domain",
}

# OpenAIP airspace type codes we keep, and the pack's letter for each.
OPENAIP_TYPES = {1: "R", 2: "D", 3: "P"}
OPENAIP_UNIT_M, OPENAIP_UNIT_FT, OPENAIP_UNIT_FL = 0, 1, 6
FT_PER_M = 3.28084


class SourceError(RuntimeError):
    pass


# ---------------------------------------------------------------- fetching

Fetcher = Callable[[str, dict, dict], bytes]


def http_get(url: str, params: dict | None = None, headers: dict | None = None,
             retries: int = 4) -> bytes:
    import requests

    for attempt in range(retries):
        r = requests.get(url, params=params, headers=headers, timeout=60)
        if r.status_code == 429 and attempt < retries - 1:  # rate limited
            time.sleep(float(r.headers.get("Retry-After", 2 ** attempt * 5)))
            continue
        if r.status_code in (401, 403):
            raise SourceError(f"{url}: access refused ({r.status_code}). Check the API key.")
        r.raise_for_status()
        return r.content
    raise SourceError(f"{url}: still rate limited after {retries} tries")


class Cache:
    def __init__(self, root: str | Path = ".cache", max_age_days: float = 7.0, refresh: bool = False):
        self.root = Path(root)
        self.max_age = max_age_days * 86400
        self.refresh = refresh

    def get(self, name: str, produce: Callable[[], bytes]) -> bytes:
        p = self.root / name
        if p.exists() and not self.refresh and time.time() - p.stat().st_mtime < self.max_age:
            return p.read_bytes()
        data = produce()
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(data)
        return data


# ---------------------------------------------------------------- airports

def parse_airports(csv_bytes: bytes, idents: Iterable[str]) -> dict[str, LatLon]:
    want = {i.upper() for i in idents}
    found: dict[str, LatLon] = {}
    for row in csv.DictReader(io.StringIO(csv_bytes.decode("utf-8"))):
        for key in ("icao_code", "ident", "gps_code"):
            code = (row.get(key) or "").upper()
            if code in want and code not in found:
                found[code] = (float(row["latitude_deg"]), float(row["longitude_deg"]))
    return found


def airports(idents: Iterable[str], cache: Cache, fetch=http_get) -> dict[str, LatLon]:
    idents = list(idents)
    data = cache.get("ourairports-airports.csv", lambda: fetch(OURAIRPORTS_URL))
    found = parse_airports(data, idents)
    missing = [i for i in idents if i.upper() not in found]
    if missing:
        raise SourceError(f"airport(s) not found in OurAirports: {', '.join(missing)}")
    return found


# ---------------------------------------------------------------- FIRs (VATSpy)

def _rings_from_geometry(geom: dict) -> list[list[LatLon]]:
    t, c = geom["type"], geom["coordinates"]
    polys = [c] if t == "Polygon" else c if t == "MultiPolygon" else []
    # Exterior rings only, GeoJSON [lon, lat] → (lat, lon), drop the closing repeat.
    rings = []
    for poly in polys:
        ext = poly[0]
        pts = [(float(lat), float(lon)) for lon, lat, *_ in ext]
        if len(pts) > 1 and pts[0] == pts[-1]:
            pts = pts[:-1]
        if len(pts) >= 3:
            rings.append(pts)
    return rings


def parse_firs(geojson_bytes: bytes) -> dict[str, list[list[LatLon]]]:
    """FIR id → outer rings. Features with the same exact id are merged.
    Sub-sectors (ids like 'ORBB-N') are kept under their own ids."""
    d = json.loads(geojson_bytes)
    out: dict[str, list[list[LatLon]]] = {}
    for f in d.get("features", []):
        fid = str(f.get("properties", {}).get("id", "")).upper()
        if fid:
            out.setdefault(fid, []).extend(_rings_from_geometry(f["geometry"]))
    return out


def lookup_fir(firs: dict[str, list[list[LatLon]]], fir_id: str) -> tuple[list[list[LatLon]], str]:
    """Rings for a FIR. Falls back to the union of its sub-sectors (ID-*) if the
    plain id is missing. Returns (rings, note); rings is empty if not found."""
    fid = fir_id.upper()
    if fid in firs:
        return firs[fid], ""
    subs = sorted(k for k in firs if k.startswith(fid + "-"))
    if subs:
        rings = [r for k in subs for r in firs[k]]
        return rings, f"{fid}: no whole-FIR outline, used sub-sectors {', '.join(subs)}"
    return [], f"{fid}: not found in the FIR data"


def load_firs(cache: Cache, path: str | None = None, fetch=http_get) -> dict[str, list[list[LatLon]]]:
    if path:
        return parse_firs(Path(path).read_bytes())
    return parse_firs(cache.get("vatspy-Boundaries.geojson", lambda: fetch(VATSPY_URL)))


# ---------------------------------------------------------------- OpenAIP

def _limit_ft(lim: dict | None, *, is_floor: bool) -> tuple[int, int]:
    if not lim:
        return (0, REF_GND) if is_floor else (UNLIMITED_FT, REF_STD)
    value, unit = float(lim.get("value", 0)), int(lim.get("unit", OPENAIP_UNIT_FT))
    ref = {0: REF_GND, 1: REF_MSL, 2: REF_STD}.get(int(lim.get("referenceDatum", 1)), REF_MSL)
    if unit == OPENAIP_UNIT_FL:
        return int(round(value * 100)), REF_STD
    ft = value * FT_PER_M if unit == OPENAIP_UNIT_M else value
    return int(round(ft)), ref


def parse_openaip_items(items: Iterable[dict]) -> list[Zone]:
    zones = []
    for it in items:
        t = OPENAIP_TYPES.get(int(it.get("type", -1)))
        geom = it.get("geometry")
        if not t or not geom:
            continue
        rings = _rings_from_geometry(geom)
        if not rings:
            continue
        f, fr = _limit_ft(it.get("lowerLimit"), is_floor=True)
        c, cr = _limit_ft(it.get("upperLimit"), is_floor=False)
        oid = str(it.get("_id") or it.get("id") or it.get("name"))
        zones.append(Zone(
            id="OA-" + oid[-8:], type=t, name=str(it.get("name", ""))[:32],
            source="OpenAIP", floor_ft=f, floor_ref=fr, ceiling_ft=c, ceiling_ref=cr,
            rings=rings,
        ))
    return zones


def fetch_openaip(cache: Cache, api_key: str | None = None, countries: Iterable[str] = (),
                  fetch=http_get, page_size: int = 1000, pause_s: float = 0.5) -> list[Zone]:
    """Restricted, danger and prohibited areas. Without countries, fetches the
    whole world once and caches it (the API has no bounding-box filter)."""
    key = api_key or os.environ.get("OPENAIP_API_KEY")
    if not key:
        raise SourceError("OpenAIP needs an API key: set OPENAIP_API_KEY (or use --no-openaip)")
    countries = [c.upper() for c in countries] or [None]
    items: list[dict] = []
    for country in countries:
        name = f"openaip-airspaces-{country or 'ALL'}.json"

        def produce(country=country) -> bytes:
            got, page = [], 1
            while True:
                params = {"type": list(OPENAIP_TYPES), "limit": page_size, "page": page}
                if country:
                    params["country"] = country
                body = json.loads(fetch(OPENAIP_URL, params, {"x-openaip-api-key": key}))
                batch = body.get("items", body.get("data", []))
                got.extend(batch)
                total = int(body.get("totalPages", page))
                if page >= total or not batch:
                    return json.dumps(got).encode()
                page += 1
                time.sleep(pause_s)

        items.extend(json.loads(cache.get(name, produce)))
    return parse_openaip_items(items)
