# Phone ↔ watch messages

The iPhone companion app (`ios/`) and the watch app (`watch/source/Phone.mc`) talk through
Garmin's Connect IQ Mobile SDK, over Bluetooth via Garmin Connect. Every message is a
dictionary of strings and integers with its type in `"t"`. Integers keep messages small and
avoid float rounding.

The watch never waits for the phone: without the app everything works as before.

## Phone → watch

| `t` | Fields | Meaning |
|---|---|---|
| `hi` | `relay` (bool) | Keep-alive, every 30 s while the app runs (and on location updates in the background). The watch answers with `st` and sends any saved trip record. |
| `fx` | `la`, `lo` (1e-5 degree), `ac` (horizontal accuracy, m), optional `sp` (0.1 m/s), `hd` (0.1° true), `al` (m), `va` (vertical accuracy, m), `tm` (when the fix was taken, ms since UTC midnight) | One GPS fix, every 5 s while relaying. The watch moves it forward along `hd` at `sp` by its age (from `tm`; 1 s if missing), drops it if `ac` is 0 or above 2,000 m or it is more than 15 s old, and then uses it or not by the rules under "Choosing a source". Altitude is used only with `va` ≤ 100 m. |
| `p0` | `n` (parts), `ix` (the pack index, as `pack.json`) | Start of a pack. The watch checks it and opens its spare storage slot. |
| `pp` | `i` (1-based), `d` (the part, as `pack-i.json`), `kb` ("4.1 of 6.4 KB") | One pack part. After the last one the watch switches slots. |
| `px` | – | Cancel a pack transfer. The watch keeps its old pack. |

## Watch → phone

| `t` | Fields | Meaning |
|---|---|---|
| `st` | `pos`, `la`, `lo` (1e-5°), `al` (m or null), `sp` (0.1 m/s), `hd` (0.1°), `q` (fix quality 0–4), `src` (0 watch, 1 phone, 2 dead reckoning, 3 route estimate), `own` (s since the watch's own last fix, −1 none), `sm` (source setting: 0 best fix, 1 watch first, 2 phone first), `we`, `pe` (current error estimate of the watch's and the phone's fix, m, −1 none), `gp` (1 = watch GPS paused), `np` (1 = the watch wants phone fixes), `trk` (tracking), `ph` (phase 0 ground, 1 climb, 2 cruise, 3 descent), `cab` (cabin ft), `hr`, `o`, `d`, `pd` (pack data date), `nz` (zones), `bat` (%) | Status, every 10 s while the phone app has been heard from in the last 90 s. Drives the live map and auto relay. |
| `ak` | `i` (0 = index), `ok` (1/0), `m` (reason) | Answer to `p0` and each `pp`. The phone sends the next part only after `ok`. |
| `rq` | `o`, `d` | Menu › Pack from phone: send the saved pack for this route. |
| `rl` | `on` (1/0) | Menu › Phone GPS relay: start or stop the relay. |
| `tr` | `id` (start, epoch s), `k`, `n` (chunk k of n), `h` (header, chunk 0 only), `r` (rows) | Trip record after Save & exit, in chunks of 60 rows. Kept in watch storage until every chunk is delivered. |

Trip header `h`: `o`, `d`, `start`, `end`, `to` (takeoff), `ld` (landing), `km`, `maxFt`, `maxKt`,
`maxCab`, `zones`, `cities`, `countries`, `pd`, `every` (seconds between rows).

Trip rows: four integers per sample (one a minute; on flights over 8 hours the interval doubles):

```
lat * 1e4, lon * 1e4,
a = altFt/10 (13 bits) | cabinFt/10 << 13 (11 bits) | source << 24 (2 bits) | phase << 26 (2 bits)
b = minute (12 bits) | heart rate << 12 (8 bits) | SpO2 << 20 (7 bits)
```

## Choosing a source

The watch's setting **Position source** (menu, or Garmin Connect settings) picks one of:

- **Best fix** (default): whichever is more accurate.
- **Watch first**: the phone only when the watch has no fix (the behaviour before this setting).
- **Phone first**: the phone whenever it sends fixes.

Best fix works like this (`Tracker.mc`):

1. **Errors in metres.** Phone: `ac` plus 3 m for each second of age. Watch: Connect IQ gives
   only a grade, so good ≈ 20 m, usable ≈ 80 m, poor ≈ 300 m (starting guesses, to be tuned from
   real trip records), raised to the smoothed size of its jumps against the track, plus 3 m a second
   since its last fix.
2. **Switching.** A source with no fix for 10 s is unavailable, and the watch leaves it at once.
   Between two working sources it switches only when the other has been under 70 % of the current
   error for 15 s, and at most once a minute.
3. **Agreement.** When both have fixes further apart than 3 × (sum of errors) + 50 m, the one that
   fits the recent track worse counts 4 × worse for 2 minutes.
4. **Pause watch GPS** (setting, off by default): after the phone has been in use under 30 m for
   5 minutes the watch turns its GPS off, turns it on for 2 minutes every 15 minutes, and at once
   if the phone's fixes stop for 20 s. The Garmin Connect map has gaps while it is off; the trip
   record has every position.

The watch's clock gives whole seconds only. To work out a phone fix's age to better than a second,
it compares the wall clock with its millisecond timer at many moments (timer ticks, GPS fixes,
phone messages) and keeps the offset that fits all of them (`UtcClock`).

## Auto relay

The phone starts its relay when the watch is tracking and reports no fix of its own for
2 minutes (`own` ≥ 120, or −1 for 2 minutes). With "Pause when the watch doesn't need it", it
stops sending while the watch reports `np` = 0 (older watch builds: while `own` < 10) and starts
again when that changes. With Best fix the watch reports `np` = 0 only while its own fix is good
(about 20 m), since only then can the phone not do clearly better. To hear the watch while the
screen is locked, the app keeps a low-power location session from 2 hours before departure
(needs "Always" location access).

## Limits not yet measured on a real flight

- How quickly Garmin Connect delivers messages in flight mode, and whether it does so
  reliably with the phone locked.
- The largest message the SDK passes. Pack parts are at most 8 KB of JSON; if a part is
  refused, rebuild with a smaller `--part-bytes`.
