# Flight Tracker companion for iPhone

SwiftUI app (iOS 17+) that goes with the watch app. Built from the mock-up in
[`mockup/companion.html`](../mockup/companion.html).

| Tab | What it does |
|---|---|
| **Trips** | Upcoming flights: from, to, via, departure, seat and aircraft, corridor width. **Build pack** makes the pack on the phone in a few seconds (works offline) and sends it to the watch in parts, then downloads the trip's detailed map. A 3D globe shows the route. Optionally a trip can be built with the GitHub workflow instead. Seat screen: window side, what you'll see on each side and when, where the sun is. **Past**: flights the watch sent after Save & exit, with totals. |
| **Live** | Offline map that follows the aircraft (track up or north up, pinch to zoom, drag to pan). Position from the phone's GPS while relaying, otherwise from the watch every 10 s. Zones in orange with the same calm wording as the watch; a shaded band when the position is only a route estimate. |
| **Relay** | Sends the iPhone's GPS to the watch every 5 s when the watch can't see the sky. Searching, relaying and paused states, accuracy ring, battery used, Lock Screen Live Activity. Shows which source the watch is using (its own GPS or this phone), both errors, and how the flight has been split. Each fix carries the time it was taken. **Auto relay** starts it by itself when the watch has had no fix for 2 minutes. |
| **Live** (globe) | The same Live tab can show a 3D globe: NASA day and night images with the day/night line for now, the route, the flown track, the aircraft, and the names of the airports and the biggest cities on the way. **Past** shows every saved flight on a globe. |
| **Settings** | Watch (Garmin Connect's device picker), advisories list, detailed maps, built-in data, optional GitHub build (repository, token, pack URL), relay options, demo mode. |

Past trip pages: map coloured by position source (Apple Maps), photos taken between takeoff and
landing placed on the map (read-only Photos access, nothing uploaded), altitude and cabin, heart rate
and SpO₂ charts, cities passed with side, share card image and GPX export.

## Open and run

1. Install Xcode 15.2 or later. Open `ios/FlightTracker.xcodeproj`. Xcode downloads Garmin's
   **Connect IQ SDK** package (`https://github.com/garmin/connectiq-companion-app-sdk-ios`) on first open.
2. Signing: the bundle IDs (`com.danmanntech.flighttracker`, and `….widgets` for the Live Activity
   extension) and the team are set in `tools/gen_project.py`. To use another team or ID, change
   `BUNDLE_ID` and `TEAM` there and run it again; the two targets must never share an ID.
3. Run on your iPhone (Garmin Connect must be installed and paired with the watch). In the app:
   Settings › **Choose another watch** opens Garmin Connect; pick the Forerunner 955.
4. Allow location **Always** (Settings › GPS relay › Allow location, twice) so the relay keeps running
   with the screen locked.

A free Apple ID gives a build that runs for 7 days; TestFlight and the App Store need the Apple
Developer Program ($99 a year).

**Demo mode.** In the iOS simulator, in a build without the Garmin package, or with Settings › Demo mode,
the app uses a simulated watch that flies Canberra–Melbourne ten times faster than real time with a
bundled pack and offline map. Settings › Demo watch: start and end a flight, switch the watch's GPS off
to see auto relay start.

## Building packs on the phone

Nothing to set up. The app carries the world data (cities, landmarks, rivers, countries and time zones on a
0.25° grid, a simplified world map, NASA globe images; about 5 MB, made by `ios/tools/make_world.py`) and
builds packs with `FlightKit/PackMaker`, which follows the Python builder's rules (tests compare the two).
Conflict-zone advisories come from `zones.json`, which the GitHub Actions publish from
`tools/zonepack/advisories.yaml` (every pack build, and the **Publish advisories** workflow whenever the file
changes). The phone downloads it when online and keeps it for building offline; the trip screen says how
old it is. **Restricted areas**: with a free OpenAIP API key (openaip.net) in Settings › Packs, the app
downloads all restricted, danger and prohibited areas at most once a week (kept for offline builds) and adds
those near the route. Like the Python builder it keeps the zones within 30 KB for the watch: it simplifies
the outlines and, if still too big, leaves out the areas furthest from the route (the trip screen says how
many). The key stays in the Keychain and goes only to OpenAIP.

**Detailed maps**: after a pack is sent, the app downloads NASA imagery for the trip from GIBS. **Standard**:
Blue Marble along the route (±400 km, about 600 m per pixel) and Landsat around both airports (±100 km, about
40 m per pixel); about 30 MB for a long-haul trip, 20 MB for a short one. **Sharp** adds the 40 m Landsat for
100 km either side of the whole route: about 30 MB more for Sydney–Melbourne, 130 MB for Sydney–Singapore, 580 MB
for London–Hong Kong. Choose it on the trip screen; new trips start with your last choice. Sharp imagery comes as
1024 px blocks from the GIBS map service (WMS), in flying order, so a part-finished download is sharp from the
departure airport onwards. It dates from about 2000 and skips open sea (`Resources/World/land.bin`).
iOS downloads everything in the background, so it
continues with the app closed or the phone locked (swiping the app away pauses it until it's opened again).
Wi-Fi only unless allowed in Settings; deleted a week after the
flight. The live map draws it under the outlines.

## Optional: GitHub build (once)

Not needed any more; it remains for building with your repository's own OpenAIP key and data. The app starts the same workflow as `docs/hosting-actions.md`, so
set that up first. Then in Settings, under GitHub build:

- **Repository**: `your-name/FlightTracker-FR955`.
- **Access token**: github.com › Settings › Developer settings › Fine-grained tokens › Generate.
  Repository access: only this repository. Permissions: **Actions: Read and write** (Metadata read is
  added automatically). Nothing else. The token stays in the iPhone's Keychain (this device only).
- **Pack URL**: from the workflow's summary page, `https://your-name.github.io/FlightTracker-FR955/<PACK_TOKEN>/pack.json`.

A GitHub build takes about 2 minutes. Pages may serve the previous pack for a few minutes afterwards; the app
checks the route and build time and waits. Packs stay on the phone, so you can send them again in flight.

## Code

| Path | |
|---|---|
| `FlightKit/` | Swift package with everything testable on a Mac: geometry, pack and map parsing, watch messages, trip records, seat maps, sun, view planner, zone look-ahead, GPX. `swift test --package-path ios/FlightKit` (16 tests). |
| `Companion/Model/` | `AppModel` (watch messages, auto relay, pack build/send, trip import), `Store` (JSON files in Application Support), demo data. |
| `Companion/Services/` | `WatchLink` (Connect IQ SDK and the simulated watch), `PackBuilder` (GitHub API and Pages), `TileStore` and `TileDownloader` (detailed map imagery, background downloads), `Relay` (Core Location, Live Activity), `Keychain`. |
| `Companion/Resources/World/` | Built-in world data (`ios/tools/make_world.py`). |
| `Companion/Views/` | The screens. `MapCanvas` draws the offline map. |
| `Widgets/` | Live Activity extension. |
| `Shared/` | Types used by the app and the extension. |
| `tools/gen_project.py` | Writes `FlightTracker.xcodeproj`. Run it after adding or removing files. |
| `tools/make_airports.py` | Rebuilds `Companion/Resources/airports.json` from OurAirports (public domain). |

Build check without the Garmin package (used during development):

```bash
python3 ios/tools/gen_project.py --no-connectiq --name FlightTrackerNoSDK
```

```bash
xcodebuild -project ios/FlightTrackerNoSDK.xcodeproj -scheme FlightTracker -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The watch app id is in `Companion/Services/WatchLink.swift` (`WatchApp.id`). It must match
`watch/manifest.xml`: change both if you give the watch app a new id for a new store listing.

## Not yet verified

- Nothing has run on a real iPhone or in the simulator yet: the app (with Garmin's SDK) compiles for
  both, and the shared logic has unit tests, but no screen has been looked at on a device, and the
  link to the watch hasn't exchanged a message with a real Forerunner.
- Garmin Connect delivering messages in flight mode, message size limits and background delivery: see
  `docs/phone-protocol.md`.
