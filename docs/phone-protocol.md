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
| `fx` | `la`, `lo` (1e-5 degree), `ac` (horizontal accuracy, m), optional `sp` (0.1 m/s), `hd` (0.1° true), `al` (m), `va` (vertical accuracy, m) | One GPS fix, every 5 s while relaying. The watch ignores it if it had its own fix in the last 10 s, or if `ac` is 0 or above 2,000 m. Altitude is used only with `va` ≤ 100 m. |
| `p0` | `n` (parts), `ix` (the pack index, as `pack.json`) | Start of a pack. The watch checks it and opens its spare storage slot. |
| `pp` | `i` (1-based), `d` (the part, as `pack-i.json`), `kb` ("4.1 of 6.4 KB") | One pack part. After the last one the watch switches slots. |
| `px` | – | Cancel a pack transfer. The watch keeps its old pack. |

## Watch → phone

| `t` | Fields | Meaning |
|---|---|---|
| `st` | `pos`, `la`, `lo` (1e-5°), `al` (m or null), `sp` (0.1 m/s), `hd` (0.1°), `q` (fix quality 0–4), `src` (0 watch, 1 phone, 2 dead reckoning, 3 route estimate), `own` (s since the watch's own last fix, −1 none), `trk` (tracking), `ph` (phase 0 ground, 1 climb, 2 cruise, 3 descent), `cab` (cabin ft), `hr`, `o`, `d`, `pd` (pack data date), `nz` (zones), `bat` (%) | Status, every 10 s while the phone app has been heard from in the last 90 s. Drives the live map and auto relay. |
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

## Auto relay

The phone starts its relay when the watch is tracking and reports no fix of its own for
2 minutes (`own` ≥ 120, or −1 for 2 minutes). With "Pause when watch has GPS", it stops
sending while `own` < 10 and starts again when that changes. To hear the watch while the
screen is locked, the app keeps a low-power location session from 2 hours before departure
(needs "Always" location access).

## Limits not yet measured on a real flight

- How quickly Garmin Connect delivers messages in flight mode, and whether it does so
  reliably with the phone locked.
- The largest message the SDK passes. Pack parts are at most 8 KB of JSON; if a part is
  refused, rebuild with a smaller `--part-bytes`.
