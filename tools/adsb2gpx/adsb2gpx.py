#!/usr/bin/env python3
"""Convert an ADS-B track export to GPX (for the Connect IQ simulator) and to
a replay file for the app's debug replay; work out when the alerts should fire.

Input: a CSV export from Flightradar24 ("Timestamp,UTC,Callsign,Position,
Altitude,Speed,Direction", Position = "lat,lon") or FlightAware's track log
(columns such as "Time", "Latitude", "Longitude", "Course", "kts", "feet").
Columns are found by name, so similar exports work too.

ADS-B altitude is barometric (pressure altitude, feet). It is written to the
GPX as elevation in metres, which is close enough to GPS altitude for testing
(they can differ by a few hundred feet).

Commands:
  convert TRACK.csv --gpx out.gpx [--replay out.json] [--dropout MIN+DUR ...]
  expect  TRACK.csv --pack pack.json [--warn 30 10] [--margin 500]
"""
from __future__ import annotations

import argparse
import csv
import datetime as dt
import io
import json
import math
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, Sequence
from xml.sax.saxutils import escape

FT_PER_M = 3.28084
R_KM = 6371.0088


@dataclass
class Point:
    t: int          # UTC epoch seconds
    lat: float
    lon: float
    alt_ft: float
    gs_kt: float
    trk: float


# ---------------------------------------------------------------- parsing

def _find(header: Sequence[str], *names: str) -> int | None:
    low = [h.strip().lower() for h in header]
    for n in names:
        for i, h in enumerate(low):
            if h == n or h.startswith(n + " ") or h.startswith(n + "("):
                return i
    return None


def _time(value: str) -> int:
    v = value.strip()
    if v.isdigit():
        return int(v)
    v = v.replace("Z", "+00:00")
    t = dt.datetime.fromisoformat(v)
    if t.tzinfo is None:
        t = t.replace(tzinfo=dt.timezone.utc)
    return int(t.timestamp())


def _num(value: str) -> float:
    v = value.strip().replace(",", "")
    return float(v) if v not in ("", "-", "—") else math.nan


def parse_csv(text: str) -> list[Point]:
    rows = list(csv.reader(io.StringIO(text)))
    rows = [r for r in rows if r and any(c.strip() for c in r)]
    header, data = rows[0], rows[1:]
    i_ts = _find(header, "timestamp", "utc", "time", "time (utc)")
    i_pos = _find(header, "position")
    i_lat = _find(header, "latitude", "lat")
    i_lon = _find(header, "longitude", "lon", "lng")
    i_alt = _find(header, "altitude", "feet", "alt")
    i_spd = _find(header, "speed", "kts", "groundspeed")
    i_dir = _find(header, "direction", "course", "heading", "track")
    if i_ts is None or i_alt is None or (i_pos is None and (i_lat is None or i_lon is None)):
        raise ValueError(f"can't find time/position/altitude columns in: {header}")
    pts = []
    for r in data:
        try:
            if i_pos is not None:
                lat_s, lon_s = r[i_pos].split(",")
                lat, lon = float(lat_s), float(lon_s)
            else:
                lat, lon = float(r[i_lat]), float(r[i_lon])
            p = Point(_time(r[i_ts]), lat, lon, _num(r[i_alt]),
                      _num(r[i_spd]) if i_spd is not None else math.nan,
                      _num(r[i_dir]) if i_dir is not None else math.nan)
        except (ValueError, IndexError):
            continue   # skip comment or malformed lines
        pts.append(p)
    pts.sort(key=lambda p: p.t)
    out = []
    for p in pts:
        if out and p.t == out[-1].t:
            continue
        out.append(p)
    return fill_speed_track(out)


