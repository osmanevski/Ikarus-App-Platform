"""Kayıtlardan eser önerisi: süzgeç, tek model çağrısı, sorar; onaysız yazmaz."""
import json
from datetime import datetime, timedelta

from conftest import H, uid
from defter.eser_oneri import cue
from defter.timeline import UTC
from test_koleksiyon import client, migrated

DEHSET = "Dehet Bey izledim. Kötüydü. Puan versem… Hani dört. Sonra eve döndüm."


def post_text(c, text, when=None):
    eid = uid()
    when = when or datetime.now(UTC) - timedelta(hours=1)
    meta = {"id": eid, "created_at": when.isoformat(), "kind": "text", "text": text}
    assert c.post("/v1/entries", headers=H, data={"meta": json.dumps(meta)}).status_code == 202
    return eid


def later():
    return datetime.now(UTC) + timedelta(minutes=10)   # SETTLE geçmiş olsun


class FakeLlm:
    def __init__(self, *answers):
        self.answers = list(answers)
        self.prompts = []

    def __call__(self, p):
        self.prompts.append(p)
        return self.answers.pop(0)


def test_cue_prefilter():
    assert cue(DEHSET)
    assert cue("Akşam sinemaya gittik")
    assert cue("FİLMİ SEYRETTİK")
    assert not cue("Bugün Can ile kahve içtik, ders çalıştım.")


def test_suggest_then_accept_writes_only_on_yes(tmp_path):
    vault = migrated(tmp_path)
    with client(tmp_path, vault) as c:
        o = c.app.state.oneri
        o.llm = FakeLlm('{"eserler": [{"baslik": "Dehşet Bey", "puan": 4, "not": "Kötüydü.",'
                        ' "alinti": "Dehet Bey izledim. Kötüydü."}]}')
        eid = post_text(c, DEHSET)
        post_text(c, "Can ile kahve içtik.")          # süzgeçte kalır, modele gitmez
        r = c.post("/v1/suggestions/scan", headers=H, json={"days": 7})
        assert r.status_code == 200
        # Not: SETTLE nedeniyle uçtaki tarama yeni kayıtları bekletir; saati ileri alarak tara.
        st = o.scan(days=7, now=later())
        assert st["asked"] == 1 and st["filtered"] == 1 and len(st["suggested"]) == 1
        assert len(o.llm.prompts) == 1

        s = c.get("/v1/suggestions", headers=H).json()["suggestions"]
        assert len(s) == 1
        s = s[0]
        assert s["entry_id"] == eid and s["title"] == "Dehşet Bey" and s["action"] == "create"
        assert s["question"] == "Filmlere ekleyeyim mi?"
        assert s["fields"] == {"Durum": "İzlendi", "Puanım (10)": "4"} and s["note"] == "Kötüydü."
        assert s["excerpt"] == "Dehet Bey izledim. Kötüydü."
        assert s["summary"] == "İzlendi · Puan 4"

        # Henüz koleksiyonda yok: öneri yazmaz.
        titles = [i["title"] for i in c.get("/v1/collections/filmler", headers=H).json()["items"]]
        assert "Dehşet Bey" not in titles

        a = c.post(f"/v1/suggestions/{s['id']}/accept", headers=H).json()
        assert a["status"] == "accepted" and a["result"]["action"] == "created"
        items = c.get("/v1/collections/filmler", headers=H).json()["items"]
        d = next(i for i in items if i["title"] == "Dehşet Bey")
        assert d["data"]["puan"] == 4 and d["data"]["durum"] == "İzlendi"
        assert c.get("/v1/suggestions", headers=H).json()["suggestions"] == []
        # İkinci dokunuş zararsız, çift kayıt açmaz.
        assert c.post(f"/v1/suggestions/{s['id']}/accept", headers=H).json()["status"] == "accepted"
        items = c.get("/v1/collections/filmler", headers=H).json()["items"]
        assert sum(1 for i in items if i["title"] == "Dehşet Bey") == 1

        # Aynı metin yeniden taranmaz.
        assert o.scan(days=7, now=later())["checked"] == 0


