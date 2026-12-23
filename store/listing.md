# Connect IQ Store listing

Text to paste into the Connect IQ developer dashboard
(https://apps.garmin.com/en-US/developer/upload). Step-by-step: [UPLOAD.md](UPLOAD.md).

## App name
**Flight Tracker** (the name on the watch; `watch/resources/strings/strings.xml`).
Store title suggestion: **Flight Tracker – for passengers**. Don't use "Garmin" in the name.

## Type and category
Device app (watch app). Category: Travel / Navigation (pick the closest one the dashboard offers).

## Price
Free. No purchases or subscriptions.

## Compatible devices
Forerunner® 955 / Solar.

## Short description
A flight companion for airline passengers: GPS altitude and speed, cabin altitude, nearest
cities and landmarks with window side, local time and sunset, progress, and calm notices for
airspace advisory areas from a zone pack you prepare before departure. Optional iPhone
companion for aisle seats.

## Description

> WARNING: The app is intended only as an in-flight aid and should not be used as a primary
> information source. If the app contains a barometric altimeter, it will not function in a
> pressurized aircraft and should not be used in a pressurized aircraft.

Flight Tracker is for **passengers** on commercial flights. Run it from a window seat with the
watch in flight mode (GPS works without a phone or internet).

**What it shows**
- GPS altitude, ground speed, true track and fix quality. When GPS is lost, the position is
  estimated from the last track and speed and marked as an estimate.
- Cabin altitude from the barometer: in a pressurized cabin this is the **cabin's** pressure
  altitude (typically 6,000–8,000 ft), not the aircraft's. Its trend gives the flight phase.
- The route flown and planned, with a nearby zoom; optionally on the watch's own maps.
- The nearest cities and landmarks with distance and which window to look out of.
- Your position, the country below and the next border.
- Local time below, arrival time, and the next sunrise or sunset at your altitude.
- Progress, distance and time to go, and a battery forecast.
- Heart rate and SpO2, for information only.
- A summary, and a FIT activity with extra fields (GPS and cabin altitude, phase, zone, position source).
- No GPS at all (aisle seat): an estimate along the planned route, marked as such.

**Airspace advisory notices (optional)**
Before departure you can load a "zone pack" with areas covered by conflict-zone advisories (for
example EASA or FAA) and restricted areas along your route. The watch then shows factual notices
with one vibration: 30 and 10 minutes before an area, on entry and on exit, with the source and the
date of the data. These notices are informational. They depend entirely on the data you prepared,
may be incomplete or out of date, and say nothing about the safety of your flight. Without a zone
pack the app works as a tracker.

**iPhone companion (optional)**
A free iPhone app (you build it with Xcode from the project page; it is not in the App Store) sends
the zone pack to the watch in one tap and relays the iPhone's GPS when you're not at a window. The
watch app works fully without it.

**What you need**
- A Forerunner 955 / Solar, and a window seat for GPS (or the iPhone companion).
- For zone packs, cities, landmarks and time zones: free tools and instructions at
  https://github.com/Danmann-tech/FlightTracker-FR955. The iPhone companion app builds packs on the phone (or with
  GitHub Actions) and sends them to the watch before departure.
- For SpO2: Pulse Ox on. For the map page: maps for the region on the watch.

**Limitations**
- GPS needs a view of the sky. Estimated positions don't follow turns.
- GPS altitude differs from flight levels by up to several hundred feet.
- Notices look ahead along your current track, not the airline's planned route.
- A long flight with GPS uses a lot of battery: check the forecast.
- Full list: https://github.com/Danmann-tech/FlightTracker-FR955/blob/main/docs/limitations.md

**Data sources**
Your own advisory list (from EASA/FAA); FIR outlines: VATSpy data project (CC BY-SA 4.0);
restricted areas: OpenAIP (CC BY-NC 4.0); places and countries: Natural Earth (public domain);
time zones: timezone-boundary-builder (ODbL, © OpenStreetMap contributors).

Not affiliated with or endorsed by Garmin, EASA, the FAA or any airline.

Privacy: https://github.com/Danmann-tech/FlightTracker-FR955/blob/main/store/privacy.md

Support: https://github.com/Danmann-tech/FlightTracker-FR955/issues

## What's new (version 1.0.0)
First release.

## Permissions (shown by the store; why the app needs each)
| Permission | Why |
|---|---|
| Positioning | GPS position, altitude, speed and track |
| Sensor | barometer (cabin altitude), heart rate, optional accelerometer |
| Sensor history | latest SpO2 reading from the watch's Pulse Ox |
| Communications | downloading your zone pack through the Garmin Connect app, and messages with the optional iPhone companion app (packs, relayed GPS, trip record) |
| Fit, FitContributor | recording the flight as an activity with extra fields |

## Links (dashboard fields)
| Field | Value |
|---|---|
| Website / project | https://github.com/Danmann-tech/FlightTracker-FR955 |
| Privacy policy | https://github.com/Danmann-tech/FlightTracker-FR955/blob/main/store/privacy.md |
| Support | https://github.com/Danmann-tech/FlightTracker-FR955/issues |

## Images
See `store/assets/` and `store/README.md`.
