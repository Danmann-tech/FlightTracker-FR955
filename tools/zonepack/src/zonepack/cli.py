"""Command line: `zonepack build ...` and `zonepack publish ...`."""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

import datetime as dt

from . import advisories as adv
from . import places as pl
from . import build as bld
from . import mapdata as md
from . import pack as pk
from . import publish as pub
from . import sources as src


def _cmd_build(a: argparse.Namespace) -> int:
    cache = src.Cache(a.cache_dir, max_age_days=a.max_age_days, refresh=a.refresh)
    via = a.via or []
    idents = [a.origin, a.dest] + [v for v in via if not re.match(r"\s*-?\d", v)]
    airports = src.airports(idents, cache)
    points = [airports[a.origin.upper()]] + [bld.parse_point(v, airports) for v in via] + [airports[a.dest.upper()]]

    af = adv.load(a.advisories)
    firs = src.load_firs(cache, a.fir_file)
    attribution = [src.ATTRIBUTION["ourairports"], src.ATTRIBUTION["vatspy"] if not a.fir_file else "FIR boundaries: local file"]
    other: list[pk.Zone] = []
    if not a.no_openaip:
        other = src.fetch_openaip(cache, countries=a.countries or ())
        attribution.append(src.ATTRIBUTION["openaip"])

    res = bld.build(origin=a.origin, dest=a.dest, route_points=points, advisories=af,
                    firs=firs, fir_lookup=src.lookup_fir, other_zones=other,
                    width_km=a.width_km, budget_bytes=a.budget, tol_km=a.tol_km,
                    max_tol_km=a.max_tol_km, conservative=not a.no_conservative,
                    part_bytes=a.part_bytes, attribution=attribution)
    place_rows: list = []
    if not a.no_places:
        extra, place_rows, notes = _places(a, cache, points, res.pack)
        res.pack.update(extra)
        res.pack["src"] = res.pack.get("src", []) + [pl.ATTRIBUTION_NE, pl.ATTRIBUTION_TZ]
        res.notes.extend(notes)
    out = Path(a.out)
    for old in out.parent.glob(out.stem + "-*.json"):
        old.unlink()
    map_name = out.stem + "-map.json"
    if a.map:
        m = _map(a, cache, points)
        res.pack["map"] = map_name
        res.notes.append(f"offline map: {len(m['land'])} land, {len(m['lakes'])} lake, {len(m['rivers'])} river, "
                         f"{len(m['states'])} state-border parts")
    index, parts = pk.split(res.pack, out.stem, a.part_bytes, place_rows)
    if a.map:
        (out.parent / map_name).write_text(md.dumps(m), encoding="utf-8")
    out.write_text(pk.dumps(index), encoding="utf-8")
    for name, part in parts:
        (out.parent / name).write_text(pk.dumps(part), encoding="utf-8")
    for w in res.warnings:
        print(f"WARNING: {w}", file=sys.stderr)
    for n in res.notes:
        print(f"note: {n}")
    print()
    print(res.report.text(a.budget))
    print(f"\nWrote {a.out} (index, {len(pk.dumps(index))} bytes) and {len(parts)} part(s): "
          + ", ".join(f"{n} {len(pk.dumps(p))} B" for n, p in parts))
    return 0


def _places(a: argparse.Namespace, cache: src.Cache, points: list, pack: dict) -> tuple[dict, list, list[str]]:
    """Cities and landmarks near the route, countries and time zones along it."""
    def ne(key: str) -> bytes:
        f = pl.NE_FILES[key]
        return cache.get(f + ".geojson", lambda: src.http_get(pl.NE_BASE + f + ".geojson"))

    from . import geo
    route = geo.route_line(points, 50.0)
    near = pl.near_route(geo.route_line(points, 100.0), a.places_km)
    cities = pl.select(pl.parse_cities(ne("cities")), near, a.max_cities)
    marks = (pl.parse_points(ne("peaks"), 6) + pl.parse_points(ne("points"), 6)
             + pl.parse_regions(ne("regions"), 4) + pl.parse_lakes(ne("lakes"), 5))
    marks = pl.select(marks, near, a.max_landmarks)
    # Rivers have their own quota so their many points don't crowd out the rest.
    marks += pl.select(pl.parse_rivers(ne("rivers"), 5, near), near, a.max_river_points)
    # The watch measures km along the pack's own route points, so do the same here.
    pack_route = [(pack["route"]["p"][i] / 1000.0, pack["route"]["p"][i + 1] / 1000.0)
                  for i in range(0, len(pack["route"]["p"]), 2)]
    lookup = pl.countries_index(ne("countries"))
    when = dt.datetime.combine(dt.date.fromisoformat(a.date) if a.date else dt.datetime.now(dt.timezone.utc).date(),
                               dt.time(12, 0), tzinfo=dt.timezone.utc)
    tz, dtz = pl.time_zones(pack_route, when)
    border = pl.borders(pack_route, lookup)
    notes = [f"{len(cities)} cities and {len(marks)} landmarks within {a.places_km:g} km",
             "countries along the route: " + " > ".join(b[1] or "water" for b in border),
             f"destination UTC offset on {when.date()}: {dtz / 60:+g} h"]
    return {"border": border, "tz": tz, "dtz": dtz}, pl.encode(cities) + pl.encode(marks), notes


