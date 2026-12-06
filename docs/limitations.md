# Known limitations

To be completed in stage 7. So far:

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
