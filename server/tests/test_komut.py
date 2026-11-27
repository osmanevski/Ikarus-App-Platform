"""Kayıttaki açık komut (25 Kas): "… hatırlatıcı ekle" kart beklemeden telefona iş olur."""
import json

from conftest import H
from defter.komut import cue, eylemler
from test_eser_oneri import FakeLlm, later, post_text
from test_koleksiyon import client, migrated

NOT = "Aralığın altısına Ali'nın notu diye hatırlatıcı ekle. Sonra eve döndüm."


def test_cue():
    assert cue(NOT)
    assert cue("yarın sabah dokuzda bana HATIRLAT")
    assert cue("cuma günü takvime ekle")
    assert not cue("Bugün Can ile kahve içtik.")


def test_eylemler_validates():
    out = eylemler({"eylemler": [
        {"kind": "reminder", "title": "Ali'nın notu", "due": "2026-12-06T09:00", "alinti": "x"},
        {"kind": "event", "title": "Toplantı"},                       # başlangıç yok: düşer
        {"kind": "collection_add", "title": "Film", "collection": "filmler"},   # tür izinli değil
        {"kind": "reminder", "title": "Bozuk", "due": "6 Aralık"},    # tarih biçimi bozuk
    ]})
    assert [a["title"] for a in out] == ["Ali'nın notu"]


def test_command_flow(tmp_path):
    vault = migrated(tmp_path)
    with client(tmp_path, vault) as c:
        k = c.app.state.komut
        k.llm = FakeLlm('{"eylemler": [{"kind": "reminder", "title": "Ali\'nın notu",'
                        ' "due": "2026-12-06T09:00", "alinti": "Ali\'nın notu diye hatırlatıcı ekle"}]}')
        eid = post_text(c, NOT)
        post_text(c, "Can ile kahve içtik.")
        st = k.scan(days=7, now=later())
        assert st["asked"] == 1 and st["filtered"] == 1 and len(st["made"]) == 1
        assert "2026" in k.llm.prompts[0] and NOT in k.llm.prompts[0]
        # Aynı kayıt ikinci turda yeniden sorulmaz.
        assert k.scan(days=7, now=later())["asked"] == 0

        cmds = c.get("/v1/commands", headers=H).json()["commands"]
        assert len(cmds) == 1 and cmds[0]["entry_id"] == eid
        assert cmds[0]["action"] == {"kind": "reminder", "title": "Ali'nın notu", "due": "2026-12-06T09:00"}

        r = c.post(f"/v1/commands/{cmds[0]['id']}/result", headers=H,
                   json={"status": "yapildi", "message": "Anımsatıcılar'a eklendi"}).json()
        assert r["status"] == "yapildi"
        assert c.get("/v1/commands", headers=H).json()["commands"] == []
        # İkinci bildirim durumu değiştirmez.
        r = c.post(f"/v1/commands/{cmds[0]['id']}/result", headers=H, json={"status": "hata"}).json()
        assert r["status"] == "yapildi"
        assert c.post("/v1/commands/yok/result", headers=H, json={"status": "hata"}).status_code == 404


def test_eylemler_all_day():
    """26 Kas: saatsiz istek takvime o güne tüm gün düşer; saat gelirse atılır, bitiş tutulmaz."""
    out = eylemler({"eylemler": [
        {"kind": "event", "title": "Konser", "start": "2026-12-21", "all_day": True, "alinti": "21 Aralık konser takvime ekle"},
        {"kind": "event", "title": "Sınav", "start": "2026-12-22T10:00", "end": "2026-12-22T12:00", "all_day": True},
        {"kind": "event", "title": "Bozuk", "start": "21 Aralık", "all_day": True},
    ]})
    assert [(a["title"], a["start"], a.get("all_day"), "end" in a) for a in out] == [
        ("Konser", "2026-12-21", True, False), ("Sınav", "2026-12-22", True, False)]