def test_dismissed_stays_dismissed(tmp_path):
    vault = migrated(tmp_path)
    with client(tmp_path, vault) as c:
        o = c.app.state.oneri
        ans = '{"eserler": [{"baslik": "Dehşet Bey", "puan": 4}]}'
        o.llm = FakeLlm(ans, ans)
        eid = post_text(c, DEHSET)
        sid = o.scan(days=7, now=later())["suggested"][0]
        assert c.post(f"/v1/suggestions/{sid}/dismiss", headers=H).json()["status"] == "dismissed"
        assert c.get("/v1/suggestions", headers=H).json()["suggestions"] == []
        # Metin düzeltilince yeniden taranır ama yoksayılan eser için yeni öneri açılmaz.
        c.patch(f"/v1/entries/{eid}", headers=H, json={"text": DEHSET + " Yine de güldüm."})
        st = o.scan(days=7, now=later())
        assert st["asked"] == 1 and st["suggested"] == []
        assert c.get("/v1/suggestions", headers=H).json()["suggestions"] == []
        assert c.post(f"/v1/suggestions/{sid}/accept", headers=H).status_code == 409
        titles = [i["title"] for i in c.get("/v1/collections/filmler", headers=H).json()["items"]]
        assert "Dehşet Bey" not in titles


def test_existing_film_update_or_skip(tmp_path):
    vault = migrated(tmp_path)
    with client(tmp_path, vault) as c:
        o = c.app.state.oneri
        o.llm = FakeLlm('{"eserler": [{"baslik": "The Thing", "yil": 1982, "puan": 8}]}',
                        '{"eserler": [{"baslik": "12 Angry Men", "yil": 1957, "puan": 10}]}',
                        '{"eserler": []}')
        post_text(c, "The Thing izledim, 8.")
        post_text(c, "12 angry men'i yine izledim, 10.")
        post_text(c, "Film hakkında konuştuk ama izlemedik.")
        st = o.scan(days=7, now=later())
        assert st["asked"] == 3 and len(st["suggested"]) == 1     # 12 Angry Men zaten 10, İzlendi
        s = c.get("/v1/suggestions", headers=H).json()["suggestions"][0]
        assert s["action"] == "update" and s["question"] == "Filmlerdeki kaydı güncelleyeyim mi?"
        assert s["fields"] == {"Durum": "İzlendi", "Puanım (10)": "8"}
        a = c.post(f"/v1/suggestions/{s['id']}/accept", headers=H).json()
        assert a["result"]["action"] == "updated"


def test_engine_errors_retry_then_stop(tmp_path):
    vault = migrated(tmp_path)
    with client(tmp_path, vault) as c:
        o = c.app.state.oneri
        o.llm = FakeLlm("bozuk", "bozuk", "bozuk")
        post_text(c, DEHSET)
        for _ in range(3):
            assert o.scan(days=7, now=later())["errors"] == 1
        assert o.scan(days=7, now=later())["checked"] == 0


def test_scan_window_and_no_engine(tmp_path):
    vault = migrated(tmp_path)
    with client(tmp_path, vault) as c:
        o = c.app.state.oneri
        o.llm = None
        assert c.post("/v1/suggestions/scan", headers=H, json={"days": 7}).status_code == 503
        assert c.post("/v1/suggestions/scan", headers=H, json={"days": 500}).status_code == 422
        post_text(c, DEHSET, when=datetime.now(UTC) - timedelta(days=10))
        o.llm = FakeLlm('{"eserler": [{"baslik": "Dehşet Bey"}]}')
        assert o.scan(now=later())["checked"] == 0          # otomatik tur: son 3 gün
        assert len(o.scan(days=14, limit=None, now=later())["suggested"]) == 1
