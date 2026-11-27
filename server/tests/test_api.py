import json
from pathlib import Path

from conftest import H, ist, uid

DAY = "2026-11-12"
CAFE = (41.0430, 29.0060)


def post_voice(client, eid, created, audio=b"\x00\x01fake-m4a" * 100):
    meta = {"id": eid, "created_at": created.isoformat(), "kind": "voice", "text": None,
            "lat": CAFE[0], "lon": CAFE[1], "acc": 12.0, "duration_s": 4.2}
    return client.post("/v1/entries", headers=H, data={"meta": json.dumps(meta)},
                       files={"audio": ("kayit.m4a", audio, "audio/m4a")})


def post_text(client, eid, created, text="Not"):
    meta = {"id": eid, "created_at": created.isoformat(), "kind": "text", "text": text}
    return client.post("/v1/entries", headers=H, data={"meta": json.dumps(meta)})


def test_health_needs_no_auth(client):
    r = client.get("/v1/health")
    assert r.status_code == 200
    assert r.json() == {"ok": True, "version": "0.1.0", "engine": "stub"}


def test_401_without_or_with_wrong_token(client):
    for headers in ({}, {"Authorization": "Bearer yanlis"}, {"Authorization": "test-token"}):
        r = client.get(f"/v1/days/{DAY}", headers=headers)
        assert r.status_code == 401
        assert r.json()["error"]["code"] == "unauthorized"
    assert client.post("/v1/locations", json={"points": []}).status_code == 401


def test_locations_idempotent(client):
    pts = [{"id": uid(), "ts": ist(2026, 11, 12, 10, i).isoformat(), "lat": CAFE[0],
            "lon": CAFE[1], "acc": 10.0, "source": "record", "speed": None} for i in range(3)]
    r = client.post("/v1/locations", headers=H, json={"points": pts})
    assert r.json() == {"accepted": 3, "duplicates": 0}
    r = client.post("/v1/locations", headers=H, json={"points": pts})
    assert r.json() == {"accepted": 0, "duplicates": 3}


def test_naive_timestamp_rejected(client):
    p = {"id": uid(), "ts": "2026-11-12T10:00:00", "lat": 1, "lon": 2, "source": "record"}
    r = client.post("/v1/locations", headers=H, json={"points": [p]})
    assert r.status_code == 422 and r.json()["error"]["code"] == "invalid_request"


def test_activities_upsert_on_start_type(client):
    seg = {"start": ist(2026, 11, 12, 9).isoformat(), "end": ist(2026, 11, 12, 9, 10).isoformat(),
           "type": "walking", "confidence": "low"}
    assert client.post("/v1/activities", headers=H, json={"segments": [seg]}).json() == {"accepted": 1}
    seg2 = {**seg, "end": ist(2026, 11, 12, 9, 20).isoformat(), "confidence": "high"}
    client.post("/v1/activities", headers=H, json={"segments": [seg2]})
    with client.svc.db.read() as c:
        rows = c.execute("SELECT * FROM activities").fetchall()
    assert len(rows) == 1 and rows[0]["confidence"] == "high"


def test_text_entry_idempotent(client):
    eid = uid()
    r1 = post_text(client, eid, ist(2026, 11, 12, 12), "İlk")
    assert r1.status_code == 202 and r1.json()["status"] == "done"
    r2 = post_text(client, eid, ist(2026, 11, 12, 12), "İkinci")
    assert r2.status_code == 200 and r2.json()["text"] == "İlk"
    with client.svc.db.read() as c:
        assert c.execute("SELECT COUNT(*) FROM entries").fetchone()[0] == 1


def test_entry_day_boundary(client):
    r = post_text(client, uid(), ist(2026, 11, 13, 4, 59), "gece")
    assert r.json()["day"] == "2026-11-12"
    assert r.json()["created_at"] == "2026-11-13T04:59:00+03:00"
    r = post_text(client, uid(), ist(2026, 11, 13, 5, 0), "sabah")
    assert r.json()["day"] == "2026-11-13"


def test_voice_flow_fake_transcriber_local_store(client, settings):
    eid = uid()
    audio = b"m4a-bytes" * 500
    r = post_voice(client, eid, ist(2026, 11, 12, 10, 15), audio)
    assert r.status_code == 202
    assert r.json()["status"] in ("queued", "transcribing", "done")
    client.svc.wait_idle()
    e = client.get(f"/v1/entries/{eid}", headers=H).json()
    assert e["status"] == "done" and e["transcript_kind"] == "whisper"
    assert e["transcript"]
    assert e["audio"]["state"] == "uploaded"
    assert e["audio"]["drive_id"] == f"2026/11/{eid}.m4a"
    drive = Path(settings.audio_store[len("local:"):]) / "2026" / "11" / f"{eid}.m4a"
    assert drive.read_bytes() == audio
    assert list(settings.tmp_dir.iterdir()) == []       # geçici kopya silindi
    a = client.get(f"/v1/entries/{eid}/audio", headers=H)
    assert a.status_code == 200 and a.content == audio
    # tekrar gönderim: yeni kayıt yok, geçici dosya bırakılmaz
    r2 = post_voice(client, eid, ist(2026, 11, 12, 10, 15), audio)
    assert r2.status_code == 200 and r2.json()["audio"]["state"] == "uploaded"
    assert list(settings.tmp_dir.iterdir()) == []


