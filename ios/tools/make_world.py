#!/usr/bin/env python3
"""Builds the world data shipped inside the iPhone app, so it can make trip packs and draw
maps and the globe without internet or GitHub.

Output: ios/Companion/Resources/World/
  places.json    every city, landmark and river point the pack builder could pick, already
                 parsed and ranked the same way (tools/zonepack places.py):
                 {"v": 1, "p": [[name, kind, latE3, lonE3, extra, rank, group], ...]}
                 group 0 = city, 1 = landmark, 2 = river point (each has its own quota)
  grid.json      country and time zone on a 0.25° grid, run-length encoded by row from the
                 north: {"v": 1, "step": 0.25, "countries": [...], "zones": [...],
                 "c": [[value, count, ...] per row], "z": [...]}   (value = index, 0 = none)
  map.json       world base map, simplified to about 2 km, same layers and format as a
                 pack's map file but not clipped: {"v": 1, "land", "lakes", "rivers", "states"}
  land.bin       1 bit per 0.25° cell (rows from the north, most significant bit first):
                 set if land or a coast is within about 10 km, so open sea can be skipped
  day.jpg        NASA Blue Marble, 4096 x 2048, equirectangular (globe texture)
  night.jpg      NASA Black Marble city lights, 4096 x 2048

Run from the project root with the zonepack virtualenv (it has shapely, timezonefinder, PIL):
  tools/zonepack/.venv/bin/python ios/tools/make_world.py
Natural Earth files come from tools/zonepack/.cache (the pack builder downloads them).
"""
from __future__ import annotations

import io
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "zonepack" / "src"))
from zonepack import places as pl  # noqa: E402

CACHE = ROOT / "tools" / "zonepack" / ".cache"
OUT = ROOT / "ios" / "Companion" / "Resources" / "World"
STEP = 0.25
TOL_DEG = 0.02
GIBS = "https://gibs.earthdata.nasa.gov/wmts/epsg4326/best"


def ne(name: str) -> bytes:
    return (CACHE / (name + ".geojson")).read_bytes()


def dumps(o) -> str:
    return json.dumps(o, separators=(",", ":"), ensure_ascii=False)


def make_places() -> int:
    rows = []
    def add(ps, group):
        for p in ps:
            rows.append([p.name, p.kind, round(p.lat * 1000), round(p.lon * 1000), p.extra,
                         round(p.rank, 2) if isinstance(p.rank, float) else p.rank, group])
    add(pl.parse_cities(ne(pl.NE_FILES["cities"])), 0)
    add(pl.parse_points(ne(pl.NE_FILES["peaks"]), 6) + pl.parse_points(ne(pl.NE_FILES["points"]), 6)
        + pl.parse_regions(ne(pl.NE_FILES["regions"]), 4) + pl.parse_lakes(ne(pl.NE_FILES["lakes"]), 5), 1)
    add(pl.parse_rivers(ne(pl.NE_FILES["rivers"]), 5, lambda p: True), 2)
    (OUT / "places.json").write_text(dumps({"v": 1, "p": rows}), encoding="utf-8")
    return len(rows)


def rle(values: list[int]) -> list[int]:
    out: list[int] = []
    for v in values:
        if out and out[-2] == v:
            out[-1] += 1
        else:
            out += [v, 1]
    return out


def make_grid() -> tuple[int, int]:
    from timezonefinder import TimezoneFinder
    lookup = pl.countries_index(ne(pl.NE_FILES["countries"]))
    tf = TimezoneFinder()
    countries, zones = [""], [""]
    ci, zi = {"": 0}, {"": 0}
    crow, zrow = [], []
    n_lat, n_lon = int(180 / STEP), int(360 / STEP)
    for r in range(n_lat):
        lat = 90 - STEP / 2 - r * STEP
        cr, zr = [], []
        for c in range(n_lon):
            lon = -180 + STEP / 2 + c * STEP
            name = lookup(lat, lon)
            if name not in ci:
                ci[name] = len(countries); countries.append(name)
            cr.append(ci[name])
            tz = tf.timezone_at(lat=lat, lng=lon) or ""
            if tz not in zi:
                zi[tz] = len(zones); zones.append(tz)
            zr.append(zi[tz])
        crow.append(rle(cr)); zrow.append(rle(zr))
        if r % 60 == 0:
            print(f"  grid row {r}/{n_lat}", flush=True)
    (OUT / "grid.json").write_text(dumps({"v": 1, "step": STEP, "countries": countries, "zones": zones,
                                          "c": crow, "z": zrow}), encoding="utf-8")
    return len(countries), len(zones)


