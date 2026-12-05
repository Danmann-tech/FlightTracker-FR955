"""Turns a route plus data sources into a pack."""
from __future__ import annotations

import datetime as dt
import re
from dataclasses import dataclass, field
from typing import Sequence

from . import corridor as cor
from . import geo
from . import pack as pk
from .advisories import AdvisoryFile, active
from .geo import LatLon

CORRIDOR_STEP_KM = 50.0
PACK_ROUTE_STEP_KM = 100.0
STALE_AFTER_DAYS = 7


@dataclass
class BuildResult:
    pack: dict
    report: pk.SizeReport
    warnings: list[str] = field(default_factory=list)
    notes: list[str] = field(default_factory=list)


def parse_point(text: str, airports: dict[str, LatLon]) -> LatLon:
    """'EGLL' (looked up) or '41.0,29.0' (lat,lon)."""
    m = re.fullmatch(r"\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*", text)
    if m:
        lat, lon = float(m.group(1)), float(m.group(2))
        if not (-90 <= lat <= 90 and -180 <= lon <= 180):
            raise ValueError(f"waypoint out of range: {text}")
        return lat, lon
    return airports[text.upper()]


def clip_zone(z: pk.Zone, corr) -> pk.Zone | None:
    parts = [p for ring in z.rings for p in cor.clip_ring(ring, corr)]
    if not parts:
        return None
    return pk.Zone(z.id, z.type, z.name, z.source, z.floor_ft, z.floor_ref,
                   z.ceiling_ft, z.ceiling_ref, parts)


def advisory_zones(af: AdvisoryFile, firs: dict, lookup) -> tuple[list[pk.Zone], list[str], list[str]]:
    zones, warnings, notes = [], [], []
    for a in active(af):
        if a.is_example:
            warnings.append(f"{a.id} is an EXAMPLE entry, not a real advisory")
        for fir in a.firs:
            rings, note = lookup(firs, fir)
            if note:
                (warnings if not rings else notes).append(note)
            if rings:
                zones.append(pk.Zone(
                    id=a.id, type="C", name=f"FIR {fir}",
                    source="EXAMPLE" if a.is_example else a.issuer,
                    floor_ft=a.floor_ft, floor_ref=a.floor_ref,
                    ceiling_ft=a.ceiling_ft, ceiling_ref=a.ceiling_ref, rings=rings))
    return zones, warnings, notes


def build(
    *,
    origin: str,
    dest: str,
    route_points: Sequence[LatLon],
    advisories: AdvisoryFile,
    firs: dict,
    fir_lookup,
    other_zones: Sequence[pk.Zone] = (),
    width_km: float = 300.0,
    budget_bytes: int = 30_000,
    tol_km: float = 1.0,
    max_tol_km: float = 50.0,
    conservative: bool = True,
    part_bytes: int = pk.PART_BYTES,
    attribution: Sequence[str] = (),
    today: dt.date | None = None,
) -> BuildResult:
    today = today or dt.datetime.now(dt.timezone.utc).date()
    dense = geo.route_line(route_points, CORRIDOR_STEP_KM)
    corr = cor.corridor(dense, width_km / 2)

    adv_zones, warnings, notes = advisory_zones(advisories, firs, fir_lookup)
    age = (today - advisories.reviewed).days
    if age > STALE_AFTER_DAYS:
        warnings.append(f"advisories were last reviewed {age} days ago ({advisories.reviewed}); check the official sources")

    kept: list[pk.Zone] = []
    for z in list(adv_zones) + list(other_zones):
        c = clip_zone(z, corr)
        if c:
            kept.append(c)
    hit_ids = {z.id for z in kept}
    for a in active(advisories):
        if a.id not in hit_ids:
            notes.append(f"{a.id}: none of its FIRs ({', '.join(a.firs)}) are within {width_km / 2:g} km of the route")
    n_other = sum(1 for z in kept if z.type != "C")
    notes.append(f"{n_other} restricted/prohibited/danger areas within the corridor")

    pack_route = geo.route_line(route_points, PACK_ROUTE_STEP_KM)
    p, rep = pk.fit_to_budget(advisories.reviewed.isoformat(), origin.upper(), dest.upper(),
                              pack_route, kept, budget_bytes, tol_km=tol_km,
                              max_tol_km=max_tol_km, conservative=conservative,
                              part_bytes=part_bytes)
    p["built"] = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%MZ")
    p["src"] = list(attribution)
    rep.total_bytes = len(pk.dumps(p).encode())
    if rep.total_bytes > budget_bytes:  # attribution pushed it over: tighten once more
        p2, rep = pk.fit_to_budget(p["date"], p["route"]["o"], p["route"]["d"], pack_route, kept,
                                   budget_bytes - len(pk.dumps({"built": p["built"], "src": p["src"]})),
                                   tol_km=rep.tolerance_km, max_tol_km=max_tol_km, conservative=conservative,
                                   part_bytes=part_bytes)
        p2["built"], p2["src"] = p["built"], p["src"]
        p = p2
        rep.total_bytes = len(pk.dumps(p).encode())
    return BuildResult(pack=p, report=rep, warnings=warnings, notes=notes)
