"""Hand-maintained conflict-zone advisories (EASA CZIBs, FAA SFARs/NOTAMs).

These advisories are defined by FIR and altitude band, not by polygons, and
there is no reliable API for them, so they live in a YAML file that you update
from the official sources before each trip.
"""
from __future__ import annotations

import datetime as dt
import re
from dataclasses import dataclass
from pathlib import Path

import yaml

from .pack import REF_GND, REF_MSL, REF_STD, UNLIMITED_FT

ACTIVE_STATUSES = {"active", "example"}
ISSUERS = {"EASA", "FAA", "OTHER"}


class AdvisoryError(ValueError):
    pass


@dataclass
class Advisory:
    id: str
    issuer: str
    firs: list[str]
    floor_ft: int
    floor_ref: int
    ceiling_ft: int
    ceiling_ref: int
    status: str
    issued: dt.date
    revised: dt.date | None
    source_url: str
    description: str

    @property
    def is_example(self) -> bool:
        return self.status == "example" or self.id.upper().startswith("EXAMPLE")


@dataclass
class AdvisoryFile:
    reviewed: dt.date
    advisories: list[Advisory]


def parse_level(value, *, is_floor: bool) -> tuple[int, int]:
    """'all', 'SFC', 'GND', 'FL260', '5000ft', 'UNL' or a number of feet (MSL)."""
    if value is None:
        raise AdvisoryError("missing level")
    s = str(value).strip().upper().replace(" ", "")
    if s == "ALL":
        return (0, REF_GND) if is_floor else (UNLIMITED_FT, REF_STD)
    if s in ("SFC", "GND", "0"):
        return 0, REF_GND
    if s in ("UNL", "UNLTD", "UNLIMITED"):
        return UNLIMITED_FT, REF_STD
    m = re.fullmatch(r"FL(\d{1,3})", s)
    if m:
        return int(m.group(1)) * 100, REF_STD
    m = re.fullmatch(r"(\d+)(FT)?(MSL|AMSL)?", s)
    if m:
        return int(m.group(1)), REF_MSL
    raise AdvisoryError(f"can't read level {value!r} (use all, SFC, FL260, 5000ft or UNL)")


def _date(v, field: str, aid: str) -> dt.date:
    if isinstance(v, dt.date):
        return v
    try:
        return dt.date.fromisoformat(str(v))
    except ValueError as e:
        raise AdvisoryError(f"{aid}: {field} must be a date like 2026-12-04, got {v!r}") from e


def load(path: str | Path) -> AdvisoryFile:
    data = yaml.safe_load(Path(path).read_text(encoding="utf-8")) or {}
    if "reviewed" not in data:
        raise AdvisoryError("advisories file needs a top-level 'reviewed: YYYY-MM-DD' (the date you last checked the official sources)")
    reviewed = _date(data["reviewed"], "reviewed", "file")
    out = []
    seen = set()
    for i, a in enumerate(data.get("advisories") or []):
        aid = str(a.get("id") or f"#{i + 1}")
        for req in ("id", "issuer", "firs", "floor", "ceiling", "status", "issued", "source_url", "description"):
            if a.get(req) in (None, "", []):
                raise AdvisoryError(f"{aid}: missing '{req}'")
        if aid in seen:
            raise AdvisoryError(f"{aid}: duplicate id")
        seen.add(aid)
        issuer = str(a["issuer"]).upper()
        if issuer not in ISSUERS:
            raise AdvisoryError(f"{aid}: issuer must be one of {sorted(ISSUERS)}")
        f, fr = parse_level(a["floor"], is_floor=True)
        c, cr = parse_level(a["ceiling"], is_floor=False)
        if (f, fr) != (0, REF_GND) and c != UNLIMITED_FT and fr == cr and c <= f:
            raise AdvisoryError(f"{aid}: ceiling must be above floor")
        firs = a["firs"] if isinstance(a["firs"], list) else [a["firs"]]
        out.append(Advisory(
            id=aid, issuer=issuer, firs=[str(x).strip().upper() for x in firs],
            floor_ft=f, floor_ref=fr, ceiling_ft=c, ceiling_ref=cr,
            status=str(a["status"]).lower(),
            issued=_date(a["issued"], "issued", aid),
            revised=_date(a["revised"], "revised", aid) if a.get("revised") else None,
            source_url=str(a["source_url"]), description=str(a["description"]).strip(),
        ))
    return AdvisoryFile(reviewed=reviewed, advisories=out)


def active(af: AdvisoryFile) -> list[Advisory]:
    return [a for a in af.advisories if a.status in ACTIVE_STATUSES]
