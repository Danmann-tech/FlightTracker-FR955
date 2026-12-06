"""Zone model, compact JSON encoding and the size budget.

Pack format v1 (all coordinates are integers in 1/1000 degree, flat
[lat, lon, lat, lon, ...], rings not closed, longitudes unwrapped along the
route and therefore possibly outside ±180000):

{
  "v": 1,
  "date": "2026-12-04",                 data date shown on the watch
  "route": {"o": "EGLL", "d": "VHHH", "p": [...]},
  "zones": [
    {"id": "CZIB-XXXX", "t": "C", "n": "FIR XXXX", "s": "EASA",
     "f": 0, "fr": 0, "c": 99999, "cr": 0, "p": [...]}
  ]
}

t: C = conflict-zone advisory, R = restricted, P = prohibited, D = danger.
f/c: floor/ceiling in feet; fr/cr: reference 0 = GND, 1 = MSL, 2 = STD (flight level).
A zone clipped into several pieces appears once per piece with the same id.

Published form (what the watch downloads): the watch rejects responses above
roughly 15 KB (measured in the simulator: 14.5 KB worked, 18.6 KB gave -402),
so the pack is split into an index file and parts of at most PART_BYTES:

  pack.json    {"v": 1, "date": ..., "built": ..., "src": [...], "route": {...},
                "nz": <zone entries>, "parts": ["pack-1.json", "pack-2.json"]}
  pack-1.json  {"v": 1, "part": 1, "zones": [...]}

Part names are relative to the index URL.
"""
from __future__ import annotations

import json
import math
from dataclasses import dataclass, field
from typing import Sequence

from . import simplify as simp
from .geo import EARTH_RADIUS_KM, LatLon, unwrap_lons

SCALE = 1000  # 1/1000 degree ≈ 111 m in latitude
ROUNDING_KM = 0.5 / SCALE * math.pi * EARTH_RADIUS_KM / 180.0 * math.sqrt(2)
STORAGE_VALUE_LIMIT = 32 * 1024  # Application.Storage limit per value on the watch
PART_BYTES = 8000                # max size of one downloaded part (about half the measured limit)

REF_GND, REF_MSL, REF_STD = 0, 1, 2
UNLIMITED_FT = 99999


@dataclass
class Zone:
    id: str
    type: str  # C, R, P, D
    name: str
    source: str
    floor_ft: int
    floor_ref: int
    ceiling_ft: int
    ceiling_ref: int
    rings: list[list[LatLon]] = field(default_factory=list)


def encode_ring(ring: Sequence[LatLon]) -> list[int]:
    flat: list[int] = []
    last = None
    for lat, lon in ring:
        q = (round(lat * SCALE), round(lon * SCALE))
        if q != last:
            flat.extend(q)
            last = q
    if len(flat) >= 4 and flat[:2] == flat[-2:]:
        flat = flat[:-2]
    return flat


def zone_entries(z: Zone, tol_km: float, conservative: bool) -> list[dict]:
    out = []
    for ring in z.rings:
        r = simp.simplify_ring(ring, tol_km, conservative=conservative, rounding_km=ROUNDING_KM)
        p = encode_ring(r)
        if len(p) < 6:
            continue
        out.append({
            "id": z.id, "t": z.type, "n": z.name, "s": z.source,
            "f": z.floor_ft, "fr": z.floor_ref, "c": z.ceiling_ft, "cr": z.ceiling_ref,
            "p": p,
        })
    return out


def dumps(obj) -> str:
    return json.dumps(obj, separators=(",", ":"), ensure_ascii=False)


def build_pack(
    data_date: str,
    origin: str,
    dest: str,
    route: Sequence[LatLon],
    zones: Sequence[Zone],
    tol_km: float,
    conservative: bool = True,
) -> dict:
    # The route is stored as given (densify it to ~100 km first); it is only
    # used for drawing and as the frame for unwrapping longitudes on the watch.
    route_ll = unwrap_lons(route)
    entries = []
    for z in zones:
        entries.extend(zone_entries(z, tol_km, conservative))
    return {
        "v": 1,
        "date": data_date,
        "route": {"o": origin, "d": dest, "p": encode_ring(route_ll)},
        "zones": entries,
    }


