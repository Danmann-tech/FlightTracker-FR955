# Connect IQ Store listing

Text to paste into the Connect IQ developer dashboard
(https://apps.garmin.com/en-US/developer/upload). Fields in angle brackets are yours to fill in.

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
airspace advisory areas from a zone pack you prepare before departure.

## Description

> WARNING: The app is intended only as an in-flight aid and should not be used as a primary
> information source. If the app contains a barometric altimeter, it will not function in a
> pressurized aircraft and should not be used in a pressurized aircraft.

Flight Tracker is for **passengers** on commercial flights. Run it from a window seat with the
watch in flight mode (GPS works without a phone or internet).

**What it shows**
- GPS altitude (ft and m), ground speed (kt and km/h), true track and GPS fix quality. When the
  GPS signal is lost, the position is estimated from the last track and speed and clearly marked
  as an estimate.
- Cabin altitude from the watch's barometer. In a pressurized cabin this is the **cabin's**
  pressure altitude (typically 6,000–8,000 ft), not the aircraft's altitude. The app uses its trend
  to show the flight phase (ground, climb, cruise, descent).
- A track view of the route flown and planned. An optional page puts it on the watch's own maps.
- The nearest major cities and landmarks, with distance, direction and which side of the aircraft to look
  out of, and the next one ahead.
- Your position in degrees and minutes, the country below and the next border on the planned route.
- Local time below, arrival time in destination time, and the next sunrise or sunset at your altitude.
- Flight progress, distance and time to go, and a battery forecast.
- Heart rate and blood oxygen (SpO2) next to the cabin altitude, for information only.
- A summary after you save, and a FIT activity in Garmin Connect with extra fields (GPS altitude,
  cabin altitude, flight phase, zone).

**Airspace advisory notices (optional)**
Before departure you can load a "zone pack" with areas covered by conflict-zone advisories
(for example EASA Conflict Zone Information Bulletins or FAA notices) and restricted areas along
your route. The watch then shows factual notices with one vibration: 30 and 10 minutes before an
area, on entry and on exit, with the source and the date of the data. These notices are
informational. They depend entirely on the data you prepared, they may be incomplete or out of date,
and they say nothing about the safety of your flight. Airlines and air traffic control use
official, current information. Without a zone pack the app works as a tracker.

**What you need**
- A Forerunner 955 / Solar, and a window seat for GPS reception.
- For the zone pack, cities, landmarks and time zones: a computer with Python to build the pack (free
  tools and instructions: <your project URL>), a web host for the file (for example GitHub Pages),
  and the Garmin Connect app on a connected phone to download it before departure. The pack URL is
  set in the app's settings in Garmin Connect.
- For SpO2: Pulse Ox switched on in the watch's settings.
- For the optional map page: maps installed on the watch for the region.

**Limitations**
- GPS needs a view of the sky. Expect gaps away from the window. Estimated positions don't follow turns.
- GPS altitude differs from flight levels (pressure altitude) by up to several hundred feet.
- The app looks ahead along your current track, not the airline's planned route.
- Battery: GPS for a long flight uses a lot of battery. Check the battery forecast on the progress page.
- Full list: <your project URL>/docs/limitations.md

**Data sources**
Your own advisory list (from EASA/FAA), FIR outlines from the VATSpy data project (CC BY-SA 4.0),
restricted areas from OpenAIP (CC BY-NC 4.0), cities, landmarks and countries from Natural Earth
(public domain), time zones from timezone-boundary-builder (ODbL, © OpenStreetMap contributors).

Not affiliated with or endorsed by Garmin, EASA, the FAA or any airline.

Privacy: <your privacy notice URL> · Support: <your support email or issue tracker URL>

## What's new (version 1.0.0)
First release.

## Permissions (shown by the store; why the app needs each)
| Permission | Why |
|---|---|
| Positioning | GPS position, altitude, speed and track |
| Sensor | barometer (cabin altitude), heart rate, optional accelerometer |
| Sensor history | latest SpO2 reading from the watch's Pulse Ox |
| Communications | downloading your zone pack through the Garmin Connect app |
| Fit, FitContributor | recording the flight as an activity with extra fields |

## Images
See `store/assets/` and `store/README.md`.
