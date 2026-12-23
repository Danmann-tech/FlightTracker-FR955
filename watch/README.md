# Flight Tracker for Forerunner 955 (Connect IQ watch app)

A passenger's flight tracker: GPS altitude, speed and track; cabin altitude and flight phase from
the barometer; airspace advisory alerts from a zone pack downloaded before departure; nearest
cities and landmarks with window side; position, country, local time, sunrise/sunset;
progress and battery forecast; heart rate and SpO₂. Everything is recorded to a FIT activity.

Device: Forerunner 955 / Solar (`fr955`, API level 5.2). SDK used: Connect IQ SDK 9.3.0.

## Build
You need the Connect IQ SDK (via the SDK Manager) and a developer key. The store links an app to
the key it was first uploaded with, so keep the key safe and use the same one for every upload.

```bash
SDK="$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/<your sdk folder>"
KEY=/path/to/developer_key.der
cd watch
"$SDK/bin/monkeyc" -d fr955 -f monkey.jungle -o bin/FlightTracker.prg -y "$KEY" -w            # debug
"$SDK/bin/monkeyc" -d fr955 -f monkey.jungle -o bin/FlightTracker.prg -y "$KEY" -w -r         # release
"$SDK/bin/monkeyc" -e -f monkey.jungle -o bin/FlightTracker.iq -y "$KEY" -w -r                # store package
```
A new developer key: `openssl genrsa -out key.pem 4096 && openssl pkcs8 -topk8 -inform PEM -outform DER -in key.pem -out key.der -nocrypt`.

## Install
**Private beta on the Connect IQ store (recommended):** only a store install can be configured from
the Garmin Connect app on your phone. Upload `FlightTracker.iq` in the Connect IQ developer
dashboard as a beta app, install it from the store on your phone, and sync the watch.

**Sideload (no phone settings):** connect the watch by USB and copy the release `.prg` to
`GARMIN/APPS/`. The app then runs with its default settings, and you can't set the pack URL. Use
this only for tests.

## Settings (Garmin Connect app › Connect IQ › Flight Tracker › Settings)
| Setting | Default | |
|---|---|---|
| Origin / Destination (ICAO) | EGLL / VHHH | shown before a pack is loaded; the pack's route wins |
| Zone pack URL | – | `https://…/pack.json` from `zonepack publish` (see `docs/hosting.md`) |
| Primary units | ft / kt | or m / km/h |
| First / second warning (min, 0 = off) | 30 / 10 | |
| Alert on entry / exit | on / on | |
| Altitude band margin (ft) | 500 | GPS altitude vs flight levels |
| Update interval (s) | 1 | how often the app's own FIT fields update (1–5); the watch decides how often records are written |
| Map page | off | the watch's maps under the route |
| Takeoff/touchdown detection | off | experimental, uses battery |
| Coordinate format | degrees + decimal minutes | or DMS, or decimal degrees |
| Pages: cities, landmarks, position, local time, progress, you | all on | switch off pages you don't use |

On the watch, Pulse Ox must be on (watch settings) for the SpO₂ value.

## First launch
The app opens with a short disclaimer (four pages, DOWN to go on). START on the last page accepts it,
and BACK leaves the app. It's shown again under hold UP › **About**. The full text is in
`store/disclaimer.md`.

## Before each flight
1. With the iPhone companion app (`ios/README.md`): add the trip, tap **Build pack**. The phone builds
   it on GitHub and sends it to the watch; the setup screen then says "Pack from phone".
   Without the app: build and publish the pack (`tools/zonepack/README.md`, `docs/hosting-actions.md`), then
   with the phone connected hold **UP** › **Download zones**. The setup screen shows the route, the zone
   count and the data date.
3. In a window seat, wait for the GPS bars, then press **START**. Start the app **before takeoff**:
   without GPS it uses the cabin pressure to notice takeoff.

**No GPS at all** (aisle seat): the setup screen says "No GPS yet". If no fix ever comes, the app
estimates the position along the planned route in the zone pack: takeoff from the cabin pressure starting to
change, then typical airliner speeds, and about 230 km before the destination when the cabin starts its
descent. Everything is marked "ROUTE ESTIMATE", GPS altitude shows "---", and airspace notices don't
vibrate. The first real GPS fix ends the estimate.

