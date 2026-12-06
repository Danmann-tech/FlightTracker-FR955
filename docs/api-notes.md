# Connect IQ facts for `fr955` (checked 2026-12-05)

Sources: the installed SDK `connectiq-sdk-mac-9.3.0-2026-10-20` (device files
`Devices/fr955/compiler.json` and `simulator.json`) and the API docs at
developer.garmin.com/connect-iq/api-docs. Nothing here is from memory.

## Device
| Item | Value | Source |
|---|---|---|
| Display | 260 × 260 round, MIP, 64 colours (ARGB2222: each channel 00/55/AA/FF) | compiler.json |
| API level | 5.2 | compiler.json, compatible-devices page |
| Memory, watch app | 786,432 B (768 KB) | compiler.json `appTypes` |
| Memory, background | 65,536 B | compiler.json |
| App storage | 10,485,760 B total; **32 KB per Storage value** | simulator.json; Storage docs |
| Touch | yes (tap = onSelect, swipes = next/prev/back), but usually locked during activities | simulator.json |
| GNSS options | GPS L1/L5, Galileo L1/L5, GLONASS, BeiDou L1/L5, SatIQ | simulator.json |
| Accelerometer | up to 100 Hz | simulator.json |
| Pressure history | 180 samples, 120 s interval | simulator.json |

### Buttons (simulator.json `keys`)
| Physical button | Position | Behaviour delegate |
|---|---|---|
| START/STOP | top right | `onSelect` |
| BACK/LAP | bottom right | `onBack` |
| UP | middle left | `onPreviousPage`; **hold** = `onMenu` |
| DOWN | bottom left | `onNextPage` |
| LIGHT | top left | system only, not given to apps |

### Font heights (ww font set, px)
xtiny 21 (digits 13) · tiny 29 (18) · large 40 (25) · numberHot 79 (49).
Em sizes (size pt × 200 ppi / 72): xtiny 17.8 · tiny 24.6 · small 27.4 · medium 32.9 ·
large 34.2 · numberMild 39.7 · numberMedium 45.2 · numberHot 67.1 · numberThaiHot 78.0.
Fonts: Roboto Condensed Bold (text), Roboto Black (numberHot/ThaiHot).

## APIs we will use
| Need | API | Notes |
|---|---|---|
| GPS altitude | `Position.Info.altitude` | "Elevation is obtained from the GPS." GPS-only. **Not** `Activity.Info.altitude` ("Barometer or GPS") or `Sensor.Info.altitude`. |
| Fix quality | `Position.Info.accuracy` | `QUALITY_NOT_AVAILABLE 0 / LAST_KNOWN 1 / POOR 2 (2-D) / USABLE 3 / GOOD 4` |
| Speed, track | `Position.Info.speed` (m/s), `.heading` (rad, true) | |
| Position | `Position.Info.position` | The system itself dead-reckons "using the last known heading and last known speed" when GPS is lost, so we must use `accuracy` to mark estimates. |
| GNSS mode | `Position.enableLocationEvents({:acquisitionType=>LOCATION_CONTINUOUS, :configuration=>CONFIGURATION_GPS, :mode=>POSITIONING_MODE_AVIATION}, cb)` | check with `Position.hasConfigurationSupport()`; `POSITIONING_MODE_AVIATION` is "for aviation use-cases that require support for higher altitudes" — try it, fall back to NORMAL. |
| Cabin pressure | `Activity.Info.rawAmbientPressure` (Pa, raw sensor) | Not `Sensor.Info.pressure`, which is sea-level calibrated. Convert with ISA. |
| Accelerometer | `Sensor.registerSensorDataListener` (`:period` ≤ 4 s, `:sampleRate` Hz) | optional, off by default (battery) |
| Download | `Communications.makeWebRequest`, `HTTP_RESPONSE_CONTENT_TYPE_JSON` | Permission `Communications`; HTTPS; errors -402 too large, -403 out of memory, -104 no phone |
| Store pack | `Application.Storage` | 32 KB per value → one key per zone/chunk |
| Settings | `Application.Properties` + settings XML | |
| Recording | `ActivityRecording.createSession({:sport=>Activity.SPORT_FLYING, :name=>...})` | Permission `Fit`; SPORT_FLYING since 3.0.10 |
| Developer fields | `session.createField()` | Permission `FitContributor`; **strings not allowed in RECORD messages**; 256 bytes per message per app |
| Alert | `Attention.vibrate([VibeProfile])` | "Forerunner devices do not support vibration patterns" (a single pulse is fine) |
| Toast | `WatchUi.showToast` | API 3.4.0+ |
| Tests | `Toybox.Test`, `(:test)` functions | |