def test_voice_requires_audio(client):
    meta = {"id": uid(), "created_at": ist(2026, 11, 12, 10).isoformat(), "kind": "voice"}
    r = client.post("/v1/entries", headers=H, data={"meta": json.dumps(meta)})
    assert r.status_code == 422 and r.json()["error"]["code"] == "audio_required"


def test_patch_transcript_and_text(client):
    v, t = uid(), uid()
    post_voice(client, v, ist(2026, 11, 12, 10))
    client.svc.wait_idle()
    r = client.patch(f"/v1/entries/{v}", headers=H, json={"transcript": "Düzeltilmiş"})
    assert r.json()["transcript"] == "Düzeltilmiş"
    assert r.json()["transcript_kind"] == "whisper+duzeltildi"
    assert client.patch(f"/v1/entries/{v}", headers=H, json={"text": "x"}).status_code == 409
    post_text(client, t, ist(2026, 11, 12, 11))
    assert client.patch(f"/v1/entries/{t}", headers=H, json={"text": "Yeni"}).json()["text"] == "Yeni"


def test_missing_entry_404_and_audio_404(client):
    r = client.get(f"/v1/entries/{uid()}", headers=H)
    assert r.status_code == 404 and r.json()["error"]["code"] == "entry_not_found"
    t = uid()
    post_text(client, t, ist(2026, 11, 12, 11))
    assert client.get(f"/v1/entries/{t}/audio", headers=H).status_code == 404


def _visit_day(client):
    pts = []
    for tag, (lat, lon), a, d in [("h", (40.9876, 29.0290), (6, 0), (8, 0)),
                                  ("c", CAFE, (9, 0), (11, 0))]:
        pts.append({"id": uid(), "ts": ist(2026, 11, 12, *a).isoformat(), "lat": lat, "lon": lon,
                    "acc": 20, "source": "visit_arrival"})
        pts.append({"id": uid(), "ts": ist(2026, 11, 12, *d).isoformat(), "lat": lat, "lon": lon,
                    "acc": 20, "source": "visit_departure"})
    client.post("/v1/locations", headers=H, json={"points": pts})
    client.post("/v1/activities", headers=H, json={"segments": [
        {"start": ist(2026, 11, 12, 8).isoformat(), "end": ist(2026, 11, 12, 9).isoformat(),
         "type": "automotive", "confidence": "high"}]})


def test_day_shape_and_place_naming_and_correction(client):
    _visit_day(client)
    e = uid()
    post_text(client, e, ist(2026, 11, 12, 10), "Kafede")
    d = client.get(f"/v1/days/{DAY}", headers=H).json()
    assert len(d["grid"]) == 48 and d["grid"][0]["slot"] == "2026-11-12T05:00:00+03:00"
    stays = [x for x in d["timeline"] if x["type"] == "stay"]
    moves = [x for x in d["timeline"] if x["type"] == "move"]
    assert len(stays) == 2 and len(moves) == 1 and moves[0]["mode"] == "automotive"
    assert stays[1]["entry_ids"] == [e] and d["entries"][0]["stay_id"] == stays[1]["id"]
    assert d["fields"]["yerler"] == []           # henüz adsız
    home_pid = stays[0]["place"]["id"]
    r = client.patch(f"/v1/places/{home_pid}", headers=H, json={"name": "Ev"})
    assert r.json()["named_by"] == "osman"
    # Durak düzeltmesi: yeni ad → yeni yer, kalıcı.
    cafe_stay = stays[1]["id"]
    r = client.patch(f"/v1/timeline/stays/{cafe_stay}", headers=H, json={"name": "Yandaki kafe"})
    assert r.status_code == 200 and r.json()["place"]["name"] == "Yandaki kafe"
    d2 = client.get(f"/v1/days/{DAY}", headers=H).json()
    assert d2["fields"]["yerler"] == ["Ev", "Yandaki kafe"]
    labels = {g["slot"][11:16]: g["label"] for g in d2["grid"]}
    assert labels["06:00"] == "Ev" and labels["09:30"] == "Yandaki kafe"
    # Yeni nokta eklense de düzeltme korunur.
    client.post("/v1/locations", headers=H, json={"points": [
        {"id": uid(), "ts": ist(2026, 11, 12, 10, 30).isoformat(), "lat": CAFE[0], "lon": CAFE[1],
         "acc": 10, "source": "record"}]})
    d3 = client.get(f"/v1/days/{DAY}", headers=H).json()
    assert [s["place"]["name"] for s in d3["timeline"] if s["type"] == "stay"] == ["Ev", "Yandaki kafe"]
    places = client.get("/v1/places", headers=H).json()["places"]
    assert {p["name"] for p in places} >= {"Ev", "Yandaki kafe"}


