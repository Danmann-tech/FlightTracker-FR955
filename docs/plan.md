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