def distance_km(a: tuple[float, float], b: tuple[float, float]) -> float:
    la1, la2 = math.radians(a[0]), math.radians(b[0])
    dla, dlo = la2 - la1, math.radians(b[1] - a[1])
    h = math.sin(dla / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin(dlo / 2) ** 2
    return 2 * R_KM * math.asin(min(1.0, math.sqrt(h)))


def bearing(a: tuple[float, float], b: tuple[float, float]) -> float:
    la1, la2 = math.radians(a[0]), math.radians(b[0])
    dlo = math.radians(b[1] - a[1])
    y = math.sin(dlo) * math.cos(la2)
    x = math.cos(la1) * math.sin(la2) - math.sin(la1) * math.cos(la2) * math.cos(dlo)
    return math.degrees(math.atan2(y, x)) % 360


def fill_speed_track(pts: list[Point]) -> list[Point]:
    """Fill missing speed/track from consecutive positions."""
    for i, p in enumerate(pts):
        j = i + 1 if i + 1 < len(pts) else i - 1
        if j < 0:
            continue
        a, b = (p, pts[j]) if j > i else (pts[j], p)
        if math.isnan(p.gs_kt) and b.t != a.t:
            p.gs_kt = distance_km((a.lat, a.lon), (b.lat, b.lon)) / ((b.t - a.t) / 3600) / 1.852
        if math.isnan(p.trk):
            p.trk = bearing((a.lat, a.lon), (b.lat, b.lon))
    return pts


def interpolate(pts: Sequence[Point], t: float) -> Point:
    """Position at time t (linear between samples; fine at ADS-B sample spacing)."""
    if t <= pts[0].t:
        return pts[0]
    for a, b in zip(pts, pts[1:]):
        if a.t <= t <= b.t:
            f = (t - a.t) / (b.t - a.t) if b.t != a.t else 0.0
            dlon = (b.lon - a.lon + 540) % 360 - 180
            return Point(int(t), a.lat + f * (b.lat - a.lat), (a.lon + f * dlon + 540) % 360 - 180,
                         a.alt_ft + f * (b.alt_ft - a.alt_ft), a.gs_kt + f * (b.gs_kt - a.gs_kt), b.trk)
    return pts[-1]


# ---------------------------------------------------------------- dropouts

def parse_dropout(text: str) -> tuple[int, int]:
    """'95+12' = from minute 95 after the first point, for 12 minutes."""
    start, dur = text.split("+")
    return int(float(start) * 60), int(float(dur) * 60)


def in_dropout(t: int, t0: int, drops: Sequence[tuple[int, int]]) -> bool:
    return any(s <= t - t0 < s + d for s, d in drops)


# ---------------------------------------------------------------- output

def to_gpx(pts: Sequence[Point], name: str, drops: Sequence[tuple[int, int]] = ()) -> str:
    t0 = pts[0].t
    lines = ['<?xml version="1.0" encoding="UTF-8"?>',
             '<gpx version="1.1" creator="adsb2gpx" xmlns="http://www.topografix.com/GPX/1/1">',
             f"  <trk><name>{escape(name)}</name><trkseg>"]
    for p in pts:
        if in_dropout(p.t, t0, drops):
            continue
        when = dt.datetime.fromtimestamp(p.t, dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        lines.append(f'    <trkpt lat="{p.lat:.5f}" lon="{p.lon:.5f}"><ele>{p.alt_ft / FT_PER_M:.0f}</ele>'
                     f"<time>{when}</time></trkpt>")
    lines += ["  </trkseg></trk>", "</gpx>", ""]
    return "\n".join(lines)


def to_replay(pts: Sequence[Point], drops: Sequence[tuple[int, int]] = (), step_s: int = 60) -> dict:
    """Compact track for the app's debug replay: one row per step_s,
    [t offset s, latM, lonM, alt ft, gs kt, trk deg, gps 1/0]."""
    t0, t1 = pts[0].t, pts[-1].t
    rows = []
    for t in range(t0, t1 + 1, step_s):
        p = interpolate(pts, t)
        rows.append([t - t0, round(p.lat * 1000), round(p.lon * 1000), round(p.alt_ft),
                     round(p.gs_kt), round(p.trk), 0 if in_dropout(t, t0, drops) else 1])
    return {"t0": t0, "step": step_s, "rows": rows}


# ---------------------------------------------------------------- expected alerts

def _ring_contains(ring: Sequence[tuple[float, float]], lat: float, lon: float) -> bool:
    inside = False
    j = len(ring) - 1
    for i in range(len(ring)):
        yi, xi = ring[i]
        yj, xj = ring[j]
        if (yi > lat) != (yj > lat) and lon < xi + (lat - yi) * (xj - xi) / (yj - yi):
            inside = not inside
        j = i
    return inside


def load_pack_zones(index_path: Path) -> list[dict]:
    index = json.loads(index_path.read_text())
    zones = []
    for name in index.get("parts", []):
        zones += json.loads((index_path.parent / name).read_text()).get("zones", [])
    return zones


def expected_alerts(pts: Sequence[Point], zones: Sequence[dict], warn: Sequence[int] = (30, 10),
                    margin_ft: int = 500, step_s: int = 10) -> list[tuple[int, str, str]]:
    """Ground truth from the track itself: (seconds after start, kind, zone id).
    Entry/exit are the first/last in-band seconds inside any piece of a zone;
    warnings are entry time minus each threshold (they are only exact while the
    track is straight, because the watch looks ahead along its current track)."""
    t0, t1 = pts[0].t, pts[-1].t
    out = []
    by_id: dict[str, list[dict]] = {}
    for z in zones:
        by_id.setdefault(z["id"], []).append(z)
    def band_ok(z: dict, alt_ft: float) -> bool:
        ceil = 1e9 if z["c"] >= 99999 else z["c"] + (5000 if z["cr"] == 0 else 0)
        return z["f"] - margin_ft <= alt_ft <= ceil + margin_ft

    for zid, pieces in by_id.items():
        inside_prev = False
        entry = None
        for t in range(t0, t1 + 1, step_s):
            p = interpolate(pts, t)
            ins = False
            for z in pieces:
                ring = [(z["p"][i] / 1000, z["p"][i + 1] / 1000) for i in range(0, len(z["p"]), 2)]
                lon = p.lon
                clon = sum(r[1] for r in ring) / len(ring)
                lon -= 360 * round((lon - clon) / 360)
                if band_ok(z, p.alt_ft) and _ring_contains(ring, p.lat, lon):
                    ins = True
                    break
            if ins and not inside_prev:
                entry = t - t0
                # Like the watch: a warning needs the aircraft to be in the zone's
                # altitude band at warning time (it uses the current altitude).
                for w in warn:
                    tw = entry - w * 60
                    if w > 0 and tw >= 0 and any(band_ok(z, interpolate(pts, t0 + tw).alt_ft) for z in pieces):
                        out.append((tw, f"ahead{w}", zid))
                out.append((entry, "entry", zid))
            if not ins and inside_prev:
                out.append((t - t0, "exit", zid))
            inside_prev = ins
    return sorted(out)


# ---------------------------------------------------------------- CLI

def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="adsb2gpx", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("convert")
    c.add_argument("csv")
    c.add_argument("--gpx", required=True)
    c.add_argument("--replay", help="also write the app's debug replay JSON")
    c.add_argument("--dropout", action="append", default=[], help="MIN+DUR, e.g. 95+12 (repeatable)")
    c.add_argument("--name", default="ADS-B track")
    e = sub.add_parser("expect")
    e.add_argument("csv")
    e.add_argument("--pack", required=True, help="pack index (pack.json) with its parts next to it")
    e.add_argument("--warn", type=int, nargs="*", default=[30, 10])
    e.add_argument("--margin", type=int, default=500)
    a = ap.parse_args(argv)
    pts = parse_csv(Path(a.csv).read_text(encoding="utf-8-sig"))
    if len(pts) < 2:
        print("error: fewer than two track points", file=sys.stderr)
        return 2
    if a.cmd == "convert":
        drops = [parse_dropout(d) for d in a.dropout]
        Path(a.gpx).write_text(to_gpx(pts, a.name, drops), encoding="utf-8")
        msg = f"{len(pts)} points, {(pts[-1].t - pts[0].t) / 3600:.1f} h -> {a.gpx}"
        if a.replay:
            Path(a.replay).write_text(json.dumps(to_replay(pts, drops), separators=(",", ":")))
            msg += f" and {a.replay}"
        print(msg)
    else:
        for t, kind, zid in expected_alerts(pts, load_pack_zones(Path(a.pack)), a.warn, a.margin):
            print(f"{t // 60:4d}:{t % 60:02d}  {kind:8s} {zid}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