def test_days_list_and_ask_stub(client):
    _visit_day(client)
    post_text(client, uid(), ist(2026, 11, 12, 10), "Kahve içtim")
    r = client.get("/v1/days?from=2026-11-01&to=2026-11-30", headers=H).json()
    assert r["days"][0]["day"] == DAY and r["days"][0]["entry_count"] == 1
    assert r["days"][0]["first_line"] == "Kahve içtim"
    a = client.post("/v1/ask", headers=H, json={"question": "Bugün nerelerdeydim?", "day": DAY}).json()
    assert a["engine"] == "stub" and "Kahve içtim" in a["answer"]
    assert {s["kind"] for s in a["sources"]} == {"day", "entry"}


def test_error_shape_on_bad_day(client):
    r = client.get("/v1/days/2026-13-45", headers=H)
    assert r.status_code == 422 and r.json()["error"]["code"] == "invalid_day"


def test_place_days_from_points_without_opening_the_day(client):
    # Gün hiç açılmadan (durak önbelleği boşken) yer→gün bağı türetilir.
    _visit_day(client)
    r = client.get("/v1/places/days", headers=H).json()["places"]
    assert len(r) == 2 and all(p["days"] == [DAY] for p in r)
    cafe = next(p for p in r if abs(p["lat"] - CAFE[0]) < 0.01)
    assert {"id", "name", "named_by", "lat", "lon", "days"} <= set(cafe)
    # İkinci çağrı aynı sonucu verir (önbellekten).
    assert client.get("/v1/places/days", headers=H).json()["places"] == r


def test_photo_points_make_stay_and_are_counted(client):
    """Fotoğraf kitaplığından gelen çekimler (yalnız saat + konum) başka veri yokken de
    durak kurar ve durakta kaç fotoğraf çekildiği sayılır; uzaktaki çekim sayılmaz."""
    pts = [{"id": uid(), "ts": ist(2026, 11, 12, 14, m).isoformat(), "lat": CAFE[0] + i * 1e-5,
            "lon": CAFE[1], "acc": 8.0, "source": "photo"} for i, m in enumerate((0, 6, 25))]
    pts.append({"id": uid(), "ts": ist(2026, 11, 12, 15, 30).isoformat(), "lat": CAFE[0] + 0.05,
                "lon": CAFE[1], "acc": 8.0, "source": "photo"})
    assert client.post("/v1/locations", headers=H, json={"points": pts}).json()["accepted"] == 4
    d = client.get("/v1/days/2026-11-12", headers=H).json()
    stays = [x for x in d["timeline"] if x["type"] == "stay"]
    assert stays and all("photos" in s for s in stays)
    assert sum(s["photos"] for s in stays) == 3


def test_istatistik_panel(client):
    """Gün özetleri: duraklardan yer ve süre, fotoğraf sayısı, yıl süzgeci; ikinci çağrıda yeniden türetme yok."""
    pts = [{"id": uid(), "ts": ist(2026, 11, 12, 10, i * 5).isoformat(), "lat": CAFE[0], "lon": CAFE[1],
            "acc": 10.0, "source": "record"} for i in range(4)]
    pts += [{"id": uid(), "ts": ist(2026, 11, 12, 10, 7).isoformat(), "lat": CAFE[0], "lon": CAFE[1],
             "acc": 5.0, "source": "photo"}]
    client.post("/v1/locations", headers=H, json={"points": pts})
    r = client.get("/v1/istatistik", headers=H).json()
    assert r["yillar"] == ["2026"] and r["ozet"]["gun"] == 1 and r["ozet"]["foto"] == 1
    assert r["ozet"]["yer"] == 1 and r["en_cok"][0]["gun"] == 1 and r["en_cok"][0]["saat"] > 0
    assert r["aylik"][0]["ay"] == "2026-11" and r["aylik"][0]["yeni_yer"] == 1
    assert client.get("/v1/istatistik?yil=2025", headers=H).json()["ozet"]["gun"] == 0
    assert client.get("/v1/istatistik?yil=abc", headers=H).status_code == 422
