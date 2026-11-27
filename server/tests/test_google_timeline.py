from datetime import datetime, timezone

from defter.google_timeline import convert, write
from defter.db import Database

SEGS = [
    {"startTime": "2025-03-08T10:00:00.000+03:00", "endTime": "2025-03-08T12:00:00.000+03:00",
     "visit": {"topCandidate": {"semanticType": "Home", "placeID": "P1", "placeLocation": "geo:41.000000,29.000000"}}},
    {"startTime": "2025-03-08T12:00:00.000+03:00", "endTime": "2025-03-08T12:30:00.000+03:00",
     "activity": {"start": "geo:41.000000,29.000000", "end": "geo:41.050000,29.050000",
                  "distanceMeters": "7000", "topCandidate": {"type": "in bus", "probability": "0.9"}}},
    {"startTime": "2025-03-08T12:30:00.000+03:00", "endTime": "2025-03-09T09:30:00.000+03:00",
     "activity": {"distanceMeters": "1500", "topCandidate": {"type": "in passenger vehicle", "probability": "0.7"}}},
    {"startTime": "2025-03-08T12:00:00.000+03:00", "endTime": "2025-03-08T14:00:00.000+03:00",
     "timelinePath": [{"point": "geo:41.010000,29.010000", "durationMinutesOffsetFromStartTime": "5"}]},
    {"startTime": "2026-12-01T10:00:00.000+03:00", "endTime": "2026-12-01T11:00:00.000+03:00",
     "visit": {"topCandidate": {"placeLocation": "geo:41.0,29.0"}}},
]


def test_convert_maps_modes_gaps_and_cutoff():
    pts, acts, n = convert(SEGS, until=datetime(2026, 1, 1, tzinfo=timezone.utc))
    assert {p["source"] for p in pts} == {"visit_arrival", "visit_departure", "google"}
    assert [a["type"] for a in acts] == ["bus", "unknown"]   # otobüs kendi türüyle; 21 saat/1,5 km → boşluk
    assert n["bosluk"] == 1 and n["atlanan"] == 1
    assert [p["name"] for p in n["yerler"].values()] == ["Ev"]


def test_write_is_idempotent_and_keeps_existing_place(tmp_path):
    db = Database(tmp_path / "d.sqlite3")
    with db.write() as c:
        c.execute("INSERT INTO places(id,name,named_by,lat,lon,created_at) VALUES ('x','Aile evi','osman',41.0005,29.0,'t')")
    pts, acts, n = convert(SEGS)
    first = write(db, pts, acts, n["yerler"])
    again = write(db, pts, acts, n["yerler"])
    assert first["yeni_nokta"] > 0 and again["yeni_nokta"] == 0
    assert first["adli_yer"] == 0          # 150 m içinde Osman'ın yeri var: ezilmez


def test_map_name_never_overwrites(client):
    from tests.conftest import H
    svc = client.svc
    with svc.db.write() as c:
        c.execute("INSERT INTO places(id,name,named_by,lat,lon,created_at) VALUES ('11111111-1111-1111-1111-111111111111',NULL,NULL,41,29,'t')")
    pid = "11111111-1111-1111-1111-111111111111"
    r = client.patch(f"/v1/places/{pid}", json={"name": "Moda Sahili", "named_by": "map"}, headers=H)
    assert r.status_code == 200 and r.json()["named_by"] == "map"
    client.patch(f"/v1/places/{pid}", json={"name": "Ev"}, headers=H)
    r = client.patch(f"/v1/places/{pid}", json={"name": "Başka", "named_by": "map"}, headers=H)
    assert r.json()["name"] == "Ev" and r.json()["named_by"] == "osman"


def test_retype_fixes_old_automotive_transit(tmp_path):
    """Eski içe almada otobüs 'automotive' yazılmıştı: --tur-duzelt türü düzeltir, satır eklemez."""
    from datetime import datetime, timezone
    from defter.db import Database, ts_db
    from defter.google_timeline import retype
    db = Database(tmp_path / "d.sqlite3")
    t0 = datetime(2024, 5, 1, 8, tzinfo=timezone.utc)
    with db.write() as c:
        c.execute('INSERT INTO activities(start, type, "end", confidence) VALUES (?,?,?,?)',
                  (ts_db(t0), "automotive", ts_db(t0.replace(hour=9)), "high"))
    acts = [{"start": t0, "type": "bus"}, {"start": t0.replace(hour=10), "type": "tram"},
            {"start": t0, "type": "walking"}]
    assert retype(db, acts, dry=True) == {"bus": 1, "bulunamadi": 1}
    assert retype(db, acts) == {"bus": 1, "bulunamadi": 1}
    with db.read() as c:
        assert [r[0] for r in c.execute("SELECT type FROM activities")] == ["bus"]
