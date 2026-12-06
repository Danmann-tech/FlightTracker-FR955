# Plan

## Project structure
```
flight-tracker/
├── watch/                          Connect IQ project (fr955)
│   ├── manifest.xml                permissions: Positioning, Sensor, SensorHistory,
│   │                               Communications, Fit, FitContributor
│   ├── monkey.jungle
│   ├── resources/                  strings, settings.xml, properties.xml, drawables
│   └── source/
│       ├── App.mc                  lifecycle, state
│       ├── Tracker.mc              GPS listener, distance, dead reckoning
│       ├── Cabin.mc                pressure → cabin altitude, phase detector
│       ├── ZonePack.mc             download, Storage, parsing
│       ├── Geo.mc                  great circle, ray casting, look-ahead (no allocation in hot path)
│       ├── Alerts.mc               state machine, hysteresis, vibration
│       ├── Recorder.mc             ActivityRecording + FitContributor fields
│       ├── views/                  Setup, Main, NextZone, Track, Map (optional, MapView), Alert, delegates
│       └── test/                   (:test) geometry + alert tests
├── tools/
│   ├── zonepack/                   Python package (build pack, tests, advisories.example.yaml)
│   └── adsb2gpx/                   FlightAware/FR24 CSV → GPX with altitude, dropout injection
├── mockup/index.html               Step 0 mock-up
└── docs/                           api-notes.md, hosting.md, limitations.md
```

## Stages (one commit each)
0. Mock-up: iterate until approved. ← **now**
1. `zonepack`: geometry core + tests (great circle, corridor clip, Douglas–Peucker, size budget).
2. `zonepack`: data sources (advisories.yaml, FIR polygons, OpenAIP), pack output, size report, hosting doc.
3. Watch skeleton: views and navigation matching the mock-up, with fake data.
4. Tracking: GPS, cabin altitude, phase, dead reckoning, FIT recording with developer fields.
5. Zone pack download and storage on the watch.
6. Alerts: point-in-polygon, look-ahead, altitude band, hysteresis, Monkey C unit tests.
7. Simulator testing: ADS-B CSV → GPX, dropout replay, memory and pack-size report, limitations list.

## Pack format (proposal)
Coordinates are integers in 1/1000° (≈110 m, finer than the simplification tolerance),
as flat `[lat,lon,lat,lon,…]` arrays to keep JSON parsing light on the watch.
Size budget: ≤ 30 KB JSON and ≤ ~2,500 vertices in total, measured in the simulator in stage 5.
If one response is too large (`-402`/`-403`), the pack is split into an index and parts.

## Decisions (2026-12-05)
- Mock-up v2 approved, including the button layout: START never pauses while an alert is showing, BACK = lap.
- Track view (drawn) is the default page; the map page (MapView) is an option, off by default.
- Install: **private beta on the Connect IQ store**, so origin, destination and pack URL are
  phone settings in Garmin Connect. The pack also carries its route, and the watch warns if
  the two don't match.
- Hosting: **GitHub Pages under a long random path** (unlisted, but not secret).
- FIR polygons: **VATSpy `Boundaries.geojson`** (CC BY-SA 4.0, community-maintained). The tool
  reports every FIR in `advisories.yaml` that it can't find.
- OpenAIP: **personal, non-commercial use** (CC BY-NC 4.0). The attribution goes in the pack and the README.
  The API key is read from the `OPENAIP_API_KEY` environment variable.
- 2026-12-06: mock-up v5 approved: window side, landmarks, country below, local time and sun,
  progress with battery forecast, "You" page (heart rate, SpO2), halfway toast, flight summary.
  These became **stage 7**; real-track testing moved to **stage 8**.
- 2026-12-06: no attitude indicator (a wrist-worn IMU can't measure the aircraft's pitch and roll).
  Instead: **nearest-cities page, list layout** (mock-up v4) and a **position page**.
  Page order: Main → Next zone → Track → Cities → Position → (Map).
