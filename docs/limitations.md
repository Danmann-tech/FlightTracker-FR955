# Known limitations

## Not possible on the watch (found while building)
- **No attitude indicator:** the watch's motion sensors measure your wrist, not the aircraft, and in
  a coordinated turn they read "level" anyway.
- **FIT logging interval:** apps can't set it. The watch writes records every second or with Smart
  Recording (its own setting). The 1–5 s setting only controls how often the app's own fields update.
- **Text in per-second FIT records:** not allowed, so the zone is recorded as a number. The id list is
  in the session summary.
- **Vibration patterns:** Forerunners play single pulses only. Each alert is one pulse.
- **One download ≤ ~15 KB:** larger responses fail (-402). Packs are split into parts of ≤ 8 KB.
- **Settings from the phone** need a store install (a private beta counts). A sideloaded app runs with its defaults.

## GPS, altitude and cabin
- **GPS needs a window seat.** Expect weak fixes and dropouts. Altitude is used only from a 3-D fix.
- **GPS altitude is geometric.** Flight levels are pressure altitudes, so they differ by up to
  several hundred feet (hence the band margin).
- **Cabin altitude is the cabin's pressure altitude** (ISA), not the aircraft's altitude.
  The flight phase comes from its trend, which needs about 30 s to change. Phases are guesses
  when the cabin pressure barely changes on short or low flights.
- **Dead reckoning** keeps the last track and ground speed. A turn during a GPS gap is not followed.
  In the replay, a 12-minute gap on a straight leg gave the error reported in `report.md`.
- **Takeoff/touchdown detection** (off by default) uses fixed accelerometer thresholds. Since the
  first field test (a false "touchdown" during descent), a jolt only counts once it's confirmed: touchdown needs
  the ground speed to drop below 80 kt within 90 s (or, without GPS, the phase to become ground);
  takeoff needs 140 kt or the climb phase within 2 min. The lap is added when the event is confirmed.

## Alerts
- **Look-ahead follows the current track** as a great circle for up to 2 hours. It does not
  know the planned route's turns, so a turn can change the times or the zones ahead. Times are
  refreshed about every 10–20 s.
- **Small zones can be missed by the look-ahead.** Samples are about 5 km apart for the first
  35 min, then about 20 km. Entry and exit detection at the current position is not affected.
- **Hysteresis:** "entering" needs 0.5 km inside the outline, and "left" needs 2 km outside. A
  route that runs along a boundary gives at most one entry and one exit.
- **Altitude bands:** GPS altitude is compared with the band ± the margin (default 500 ft),
  because flight levels are pressure altitudes. AGL ceilings get 5,000 ft extra because terrain
  height is unknown. While climbing or descending, the band check uses the current altitude.
  Leaving a band vertically does not trigger a "left area" alert.
- **Entry alert:** the exit time is not known at the moment of entry. It appears on the
  next-zone page a few seconds later.
- **Unknown altitude** (no 3-D fix yet) is treated as "in band".
- **Simplified outlines** are pushed outwards by the simplification tolerance, so alerts can
  come slightly early, never late.

## Places, time and body (stage 7)
- **"Ahead"** means within ±30° of the current track and 20–1,500 km away. **Window side** comes
  from the bearing relative to the track. It assumes you face forward, and it doesn't account for wing or engine blocking the view.
- **Country below and next border** use the planned route: off the route, the watch uses the
  nearest point on it. Border times assume the current ground speed.
- **Local time** uses the UTC offsets along the planned route for the flight date given to the
  tool. Over the sea it uses the nautical time zone.
- **Sunrise/sunset** follows the current track and speed for up to 16 h, includes the lower
  horizon at altitude, and is recalculated every minute.
- **Battery forecast** needs at least 10 minutes of data, from the drain over the last hour.
- **SpO₂** comes from the watch's own Pulse Ox history: it shows only when Pulse Ox is on in the
  watch's settings, and it's at most 2 hours old. Heart rate is the watch's optical sensor.
- **Cities passed** counts cities that were the nearest one within 100 km.

## Data
- **Advisories are only as good as your `advisories.yaml`.** Update it from the official EASA/FAA
  pages before every trip; the watch shows the date you entered as "Data".
- **FIR outlines come from VATSpy** (community-maintained, not official). The tool reports FIRs it
  can't find.
- **Restricted, prohibited and danger areas** come from OpenAIP and are not official either, and they
  don't include activation times or NOTAMs.
- **Cities and landmarks** come from Natural Earth at the 1:10m scale: "major" means a population of at
  least 250,000 or a capital. Rivers are points every 75 km. Names are Latin-1, ≤ 16 characters.

## Not yet verified on a real watch
- **Downloads** were tested in the simulator over localhost only. The phone path (Garmin Connect as
  proxy, BLE) may have a lower size limit. If it does, use a smaller `--part-bytes`.
- **Screens** were checked by layout in the mock-up and run without errors in the simulator, but
  they haven't been looked at on the device. Watch for missing characters and text near the edge.
- **Map page** (optional): it's not verified whether several outlines and the header drawn over the
  map show as intended.
- **Heart rate, SpO₂, barometer and battery drain** need the real sensors. The simulator provides none of them.
- **The replay test flight is synthetic.** Run the replay with your own Flightradar24/FlightAware
  export (see `watch/README.md`).

## After the first field test (December 2026)
- **Route estimate without GPS** assumes the planned route and a typical speed profile (160 kt rising to 450 kt
  over 20 min, 300 → 150 kt in the descent). Holding patterns, delays, wind and route changes aren't
  known, so mid-flight errors of 100 km or more are normal. It needs the app started before takeoff,
  because takeoff is detected from the cabin pressure. Airspace notices don't vibrate on a route estimate.
- **Map browse mode** uses the watch's own map controls. While browsing, UP/DOWN belong to the map,
  so press BACK first to change page.
