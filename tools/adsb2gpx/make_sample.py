#!/usr/bin/env python3
"""Writes SYNTHETIC test flights in Flightradar24's CSV export format.

Not real flight data: the route, times and profile are made up for testing
(London → Dubai through the example advisory's FIR). Use your own export from
Flightradar24 or FlightAware for a real flight.
"""
from __future__ import annotations

import datetime as dt
import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from adsb2gpx import bearing, distance_km  # noqa: E402

R_KM = 6371.0088


def slerp(a, b, f):
    la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    v1 = (math.cos(la1) * math.cos(lo1), math.cos(la1) * math.sin(lo1), math.sin(la1))
    v2 = (math.cos(la2) * math.cos(lo2), math.cos(la2) * math.sin(lo2), math.sin(la2))
    om = math.acos(max(-1, min(1, sum(x * y for x, y in zip(v1, v2)))))
    if om < 1e-12:
        return a
    s1, s2 = math.sin((1 - f) * om) / math.sin(om), math.sin(f * om) / math.sin(om)
    v = [s1 * x + s2 * y for x, y in zip(v1, v2)]
    return (math.degrees(math.atan2(v[2], math.hypot(v[0], v[1]))), math.degrees(math.atan2(v[1], v[0])))


def flight(waypoints, start: dt.datetime, cruise_ft=35000, step_ft=37000, sample_s=30):
    legs = [(a, b, distance_km(a, b)) for a, b in zip(waypoints, waypoints[1:])]
    total = sum(d for _, _, d in legs)
    climb_km, descent_km = 280.0, 300.0
    rows = []
    t, s = 0, 0.0   # seconds, km flown
    while s < total:
        # Altitude profile by distance: climb, cruise, step climb at 55 %, descent.
        if s < climb_km:
            alt = 1000 + (cruise_ft - 1000) * (s / climb_km) ** 0.7
            gs = 250 + 210 * s / climb_km
        elif s > total - descent_km:
            f = (total - s) / descent_km
            alt = 1500 + (cruise_ft - 1500) * f
            gs = 240 + 220 * f
        else:
            alt = step_ft if s > 0.55 * total else cruise_ft
            gs = 468 + 12 * math.sin(s / 700)    # a little wind variation
        # Position along the legs.
        rem, pos, trk = s, waypoints[-1], 0.0
        for a, b, d in legs:
            if rem <= d:
                pos = slerp(a, b, rem / d)
                nxt = slerp(a, b, min(1.0, (rem + 1) / d))
                trk = bearing(pos, nxt)
                break
            rem -= d
        when = start + dt.timedelta(seconds=t)
        rows.append((int(when.timestamp()), when.strftime("%Y-%m-%dT%H:%M:%SZ"), pos, round(alt / 25) * 25, round(gs), round(trk)))
        s += gs * 1.852 * sample_s / 3600
        t += sample_s
    return rows


def write_fr24(rows, path: Path, callsign="TEST123"):
    lines = ["Timestamp,UTC,Callsign,Position,Altitude,Speed,Direction"]
    for ts, utc, (lat, lon), alt, gs, trk in rows:
        lines.append(f'{ts},{utc},{callsign},"{lat:.5f},{lon:.5f}",{alt},{gs},{trk}')
    path.write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    out = Path(sys.argv[1] if len(sys.argv) > 1 else "sample_egll_omdb.csv")
    wps = [(51.4775, -0.4614), (48.35, 11.79), (41.0, 29.0), (37.5, 41.0), (33.3, 44.4), (29.5, 48.5), (25.2528, 55.3644)]
    rows = flight(wps, dt.datetime(2026, 12, 8, 9, 0, tzinfo=dt.timezone.utc))
    write_fr24(rows, out)
    print(f"SYNTHETIC flight: {len(rows)} points, {rows[-1][0] - rows[0][0]} s -> {out}")
