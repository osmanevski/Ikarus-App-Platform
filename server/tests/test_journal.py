"""v1.3: günlüğün sahibi Defter — vault'tan alma, birleştirme, yazma, silme, sürümler."""
from conftest import H, uid
from test_notes import nc, vault_dir, write, journal_md, GUNLUK  # noqa: F401

from defter.journal import MERGE_HEADING


def day(c, d):
    r = c.get(f"/v1/days/{d}", headers=H)
    assert r.status_code == 200, r.text
    return r.json()


def test_two_source_day_merges_notion_first(nc):
    d = day(nc, "2026-10-12")
    body = d["doc"]["body_md"]
    assert body.index("okula") < body.index(MERGE_HEADING) < body.index("Can ile konuştum")
    assert d["doc"]["kisiler"] == ["Can", "Ece", "Deniz"]
    assert d["doc"]["version"] == 1 and d["doc"]["edited"] is False
    assert len(d["journal"]) == 1 and "Can ile konuştum" in d["journal"][0]["body_md"]


def test_edit_versions_and_conflict(nc):
    d = day(nc, "2022-03-05")["doc"]
    r = nc.put("/v1/days/2022-03-05/doc", headers=H, json={"body_md": "yeni metin", "base_version": d["version"]})
    assert r.status_code == 200 and r.json()["version"] == 2 and r.json()["edited"]
    # Eski sürümle yazmak çakışma
    r = nc.put("/v1/days/2022-03-05/doc", headers=H, json={"body_md": "x", "base_version": 1})
    assert r.status_code == 409
    v = nc.get("/v1/days/2022-03-05/versions", headers=H).json()["versions"]
    assert v[0]["version"] == 1 and "Moda" in v[0]["preview"]
    # Eski sürüme dön
    r = nc.post("/v1/days/2022-03-05/restore", headers=H, json={"version": 1})
    assert r.status_code == 200 and "Moda" in r.json()["body_md"] and r.json()["version"] == 3


def test_new_day_written_from_scratch(nc):
    r = nc.put("/v1/days/2026-11-01/doc", headers=H, json={"body_md": "Sıfırdan gün", "base_version": 0})
    assert r.status_code == 200 and r.json()["origin"] == "defter"
    days = nc.get("/v1/journal", headers=H, params={"q": "Sıfırdan"}).json()["days"]
    assert [x["day"] for x in days] == ["2026-11-01"]


def test_delete_day_and_undo_with_cards(nc):
    meta = {"id": uid(), "created_at": "2026-10-12T12:00:00+03:00", "kind": "text", "text": "kart"}
    import json
    assert nc.post("/v1/entries", headers=H, data={"meta": json.dumps(meta)}).status_code in (200, 201, 202)
    r = nc.delete("/v1/days/2026-10-12", headers=H)
    assert r.status_code == 200 and r.json()["entries"] >= 1
    d = day(nc, "2026-10-12")
    assert d["doc"] is None and d["journal"] == [] and d["entries"] == []
    assert "2026-10-12" not in [x["day"] for x in nc.get("/v1/journal", headers=H, params={"from": "2026-10-01", "to": "2026-10-31"}).json()["days"]]
    # Vault'tan eşitleme silinen günü geri getirmez
    nc.app.state.journal.sync_from_vault()
    assert day(nc, "2026-10-12")["doc"] is None
    r = nc.post("/v1/days/2026-10-12/restore", headers=H, json={})
    assert r.status_code == 200
    d = day(nc, "2026-10-12")
    assert "okula" in d["doc"]["body_md"] and len(d["entries"]) == 1


def test_delete_entry_and_restore(nc):
    import json
    eid = uid()
    meta = {"id": eid, "created_at": "2026-10-13T12:00:00+03:00", "kind": "text", "text": "silinecek"}
    nc.post("/v1/entries", headers=H, data={"meta": json.dumps(meta)})
    assert nc.delete(f"/v1/entries/{eid}", headers=H).status_code == 200
    assert day(nc, "2026-10-13")["entries"] == []
    assert nc.delete(f"/v1/entries/{eid}", headers=H).status_code == 404
    assert nc.post(f"/v1/entries/{eid}/restore", headers=H).status_code == 200
    assert len(day(nc, "2026-10-13")["entries"]) == 1


def test_unedited_day_refreshes_from_vault_edited_does_not(nc, vault_dir):
    js = nc.app.state.journal
    write(vault_dir, f"{GUNLUK}/mesajlardan/2022/2022-03-05.md", journal_md("2022-03-05", "- değişti\n"))
    nc.app.state.notebook.vault._cache.clear() if hasattr(nc.app.state.notebook.vault, "_cache") else None
    js.sync_from_vault()
    assert "değişti" in day(nc, "2022-03-05")["doc"]["body_md"]
    nc.put("/v1/days/2022-03-05/doc", headers=H, json={"body_md": "benim"})
    write(vault_dir, f"{GUNLUK}/mesajlardan/2022/2022-03-05.md", journal_md("2022-03-05", "- yine değişti\n"))
    js.sync_from_vault()
    assert day(nc, "2022-03-05")["doc"]["body_md"] == "benim"


def test_import_off_ignores_vault(nc, vault_dir):
    js = nc.app.state.journal
    assert day(nc, "2022-03-05")["doc"]   # ilk alma
    js.import_enabled = False
    write(vault_dir, f"{GUNLUK}/mesajlardan/2022/2022-03-05.md", journal_md("2022-03-05", "- dışarıdan\n"))
    assert js.sync_from_vault()["import"] == "off"
    assert "dışarıdan" not in day(nc, "2022-03-05")["doc"]["body_md"]


def test_field_filler_settles_fills_and_skips_unchanged(nc):
    import json as _j
    from datetime import datetime, timedelta, timezone
    from defter.fields import FieldFiller
    calls = []

    def fake(prompt):
        calls.append(prompt)
        assert "Can" in prompt and "Kişiler: " in prompt
        return 'Tamam: {"ozet": "Can ile kahve içti.", "kisiler": ["Can", "Osman"], "yerler": ["Moda"], "etiketler": ["Sohbet"]}'

    f = FieldFiller(nc.app.state.svc.db, nc.app.state.svc, fake)
    nc.put("/v1/days/2026-11-02/doc", headers=H, json={"body_md": "Can ile Moda'da kahve içtik."})
    now = datetime.now(timezone.utc)
    assert "2026-11-02" not in f.pending(now)                         # henüz durulmadı
    later = now + timedelta(minutes=20)
    assert "2026-11-02" in f.pending(later)
    assert f.run_once(later) == ["2026-11-02"]
    d = day(nc, "2026-11-02")["doc"]
    assert d["ozet"] == "Can ile kahve içti." and d["kisiler"] == ["Can"]   # Osman atılır
    assert d["etiketler"] == ["sohbet"] and d["body_md"] == "Can ile Moda'da kahve içtik."  # gövde aynı
    assert f.run_once(later) == [] and len(calls) == 1                  # değişmeyen gün yeniden doldurulmaz
    nc.put("/v1/days/2026-11-02/doc", headers=H, json={"body_md": "Can ile Moda'da kahve içtik. Sonra eve döndüm."})
    assert "2026-11-02" in f.pending(datetime.now(timezone.utc) + timedelta(minutes=20))


def test_fields_endpoint_without_engine_is_503(nc):
    r = nc.post("/v1/days/2026-11-02/fields", headers=H)
    assert r.status_code == 503
