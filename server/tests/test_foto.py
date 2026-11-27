"""v1.8: fotoğraflar (gün / kayıt kartı) ve günlüğün özet sayıları."""
import json
from datetime import date

from conftest import H, uid
from test_notes import nc, vault_dir  # noqa: F401

from defter.insights import compute, streaks, words
from defter.vault import JournalDoc

JPG = b"\xff\xd8\xff\xe0" + b"0" * 256
PNG = b"\x89PNG\r\n\x1a\n" + b"0" * 64


def upload(c, meta, data=JPG, name="a.jpg"):
    return c.post("/v1/photos", headers=H, data={"meta": json.dumps(meta)},
                  files={"photo": (name, data, "application/octet-stream")})


def test_photo_on_day_roundtrip_and_idempotent(nc):
    pid = uid()
    r = upload(nc, {"id": pid, "day": "2026-11-20", "width": 2560, "height": 1920})
    assert r.status_code == 201, r.text
    p = r.json()
    assert p["media_type"] == "image/jpeg" and p["width"] == 2560 and p["entry_id"] is None
    # Aynı kimlikle tekrar: yeni satır yok, 200.
    assert upload(nc, {"id": pid, "day": "2026-11-20"}).status_code == 200
    d = nc.get("/v1/days/2026-11-20", headers=H).json()
    assert [x["id"] for x in d["photos"]] == [pid]
    g = nc.get(f"/v1/photos/{pid}", headers=H)
    assert g.status_code == 200 and g.content == JPG and g.headers["content-type"] == "image/jpeg"
    assert "immutable" in g.headers["cache-control"]


def test_photo_type_is_sniffed_not_trusted(nc):
    r = upload(nc, {"id": uid(), "day": "2026-11-20"}, data=b"GIF89a" + b"0" * 32, name="x.jpg")
    assert r.status_code == 415
    r = upload(nc, {"id": uid(), "day": "2026-11-20"}, data=PNG, name="x.jpg")
    assert r.status_code == 201 and r.json()["media_type"] == "image/png"


def test_photo_rejects_bad_id_and_day(nc):
    assert upload(nc, {"id": "../../etc", "day": "2026-11-20"}).status_code == 422
    assert upload(nc, {"id": uid(), "day": "dün"}).status_code == 422
    assert nc.post("/v1/photos", headers=H, data={"meta": "{"},
                   files={"photo": ("a.jpg", JPG, "image/jpeg")}).status_code == 422


def test_photo_on_entry_takes_entry_day(nc):
    eid = uid()
    meta = {"id": eid, "created_at": "2026-10-13T12:00:00+03:00", "kind": "text", "text": "kahve"}
    nc.post("/v1/entries", headers=H, data={"meta": json.dumps(meta)})
    r = upload(nc, {"id": uid(), "day": "2026-11-20", "entry_id": eid})
    assert r.status_code == 201
    assert r.json()["day"] == "2026-10-13" and r.json()["entry_id"] == eid
    assert upload(nc, {"id": uid(), "day": "2026-11-20", "entry_id": uid()}).status_code == 404


def test_photo_delete_and_restore(nc):
    pid = uid()
    upload(nc, {"id": pid, "day": "2026-11-20"})
    assert nc.delete(f"/v1/photos/{pid}", headers=H).status_code == 200
    assert nc.get("/v1/days/2026-11-20", headers=H).json()["photos"] == []
    assert nc.get(f"/v1/photos/{pid}", headers=H).status_code == 404
    assert nc.delete(f"/v1/photos/{pid}", headers=H).status_code == 404
    assert nc.post(f"/v1/photos/{pid}/restore", headers=H).status_code == 200
    assert nc.get(f"/v1/photos/{pid}", headers=H).status_code == 200


def test_photo_requires_token(nc):
    r = nc.post("/v1/photos", data={"meta": json.dumps({"id": uid(), "day": "2026-11-20"})},
                files={"photo": ("a.jpg", JPG, "image/jpeg")})
    assert r.status_code == 401


# ---- özet sayılar ----

def test_words_counts_turkish_and_apostrophes():
    assert words("Moda'da kahve içtik, **güzeldi**.\n- Ali ile") == 6
    assert words("") == 0


def test_streak_counts_from_yesterday_until_today_written():
    d = date.fromisoformat
    days = {d("2026-11-17"), d("2026-11-18"), d("2026-11-19"), d("2026-11-01"), d("2026-11-02")}
    assert streaks(days, d("2026-11-20")) == (3, 3)          # bugün henüz yazılmadı
    assert streaks(days | {d("2026-11-20")}, d("2026-11-20")) == (4, 4)
    assert streaks(days, d("2026-11-22")) == (0, 3)          # iki gün boşluk: seri kırıldı
    assert streaks(set(), d("2026-11-20")) == (0, 0)


def test_compute_summary():
    docs = {k: JournalDoc(day=k, source="defter", body_md=b, ozet="", kisiler=[], yerler=[], etiketler=[])
            for k, b in {"2025-12-31": "eski yıl", "2026-11-19": "bir iki üç", "2026-11-20": "dört"}.items()}
    s = compute(docs, date(2026, 11, 20), places=7, entries=12, photos=3)
    assert s["days_written"] == 3 and s["days_this_year"] == 2
    assert s["streak_current"] == 2 and s["words"] == 6
    assert s["places"] == 7 and s["photos"] == 3 and s["first_day"] == "2025-12-31"
    assert s["today_written"] is True


def test_insights_endpoint(nc):
    nc.put("/v1/days/2026-11-02/doc", headers=H, json={"body_md": "Can ile Moda'da kahve içtik."})
    upload(nc, {"id": uid(), "day": "2026-11-02"})
    r = nc.get("/v1/insights", headers=H)
    assert r.status_code == 200, r.text
    s = r.json()
    assert s["days_written"] >= 1 and s["photos"] == 1 and s["words"] >= 5
