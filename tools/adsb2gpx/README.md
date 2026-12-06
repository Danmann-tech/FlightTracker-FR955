# adsb2gpx

Converts an ADS-B track export to GPX (for the Connect IQ simulator) and to a replay file for the
watch app's debug replay, and works out when the alerts should fire for a given zone pack.

Input: a CSV from Flightradar24 (`Timestamp,UTC,Callsign,Position,Altitude,Speed,Direction`) or
FlightAware's track log (`Time`, `Latitude`, `Longitude`, `Course`, `kts`, `feet`, ...). Columns are
found by name. Missing speed or track is calculated from consecutive points.

```bash
python3 adsb2gpx.py convert flight.csv --gpx flight.gpx --replay replay.json --dropout 200+12 --dropout 300+3
python3 adsb2gpx.py expect flight.csv --pack pack.json
```
`--dropout MIN+DUR` removes GPS fixes from minute MIN for DUR minutes, to test dead reckoning.
`expect` prints the entry and exit times from the track itself. The warnings are entry time minus
30 and 10 minutes, only if the aircraft is in the zone's altitude band at that time (as on the
watch). They're exact only while the track is straight.

ADS-B altitude is barometric (pressure altitude), not GPS. It's written as GPX elevation, which is
close enough for testing.

`samples/sample_egll_omdb.csv` is a **synthetic** London–Dubai flight made by `make_sample.py`
(not real data). Tests: `python3 -m pytest tests` (uses the zonepack virtualenv).