**Phone GPS relay** (iPhone companion app): the phone sends its GPS every 5 s, with the time each fix
was taken, so the watch can move it forward by the Bluetooth delay. **Position source** (menu, or
Garmin Connect settings) chooses between the two: **Best fix** (default) uses whichever is more
accurate and switches only when the other is clearly better; **Watch first** and **Phone first** keep
to one. **Pause watch GPS** (off by default) turns the watch's GPS off while the phone is clearly better.
The rules are in [docs/phone-protocol.md](../docs/phone-protocol.md#choosing-a-source); the page after
Position shows both sources and their errors. The main page shows "PHONE ±14 m" while the phone is in use, and
records the source in the FIT field `position_source` (0 watch, 1 phone, 2 dead reckoning, 3 route
estimate). If the phone's fixes stop for 30 s you get one "Phone GPS lost" notice. Hold **UP** ›
**Phone GPS relay** asks the phone to start or stop it; **Pack from phone** asks for the trip's saved pack
(works in flight without internet). After **Save & exit**, the watch sends the phone a small trip record
(one sample a minute); it's kept on the watch until the phone has it.

## Buttons
| Button | Data pages | Alert showing |
|---|---|---|
| START (top right) | pause, then Resume / Save / Discard | dismiss (never pauses) |
| BACK (bottom right) | lap marker; on the **track** page: whole route ↔ nearby zoom; on the **map** page: browse mode on/off (the watch's map controls then pan and zoom) | dismiss |
| UP / DOWN (left) | previous / next page | dismiss, then change page |
| hold UP | menu: pack from phone, phone GPS relay, position source, download zones, zone list, alerts on/off, about, save & exit | – |

Pages: Main → Next zone → Track → Cities → Landmarks → Position → Position source → Local time → Progress → You → (Map).

## Testing
**Unit tests** (62, Monkey C `Test` module; the simulator must be running):
```bash
"$SDK/bin/connectiq" &
"$SDK/bin/monkeyc" -d fr955 -f monkey.jungle -o bin/test.prg -y "$KEY" --unit-test
"$SDK/bin/monkeydo" bin/test.prg fr955 -t
```
The tests share Application.Storage with the app in the simulator: download the pack again afterwards.

**Debug start screens:** set `DEBUG_SCREEN` in `source/DebugStart.mc` to open a screen directly with demo
values. The cases are listed there. `DEBUG_PACK_URL` lets the simulator fetch a pack from
`http://127.0.0.1` (debug builds only; untick the simulator's "Use Device HTTPS Requirements").

**Replay a real flight** (GPS, dead reckoning and alerts on the flight's own clock):
```bash
cd tools/adsb2gpx
python3 adsb2gpx.py convert my_flight.csv --gpx my_flight.gpx --replay ../../watch/resources-replay/replay.json --dropout 95+10
python3 adsb2gpx.py expect my_flight.csv --pack /path/to/pack.json      # when the alerts should fire
cd ../../watch      # set DEBUG_SCREEN = 24, then:
"$SDK/bin/monkeyc" -d fr955 -f "monkey.jungle;replay.jungle" -o bin/replay.prg -y "$KEY"
"$SDK/bin/monkeydo" bin/replay.prg fr955
```
The log shows each alert with its flight time, `GPS gap of N min: largest dead-reckoning error
X km`, and a status line every 30 minutes. The GPX file can also be played in the simulator
(Simulation › Activity Data).

## More
`docs/limitations.md` lists the known limitations. `docs/report.md` has the memory, size and timing
measurements. `docs/api-notes.md` has the API facts and what the simulator showed.

Data: zones from your `advisories.yaml` (EASA/FAA), FIR outlines from the VATSpy data project
(CC BY-SA 4.0), restricted areas from OpenAIP (CC BY-NC 4.0), places and countries from Natural
Earth (public domain), time zones from timezone-boundary-builder (ODbL, © OpenStreetMap contributors).