def make_map() -> dict:
    from shapely.geometry import shape

    def rings(geom, polygons: bool) -> list[list[int]]:
        g = shape(geom).simplify(TOL_DEG, preserve_topology=polygons)
        out = []
        parts = getattr(g, "geoms", [g])
        for part in parts:
            if part.is_empty:
                continue
            coords = list(part.exterior.coords)[:-1] if polygons else list(part.coords)
            flat: list[int] = []
            for x, y, *_ in coords:
                q = [round(y * 1000), round(x * 1000)]
                if flat[-2:] != q:
                    flat += q
            if len(flat) >= (6 if polygons else 4):
                out.append(flat)
        return out

    def layer(name: str, polygons: bool, max_rank: float | None = None) -> list[list[int]]:
        out = []
        for f in json.loads(ne(name))["features"]:
            p = f["properties"]
            r = p.get("scalerank", p.get("SCALERANK"))
            if max_rank is not None and r is not None and float(r) > max_rank:
                continue
            if f.get("geometry"):
                out += rings(f["geometry"], polygons)
        return out

    m = {"v": 1,
         "land": layer(pl.NE_FILES["countries"], True),
         "lakes": layer(pl.NE_FILES["lakes"], True, 6),
         "rivers": layer(pl.NE_FILES["rivers"], False, 6),
         "states": layer("ne_10m_admin_1_states_provinces_lines", False)}
    (OUT / "map.json").write_text(dumps(m), encoding="utf-8")
    return {k: len(v) for k, v in m.items() if k != "v"}


def make_land() -> float:
    from shapely.geometry import box, shape
    from shapely.strtree import STRtree
    parts = []
    for f in json.loads(ne(pl.NE_FILES["countries"]))["features"]:
        g = shape(f["geometry"])
        parts += [p.buffer(0.1) for p in getattr(g, "geoms", [g])]
    tree = STRtree(parts)
    n_lat, n_lon = int(180 / STEP), int(360 / STEP)
    bits = bytearray(n_lat * n_lon // 8)
    n = 0
    for r in range(n_lat):
        for c in range(n_lon):
            lat, lon = 90 - r * STEP, -180 + c * STEP
            if len(tree.query(box(lon, lat - STEP, lon + STEP, lat), predicate="intersects")):
                i = r * n_lon + c
                bits[i // 8] |= 0x80 >> (i % 8)
                n += 1
    (OUT / "land.bin").write_bytes(bytes(bits))
    return n / (n_lat * n_lon)


def make_textures() -> None:
    from PIL import Image
    level, cols, rows, tile = 3, 10, 5, 512
    for name, layer, time, ext in [("day", "BlueMarble_NextGeneration", "default", "jpeg"),
                                   ("night", "VIIRS_Black_Marble", "2016-01-01", "png")]:
        img = Image.new("RGB", (cols * tile, rows * tile))
        for r in range(rows):
            for c in range(cols):
                url = f"{GIBS}/{layer}/default/{time}/500m/{level}/{r}/{c}.{ext}"
                data = subprocess.run(["curl", "-sSf", "-m", "60", "-A", "flighttracker-build", url],
                                      capture_output=True, check=True).stdout
                img.paste(Image.open(io.BytesIO(data)).convert("RGB"), (c * tile, r * tile))
        img.resize((4096, 2048), Image.LANCZOS).save(OUT / f"{name}.jpg", quality=82, optimize=True)
        print(f"  {name}.jpg", flush=True)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    only = set(sys.argv[1:]) or {"places", "grid", "map", "land", "textures"}
    if "places" in only:
        print(f"places: {make_places()} rows")
    if "map" in only:
        print(f"map: {make_map()}")
    if "land" in only:
        print(f"land: {make_land():.0%} of cells")
    if "textures" in only:
        make_textures()
    if "grid" in only:
        print(f"grid: {make_grid()} (countries, time zones)")
    for f in sorted(OUT.iterdir()):
        print(f"  {f.name}: {f.stat().st_size / 1e6:.2f} MB")


if __name__ == "__main__":
    main()
