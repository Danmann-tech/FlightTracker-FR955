# Memory, size and timing report (fr955)

Measured in the Connect IQ simulator (SDK 9.3.0, device `fr955`), December 2026.
Device limits come from the SDK's device files (see `api-notes.md`).

## Memory (watch app limit 768 KB = 786,432 B; the simulator reports 781,880 B total)

| Situation | Used memory |
|---|---|
| App started, no pack | ~44 KB |
| Small pack (3 zone pieces) | ~50 KB |
| 40-zone stress pack (1,692 vertices) | 85–102 KB |
| Real London–Hong Kong pack: 433 places, no zones | 115 KB |
| 40 zones + 433 places, right after download | 173 KB |
| Same, peak during a 10.8 h replay | **183 KB (24 % of the limit)** |

## Pack size

| Pack | Index | Parts (each ≤ 8 KB) | Total | Content |
|---|---|---|---|---|
| EGLL–VHHH, example advisories | 1.9 KB | 8.0 + 5.4 KB | 15 KB | 0 zones, 219 cities, 214 landmarks |
| EGLL–OMDB via waypoints (replay test) | 1.5 KB | 2.3 + 8.0 + 3.9 KB | 16 KB | 4 zone pieces (156 vertices), 392 places |
| Stress: every FIR on EGLL–VHHH | 2.0 KB | 6 parts, max 8.0 KB | 40 KB | 45 zone pieces (1,692 vertices), 433 places |

| Limit | Value | Our worst case |
|---|---|---|
| One web response (measured: 14.5 KB works, 18.6 KB fails with -402) | ~15 KB | 8 KB per part |
| One stored value (Application.Storage) | 32 KB | 8 KB |
| App storage in total | 10 MB | ~40 KB (×2 during a download: the old pack stays until the new one is complete) |
| Zone budget (tool default) | 30 KB of zone JSON | 25.7 KB (stress, at 0.1 km tolerance) |

## Timing (watchdog: 240,000 instructions per callback)

| Work | Time in the simulator | How it stays safe |
|---|---|---|
| Alert look-ahead | ≤ 97 ms per tick (40 zones) | at most 2,000 vertex checks per tick, resumed next tick |
| Nearest cities / landmarks (433 places) | 50–75 ms | on different ticks, every 5 s |
| Sunrise/sunset search | ~10 ms | once a minute |
| Track view with 1,700 outline vertices | — | outlines thinned to 2 px; projection in its own frame |

Replays: 10.8 h EGLL–VHHH (40 zones + places) and 6.7 h EGLL–OMDB (ADS-B replay with GPS
dropouts) ran without watchdog trips.

## FIT file

| Message | Developer fields | Bytes (limit 256 per message per app) |
|---|---|---|
| Record | gps_altitude, cabin_altitude, flight_phase, zone_index, position_estimated | 12 |
| Session | zone_ids (160), zone_data_date (12), max_gps_altitude, zones_entered, cities_passed, countries | 181 |

## Code size
Release build (`.prg`): 63.8 KB (the replay code and track are only in replay builds). Debug builds
are larger (debug information, demo screens).

## ADS-B replay with GPS dropouts (stage 8)
Track: `tools/adsb2gpx/samples/sample_egll_omdb.csv`, a **synthetic** 6.7 h London–Dubai flight in
Flightradar24 format (climb, step climb, descent, five turns), converted with `adsb2gpx convert
--dropout 200+12 --dropout 300+3`. Pack: EGLL–OMDB via the same waypoints, example advisories.
Replayed through the app's own tracker, dead reckoning and alert engine (`replay.jungle`), 10 s steps.

| Event | Expected (`adsb2gpx expect`) | Watch replay |
|---|---|---|
| EXAMPLE-EASA-1 (Baghdad FIR, all levels): 30-min warning | 236:30 | 236:20 |
| 10-min warning | 256:30 | 256:20 |
| Entry | 266:30 | 266:30 |
| Exit | 331:50 | 332:10 (2 km hysteresis) |
| EXAMPLE-FAA-1 (Tehran FIR, SFC–FL260): warnings | none (above the band at warning time) | none |
| Entry (while descending into the band) | 378:10 | 378:10 |
| Exit | 386:40 | 387:20 |
| GPS lost (gaps start at 200:00 and 300:00) | 30 s after the last fix | 200:20, 300:20; "GPS restored" at 212:00 and 303:00 |
| Dead-reckoning error | – | 0.5 km after 12 min, 0.4 km after 3 min |

The dead-reckoning errors are small because both gaps fall on straight legs of a synthetic track.
In a real flight a turn during a gap isn't followed, so the error grows quickly after a turn. That wasn't measured here.

Also seen in the replay: the country below (United Kingdom › Belgium › Germany › Austria › Serbia ›
Bulgaria › Turkey › Iraq › water › UAE), UTC offsets from +0 to +3:30 (Iranian waters) and
+4, sunset predicted along the track, the nearest city with its side (e.g. Istanbul 7 km left,
Baghdad 45 km left), 2 zones entered, 39 cities passed, 12 countries, and peak memory 150 KB.

## After the first field test (December 2026)
Field test, two flights: CBR–MEL (A220-300, aisle seat: no GPS all flight) and MEL–CBR (737-800,
window seat: full GPS all flight; data looked accurate). Changes and checks:

- **False "touchdown" during descent:** jolts now need confirmation (see limitations). 5 unit tests.
- **No-GPS route estimate**, replayed on the synthetic EGLL–OMDB flight with GPS off for the whole flight and
  cabin pressure from a typical schedule. Takeoff was found from the cabin climb. The error grew to ~200–250 km after
  4–6 h of cruise (the flight was faster than the 450 kt model). The descent step brought it to **34 km** at
  minute 390. No notices vibrated. Countries, time zones and nearest cities followed the flight. Peak memory 150 KB.
- **Map browse / track zoom:** run without errors in the simulator. Browse-mode button handling needs a check
  on the watch (the simulator here wasn't operated by hand).
