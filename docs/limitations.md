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