def _map(a: argparse.Namespace, cache: src.Cache, points: list) -> dict:
    """Offline vector map of the corridor for the phone app (the watch ignores it)."""
    def load(key: str) -> bytes | None:
        f = md.STATES_FILE if key == "states" else pl.NE_FILES[key]
        try:
            return cache.get(f + ".geojson", lambda: src.http_get(pl.NE_BASE + f + ".geojson"))
        except Exception as e:   # the map is optional: never fail the pack for it
            print(f"WARNING: map layer {key} left out: {e}", file=sys.stderr)
            return None
    return md.build_map(points, a.map_km, load)


def _cmd_zones(a: argparse.Namespace) -> int:
    """All active advisory zones, as pack zone entries, for the phone app to pick from."""
    cache = src.Cache(a.cache_dir, max_age_days=a.max_age_days)
    af = adv.load(a.advisories)
    firs = src.load_firs(cache, a.fir_file)
    zones, warnings, notes = bld.advisory_zones(af, firs, src.lookup_fir)
    entries = []
    for z in zones:
        entries.extend(pk.zone_entries(z, a.tol_km, conservative=True))
    out = {"v": 1, "date": af.reviewed.isoformat(),
           "built": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%MZ"),
           "src": [src.ATTRIBUTION["vatspy"] if not a.fir_file else "FIR boundaries: local file"],
           "zones": entries}
    Path(a.out).write_text(pk.dumps(out), encoding="utf-8")
    for w in warnings:
        print(f"WARNING: {w}", file=sys.stderr)
    for n in notes:
        print(f"note: {n}")
    print(f"Wrote {a.out}: {len(entries)} zone entries, {len(pk.dumps(out)):,} bytes, reviewed {af.reviewed}")
    return 0


def _cmd_publish(a: argparse.Namespace) -> int:
    url = pub.publish(a.pack, a.site_dir, a.base_url, a.token_file)
    print(f"Copied to {a.site_dir}. After you push it, the pack URL is:\n  {url}")
    print("Put this URL in the app's settings in Garmin Connect.")
    return 0


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="zonepack", description=__doc__)
    sub = p.add_subparsers(dest="cmd", required=True)

    b = sub.add_parser("build", help="build a pack for a route")
    b.add_argument("--origin", required=True, help="origin ICAO, e.g. EGLL")
    b.add_argument("--dest", required=True, help="destination ICAO, e.g. VHHH")
    b.add_argument("--via", action="append", help="waypoint: ICAO or lat,lon (repeatable, in order)")
    b.add_argument("--width-km", type=float, default=300.0, help="corridor width (default 300)")
    b.add_argument("--advisories", default="advisories.yaml")
    b.add_argument("--fir-file", help="local FIR GeoJSON instead of VATSpy")
    b.add_argument("--no-openaip", action="store_true", help="skip restricted/prohibited/danger areas")
    b.add_argument("--countries", nargs="*", help="limit OpenAIP to these ISO country codes")
    b.add_argument("--budget", type=int, default=30_000, help="max pack size in bytes, all parts (default 30000)")
    b.add_argument("--part-bytes", type=int, default=pk.PART_BYTES,
                   help=f"max size of one downloaded part (default {pk.PART_BYTES})")
    b.add_argument("--tol-km", type=float, default=1.0, help="starting simplification tolerance")
    b.add_argument("--max-tol-km", type=float, default=50.0)
    b.add_argument("--no-conservative", action="store_true",
                   help="don't grow simplified zones outwards (alerts may come slightly late)")
    b.add_argument("--out", default="pack.json")
    b.add_argument("--no-places", action="store_true", help="leave out cities, landmarks, countries and time zones")
    b.add_argument("--places-km", type=float, default=500.0, help="cities and landmarks within this distance (default 500)")
    b.add_argument("--max-cities", type=int, default=250)
    b.add_argument("--max-landmarks", type=int, default=200)
    b.add_argument("--max-river-points", type=int, default=150)
    b.add_argument("--no-map", dest="map", action="store_false",
                   help="don't write the offline map for the phone app (<out>-map.json)")
    b.add_argument("--map-km", type=float, default=400.0, help="offline map half-width (default 400)")
    b.add_argument("--date", help="flight date YYYY-MM-DD for time zones and daylight saving (default today)")
    b.add_argument("--cache-dir", default=".cache")
    b.add_argument("--max-age-days", type=float, default=7.0)
    b.add_argument("--refresh", action="store_true", help="ignore cached downloads")
    b.set_defaults(func=_cmd_build)

    z = sub.add_parser("zones", help="all active advisory zones, for the phone app (zones.json)")
    z.add_argument("--advisories", default="advisories.yaml")
    z.add_argument("--fir-file", help="local FIR GeoJSON instead of VATSpy")
    z.add_argument("--tol-km", type=float, default=2.0, help="simplification tolerance (zones grow outwards)")
    z.add_argument("--out", default="zones.json")
    z.add_argument("--cache-dir", default=".cache")
    z.add_argument("--max-age-days", type=float, default=7.0)
    z.set_defaults(func=_cmd_zones)

    u = sub.add_parser("publish", help="copy a pack into a GitHub Pages folder")
    u.add_argument("--pack", default="pack.json")
    u.add_argument("--site-dir", required=True)
    u.add_argument("--base-url", required=True, help="e.g. https://<user>.github.io/<repo>")
    u.add_argument("--token-file", default=pub.TOKEN_FILE)
    u.set_defaults(func=_cmd_publish)

    a = p.parse_args(argv)
    try:
        return a.func(a)
    except (adv.AdvisoryError, src.SourceError, pk.BudgetError, KeyError, ValueError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
