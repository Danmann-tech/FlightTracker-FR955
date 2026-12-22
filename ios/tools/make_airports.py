"""Builds Companion/Resources/airports.json from OurAirports (public domain).

Usage: python3 make_airports.py <airports.csv> <out.json>
The CSV is the one the zone pack builder caches (tools/zonepack/.cache/ourairports-airports.csv).
Keeps large and medium airports with scheduled service and a 4-letter code.
Rows: [icao, iata, name, city, iso_country, lat, lon]
"""
import csv
import json
import sys

rows = []
with open(sys.argv[1], newline="", encoding="utf-8") as f:
    for r in csv.DictReader(f):
        if r["type"] not in ("large_airport", "medium_airport") or r["scheduled_service"] != "yes":
            continue
        code = (r["icao_code"] or r["gps_code"] or r["ident"]).upper()
        if len(code) != 4 or not code.isalnum():
            continue
        rows.append([code, (r["iata_code"] or "").upper(), r["name"], r["municipality"] or "",
                     r["iso_country"], round(float(r["latitude_deg"]), 4), round(float(r["longitude_deg"]), 4)])
rows.sort(key=lambda x: x[0])
with open(sys.argv[2], "w", encoding="utf-8") as f:
    json.dump(rows, f, ensure_ascii=False, separators=(",", ":"))
print(f"{len(rows)} airports")