@dataclass
class SizeReport:
    total_bytes: int
    tolerance_km: float
    zone_count: int
    vertex_count: int
    largest_zone_bytes: int
    per_zone: list[tuple[str, int, int]]  # (id, vertices, bytes)

    def text(self, budget: int) -> str:
        lines = [
            f"Pack size: {self.total_bytes:,} bytes (budget {budget:,})",
            f"Tolerance: {self.tolerance_km:g} km",
            f"Zones: {self.zone_count}, vertices: {self.vertex_count}",
            f"Largest zone entry: {self.largest_zone_bytes:,} bytes (watch limit per stored value {STORAGE_VALUE_LIMIT:,})",
            "",
            f"{'zone':<24}{'vertices':>10}{'bytes':>10}",
        ]
        lines += [f"{i:<24}{v:>10}{b:>10}" for i, v, b in self.per_zone]
        return "\n".join(lines)


def size_report(pack: dict, tol_km: float) -> SizeReport:
    per = [(z["id"], len(z["p"]) // 2, len(dumps(z).encode())) for z in pack["zones"]]
    return SizeReport(
        total_bytes=len(dumps(pack).encode()),
        tolerance_km=tol_km,
        zone_count=len(pack["zones"]),
        vertex_count=sum(v for _, v, _ in per),
        largest_zone_bytes=max((b for _, _, b in per), default=0),
        per_zone=per,
    )


class BudgetError(RuntimeError):
    pass


def fit_to_budget(
    data_date: str,
    origin: str,
    dest: str,
    route: Sequence[LatLon],
    zones: Sequence[Zone],
    max_bytes: int,
    tol_km: float = 1.0,
    max_tol_km: float = 50.0,
    step: float = 1.5,
    conservative: bool = True,
    part_bytes: int = PART_BYTES,
) -> tuple[dict, SizeReport]:
    """Raise the tolerance until the pack fits in max_bytes and every zone
    entry fits one part (and one Storage value). Raises BudgetError if it can't."""
    tol = tol_km
    zone_limit = min(STORAGE_VALUE_LIMIT, part_bytes - PART_OVERHEAD)
    while True:
        pack = build_pack(data_date, origin, dest, route, zones, tol, conservative)
        rep = size_report(pack, tol)
        if rep.total_bytes <= max_bytes and rep.largest_zone_bytes <= zone_limit:
            return pack, rep
        if tol >= max_tol_km:
            raise BudgetError(
                f"pack is {rep.total_bytes:,} bytes at the maximum tolerance of {max_tol_km:g} km "
                f"(budget {max_bytes:,}). Narrow the corridor or drop zones."
            )
        tol = min(max_tol_km, tol * step)


PART_OVERHEAD = len(dumps({"v": 1, "part": 999, "zones": []}))
PLACES_OVERHEAD = len(dumps({"v": 1, "part": 999, "zones": [], "places": []}))


def _chunk(items: list, part_bytes: int, overhead: int, what: str) -> list[list]:
    chunks: list[list] = []
    cur: list = []
    size = overhead
    for it in items:
        b = len(dumps(it).encode()) + 1  # + comma
        if b + overhead > part_bytes:
            raise BudgetError(f"{what} entry is {b} bytes, more than one part ({part_bytes})")
        if cur and size + b > part_bytes:
            chunks.append(cur)
            cur, size = [], overhead
        cur.append(it)
        size += b
    if cur:
        chunks.append(cur)
    return chunks


def split(pack: dict, stem: str = "pack", part_bytes: int = PART_BYTES,
          places: list | None = None) -> tuple[dict, list[tuple[str, dict]]]:
    """Index + parts for publishing. Zone parts first, then place parts (if
    any); order is kept and each part's JSON is at most part_bytes.
    Returns (index, [(file name, part), ...])."""
    zchunks = _chunk(pack["zones"], part_bytes, PART_OVERHEAD, "zone")
    pchunks = _chunk(places or [], part_bytes, PLACES_OVERHEAD, "place")
    raw = [{"zones": c} for c in zchunks] + [{"zones": [], "places": c} for c in pchunks]
    named = []
    for i, body in enumerate(raw):
        part = {"v": 1, "part": i + 1}
        part.update(body)
        named.append((f"{stem}-{i + 1}.json", part))
    index = {k: v for k, v in pack.items() if k != "zones"}
    index["nz"] = len(pack["zones"])
    index["np"] = len(places or [])
    index["parts"] = [n for n, _ in named]
    return index, named
