# Flight Tracker for the Garmin Forerunner 955

A Connect IQ app for passengers on commercial flights, plus the tools that prepare its data.

| Folder | What it is |
|---|---|
| [`watch/`](watch/README.md) | The watch app (Monkey C): tracking, cabin altitude, airspace advisory alerts, cities, landmarks, time, progress, FIT recording |
| [`tools/zonepack/`](tools/zonepack/README.md) | Python: builds the zone pack (advisory zones, restricted areas, cities, landmarks, borders, time zones) and publishes it |
| [`tools/adsb2gpx/`](tools/adsb2gpx/) | Python: converts a Flightradar24/FlightAware CSV to GPX and to a replay file, and works out when alerts should fire |
| [`mockup/`](mockup/index.html) | The approved screen mock-up (open in a browser) |
| [`store/`](store/README.md) | Connect IQ Store kit: description, disclaimer, privacy notice, icons, hero image, screenshots |
| [`docs/`](docs/) | Plan, API notes, hosting, report, limitations |

Before each trip: update `tools/zonepack/advisories.yaml` from the official EASA and FAA pages,
build and publish the pack (from your phone with GitHub Actions: [docs/hosting-actions.md](docs/hosting-actions.md)),
and download it on the watch while the phone is connected.

The advisory file in this repository is an **example**. It is not real data.