## Findings that change the spec
1. **FIT logging interval can't be set by the app.** The docs say data is written once per second or with Smart Recording, depending on the device setting. The 1–5 s setting can only control how often the app updates its developer fields and runs alert checks. GPS keeps running at 1 Hz either way.
2. **Zone id in RECORD messages must be a number.** Strings are not allowed there. We record a zone index (UINT16) per record, plus a string id list in the SESSION message.
3. **Storage values are capped at 32 KB**, so the pack is stored as one key per zone (or chunk).
4. **OpenAIP has no bbox filter.** The tool fetches by country (the countries under the corridor) and filters on the client.
5. **Phone settings and sideloading:** Connect IQ app settings in Garmin Connect work for apps installed from the store (including private beta). A sideloaded `.prg` can't be configured from the phone. See the open question in the plan.

## Learned in the simulator (stage 4)
- `MapView`: the visible area must be set (`setMapVisibleArea`) before the view is first shown,
  otherwise it fails with "Map visible area top left is not set". Done in the constructor.
- `ActivityRecording.createSession` with `Activity.SPORT_FLYING` plus 5 RECORD and 2 SESSION
  developer fields starts and records without errors on fr955.
- Still to check by eye: whether several `setPolyline` calls all show (zones + route + flown path)
  and whether the header drawn over the map stays visible.

## Learned in the simulator (stage 5)
- **Response size limit:** `makeWebRequest` with a JSON response failed with -402
  ("serialized response was too large") for an 18.6 KB pack; 14.5 KB worked. The limit applies
  to the parsed and serialized response, not the file size, and may be lower through a real phone.
  So packs are published as an index plus parts of at most 8 KB (`--part-bytes`).
- A 25.7 KB pack (40 zones, ~1,700 vertices) loads in 4 parts; app memory afterwards is
  85 KB of 768 KB.
- The simulator enforces HTTPS like the watch (-1001) unless "Use Device HTTPS Requirements"
  is unticked. Debug builds may use `http://localhost`/`127.0.0.1`; release builds require `https://`.

## Learned in the simulator (stage 6)
- **Watchdog:** fr955 stops any single callback after 240,000 instructions ("Watchdog Tripped
  Error - Code Executed Too Long"). With a 40-zone, ~1,700-vertex pack, a full look-ahead in one
  tick tripped it. The look-ahead is now a resumable scanner with a budget of 2,000 vertex
  checks per tick, and the track view thins outlines to 2 px and projects in its own frame.
  A simulated 10.8 h London–Hong Kong flight then ran with a worst tick of 83 ms and
  138 KB of 768 KB memory.
- One point-in-polygon vertex costs roughly 30–40 instructions, so outlines are kept as Float
  arrays (no conversions in the hot loop).
- Unit tests and the app share Application.Storage in the simulator: running the tests replaces
  the stored zone pack.

## Learned in the simulator (stage 7)
- Nearest-place search over 433 places takes 50–75 ms (cities) and ~50 ms (landmarks); the
  sunrise/sunset search ~10 ms. They run on different ticks from each other.
- Worst case (40 zones + 433 places, 10.8 h replay): no watchdog trips, slowest alert tick
  97 ms, memory 183 KB of 768 KB.
- Heart rate needs `Sensor.setEnabledSensors([SENSOR_HEARTRATE])` in a watch app. SpO2 is read
  from `SensorHistory.getOxygenSaturationHistory` (newest sample, ≤ 2 h old), so it only shows when
  Pulse Ox is on in the watch settings and adds no sensor use of its own.
