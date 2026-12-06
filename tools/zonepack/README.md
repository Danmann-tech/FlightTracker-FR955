# zonepack

Builds the airspace "zone pack" the watch downloads before departure: a small
JSON file with the planned route and every advisory zone and
restricted/prohibited/danger area within a corridor around it.

## Setup
```bash
cd tools/zonepack
python3 -m venv .venv
.venv/bin/pip install -e '.[test]'
.venv/bin/pytest            # 40 tests, offline
```

## Before each trip
1. **Update the advisories.** Copy `advisories.example.yaml` to `advisories.yaml` (first time only).
   Then bring it up to date from the official sources and set `reviewed:` to today.
   - EASA CZIBs: https://www.easa.europa.eu/en/domains/air-operations/czibs
   - FAA restrictions: https://www.faa.gov/air_traffic/publications/us_restrictions

   The example file is **not** real data. Entries marked `example` are flagged on the watch
   with the source "EXAMPLE".
2. **OpenAIP key** (for restricted, prohibited and danger areas). Create a free account at openaip.net,
   create an API key, then:
   ```bash
   export OPENAIP_API_KEY=...
   ```
   The first run downloads the world's R/P/D areas and caches them for 7 days. Use `--refresh` to download again.
3. **Build:**
   ```bash
   .venv/bin/zonepack build --origin EGLL --dest VHHH            # optional: --via OMDB --via 41.0,29.0
   ```
   The tool prints warnings (example entries, FIRs it can't find, advisories not reviewed for more than 7 days)
   and a size report. The default budget is 30,000 bytes. If the zones don't fit, the simplification
   tolerance goes up step by step, to 50 km at most.
   The output is `pack.json` (a small index) plus `pack-1.json`, `pack-2.json` and so on, each at most
   8 KB. The watch rejects single responses above about 15 KB, so it downloads the parts one by one.
4. **Publish** (see `docs/hosting.md`), then put the printed URL in the app settings.

## Options worth knowing
| Option | Default | |
|---|---|---|
| `--width-km` | 300 | corridor width (150 km each side) |
| `--budget` | 30000 | pack size limit in bytes (all parts) |
| `--part-bytes` | 8000 | max size of one downloaded part |
| `--countries DE PL …` | world | fetch OpenAIP for these countries only |
| `--fir-file` | VATSpy | use your own FIR GeoJSON (`properties.id` = FIR id) |
| `--no-openaip` | | advisories only |
| `--no-conservative` | | don't grow simplified zones outwards |
| `--date 2026-12-08` | today | flight date, for time zones and daylight saving |
| `--places-km` | 500 | cities and landmarks within this distance of the route |
| `--max-cities` / `--max-landmarks` / `--max-river-points` | 250 / 200 / 150 | limits for the places parts |
| `--no-places` | | leave out cities, landmarks, countries and time zones |

## Places, countries and time zones
- **Cities:** population ≥ 250,000 or a capital, within `--places-km` of the route.
- **Landmarks:** mountains, mountain ranges and other regions, lakes, islands, capes, and
  points every 75 km along major rivers. Names are limited to Latin-1 characters and 16 characters,
  with common words abbreviated ("Mtns", "Res.").
- **Countries:** the country below every 10 km along the route. Stretches under 40 km (fjords,
  short hops over water) are merged. Stored as `[[km along the route, "Country"], ...]`.
- **Time zones:** the UTC offset every 25 km along the route on the flight date (`--date`), so
  daylight-saving time is right, plus the destination's offset.
- Places go into their own parts (each ≤ 8 KB) after the zone parts.

## How the geometry works
- The route is made of great-circle legs (origin → waypoints → destination).
- The corridor is the union of a strip around each 50 km route segment plus a disc at each point.
  Longitudes are "unwrapped", so routes across the Pacific stay in one piece.
- Zones are clipped to the corridor. Holes are dropped, which can only make a zone bigger.
- Douglas–Peucker simplification uses a tolerance in km. By default the simplified outline is then
  pushed outwards by the tolerance plus the rounding error, so every point of the real zone stays
  inside: alerts may come slightly early, never late.
- Coordinates are integers in 1/1000° (about 110 m).

## Data and licences
| Data | Source | Licence |
|---|---|---|
| FIR outlines | VATSpy data project `Boundaries.geojson` (community-maintained, **not official**) | CC BY-SA 4.0 |
| Restricted/prohibited/danger | OpenAIP API (`x-openaip-api-key`) | CC BY-NC 4.0, attribution to openaip.net |
| Airport coordinates | OurAirports | public domain |
| Cities, landmarks, countries | Natural Earth | public domain |
| Time zones | timezonefinder (MIT) with timezone-boundary-builder data | ODbL, © OpenStreetMap contributors |
| Conflict-zone advisories | you, from EASA / FAA | – |

Attribution is written into each pack (`src`) and repeated in the app README.
