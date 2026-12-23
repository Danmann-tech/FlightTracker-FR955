# Flight Tracker companion for iPhone

SwiftUI app (iOS 17+) that goes with the watch app. Built from the mock-up in
[`mockup/companion.html`](../mockup/companion.html).

| Tab | What it does |
|---|---|
| **Trips** | Upcoming flights: from, to, via, departure, seat and aircraft, corridor width. **Build pack** runs the repository's GitHub workflow, downloads the pack and its offline map, and sends it to the watch in parts. Seat screen: window side, what you'll see on each side and when, where the sun is. **Past**: flights the watch sent after Save & exit, with totals. |
| **Live** | Offline map that follows the aircraft (track up or north up, pinch to zoom, drag to pan). Position from the phone's GPS while relaying, otherwise from the watch every 10 s. Zones in orange with the same calm wording as the watch; a shaded band when the position is only a route estimate. |
| **Relay** | Sends the iPhone's GPS to the watch every 5 s when the watch can't see the sky. Searching, relaying and paused states, accuracy ring, battery used, Lock Screen Live Activity. Shows which source the watch is using (its own GPS or this phone), both errors, and how the flight has been split. Each fix carries the time it was taken. **Auto relay** starts it by itself when the watch has had no fix for 2 minutes. |
| **Settings** | Watch (Garmin Connect's device picker), GitHub repository, token (Keychain), pack URL, relay options, demo mode. |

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

## Pack builder setup (once)

The app starts the same workflow as `docs/hosting-actions.md`, so set that up first. Then in Settings:

- **Repository**: `your-name/FlightTracker-FR955`.
- **Access token**: github.com › Settings › Developer settings › Fine-grained tokens › Generate.
  Repository access: only this repository. Permissions: **Actions: Read and write** (Metadata read is
  added automatically). Nothing else. The token stays in the iPhone's Keychain (this device only).
- **Pack URL**: from the workflow's summary page, `https://your-name.github.io/FlightTracker-FR955/<PACK_TOKEN>/pack.json`.

Build pack takes about 2 minutes. Pages may serve the previous pack for a few minutes afterwards; the app
checks the route and build time and waits. Packs stay on the phone, so you can send them again in flight.

## Code

| Path | |
|---|---|
| `FlightKit/` | Swift package with everything testable on a Mac: geometry, pack and map parsing, watch messages, trip records, seat maps, sun, view planner, zone look-ahead, GPX. `swift test --package-path ios/FlightKit` (16 tests). |
| `Companion/Model/` | `AppModel` (watch messages, auto relay, pack build/send, trip import), `Store` (JSON files in Application Support), demo data. |
| `Companion/Services/` | `WatchLink` (Connect IQ SDK and the simulated watch), `PackBuilder` (GitHub API and Pages), `Relay` (Core Location, Live Activity), `Keychain`. |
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
