# Flight Tracker for the Garmin Forerunner 955

A Connect IQ app for passengers on commercial flights, plus the tools that prepare its data.

| Folder | What it is |
|---|---|
| [`watch/`](watch/README.md) | The watch app (Monkey C): tracking, cabin altitude, airspace advisory alerts, cities, landmarks, time, progress, FIT recording |
| [`ios/`](ios/README.md) | iPhone companion app (SwiftUI): trips, one-tap packs, GPS relay for aisle seats, live map, past trips with photos and charts |
| [`tools/zonepack/`](tools/zonepack/README.md) | Python: builds the zone pack (advisory zones, restricted areas, cities, landmarks, borders, time zones) and publishes it |
| [`tools/adsb2gpx/`](tools/adsb2gpx/) | Python: converts a Flightradar24/FlightAware CSV to GPX and to a replay file, and works out when alerts should fire |
| [`mockup/`](mockup/index.html) | The approved screen mock-ups: watch (`index.html`) and iPhone companion (`companion.html`) |
| [`store/`](store/README.md) | Connect IQ Store kit: description, disclaimer, privacy notice, icons, hero image, screenshots |
| [`docs/`](docs/) | Plan, API notes, hosting, report, limitations |

Before each trip: update `tools/zonepack/advisories.yaml` from the official EASA and FAA pages,
and push (the **Publish advisories** workflow updates the list the iPhone app uses), then build the pack and send it
to the watch: one tap in the iPhone app, built on the phone ([ios/README.md](ios/README.md)), or
from the GitHub app with [docs/hosting-actions.md](docs/hosting-actions.md) and **Download zones** on the watch.
Messages between the phone and the watch: [docs/phone-protocol.md](docs/phone-protocol.md).

The advisory file in this repository is an **example**. It is not real data.
