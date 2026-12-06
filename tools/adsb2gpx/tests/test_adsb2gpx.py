import json
import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import adsb2gpx as ab  # noqa: E402

FR24 = '''Timestamp,UTC,Callsign,Position,Altitude,Speed,Direction
1796720400,2026-12-08T09:00:00Z,TEST1,"51.47750,-0.46140",1000,250,107
1796720460,2026-12-08T09:01:00Z,TEST1,"51.46000,-0.30000",4000,280,100
1796720520,2026-12-08T09:02:00Z,TEST1,"51.44000,-0.10000",7000,300,95
'''

FLIGHTAWARE = '''Time (UTC),Latitude,Longitude,Course,kts,mph,feet,Rate,Reporting Facility
2026-12-08 09:00:00,10.0,20.0,90,,,35000,0,ADS-B
2026-12-08 09:10:00,10.0,21.0,90,,,35000,0,ADS-B
'''


def test_parse_fr24():
    p = ab.parse_csv(FR24)
    assert len(p) == 3 and p[0].t == 1796720400
    assert (p[0].lat, p[0].lon, p[0].alt_ft, p[0].gs_kt, p[0].trk) == (51.4775, -0.4614, 1000, 250, 107)


def test_parse_flightaware_fills_speed():
    p = ab.parse_csv(FLIGHTAWARE)
    assert len(p) == 2 and p[1].t - p[0].t == 600
    # 1° of longitude at 10°N ≈ 109.5 km in 10 min ≈ 355 kt
    assert abs(p[0].gs_kt - 355) < 3 and abs(p[0].trk - 90) < 1


def test_bad_header_is_an_error():
    try:
        ab.parse_csv("a,b,c\n1,2,3\n")
    except ValueError:
        return
    raise AssertionError("expected ValueError")


def test_interpolate_across_antimeridian():
    pts = [ab.Point(0, 0.0, 179.5, 35000, 480, 90), ab.Point(600, 0.0, -179.5, 35000, 480, 90)]
    mid = ab.interpolate(pts, 300)
    assert abs(abs(mid.lon) - 180.0) < 1e-6 and mid.lat == 0.0


def test_dropouts_remove_gpx_points_and_mark_replay():
    pts = ab.parse_csv(FR24)
    gpx = ab.to_gpx(pts, "t", [ab.parse_dropout("0.5+1")])   # from 30 s to 90 s
    assert gpx.count("<trkpt") == 2
    rep = ab.to_replay(pts, [ab.parse_dropout("0.5+1")], step_s=30)
    assert [r[6] for r in rep["rows"]] == [1, 0, 0, 1, 1]
    assert rep["t0"] == 1796720400 and rep["rows"][0][:3] == [0, 51478, -461]


def test_expected_alerts_on_a_box():
    # East along the equator at 480 kt; box zone from 2°E to 3°E, all levels.
    gs = 480
    pts = [ab.Point(i * 60, 0.0, i * 60 * gs * 1.852 / 3600 / 111.195, 37000, gs, 90) for i in range(0, 80)]
    zone = {"id": "Z", "t": "C", "f": 0, "fr": 0, "c": 99999, "cr": 2,
            "p": [-1000, 2000, -1000, 3000, 1000, 3000, 1000, 2000]}
    out = ab.expected_alerts(pts, [zone], step_s=10)
    kinds = [k for _, k, _ in out]
    assert kinds == ["ahead10", "entry", "exit"]          # entry at ~15 min: no 30-min warning
    entry = [t for t, k, _ in out if k == "entry"][0]
    assert abs(entry - 2 * 111.195 / (gs * 1.852) * 3600) <= 10
    # Out of band: a zone below FL260 at FL370 never alerts.
    low = dict(zone, c=26000)
    assert ab.expected_alerts(pts, [low], step_s=10) == []


def test_sample_file_round_trip(tmp_path):
    sample = Path(__file__).resolve().parents[1] / "samples" / "sample_egll_omdb.csv"
    out = tmp_path / "x.gpx"
    rep = tmp_path / "x.json"
    assert ab.main(["convert", str(sample), "--gpx", str(out), "--replay", str(rep)]) == 0
    assert out.read_text().count("<trkpt") == len(ab.parse_csv(sample.read_text()))
    r = json.loads(rep.read_text())
    assert r["step"] == 60 and all(len(row) == 7 for row in r["rows"])
