"""Bildirimler: durum deposu — aynı anahtar tek kart, düzelince kapanır, Osman'ın eylemi geri döner."""
from fastapi.testclient import TestClient

from defter.app import build_app
from defter.config import load_settings

from conftest import H, TOKEN

U = {"Authorization": "Bearer uretici-anahtari"}


def make(tmp_path):
    s = load_settings({"DEFTER_TOKEN": TOKEN, "DEFTER_DATA": str(tmp_path / "d"), "DEFTER_BILDIRIM_TOKEN": "uretici-anahtari",
                       "DEFTER_AUDIO_STORE": f"local:{tmp_path / 'drive'}"})
    return TestClient(build_app(s))


def ev(**k):
    d = {"anahtar": "saglik:swap", "kaynak": "saglik-kontrolu", "tur": "sistem", "durum": "acik",
         "seviye": "uyari", "baslik": "Swap %94 dolu"}
    d.update(k)
    return d


def test_same_key_updates_one_card_then_resolves(tmp_path):
    with make(tmp_path) as c:
        assert c.post("/v1/bildirimler", json=ev(), headers=U).status_code == 200
        r = c.post("/v1/bildirimler", json=ev(baslik="Swap %96 dolu"), headers=U).json()
        assert r["sayac"] == 2 and r["baslik"] == "Swap %96 dolu"
        l = c.get("/v1/bildirimler", headers=H).json()
        assert [x["anahtar"] for x in l["acik"]] == ["saglik:swap"]
        c.post("/v1/bildirimler", json=ev(durum="cozuldu", baslik="Düzeldi"), headers=U)
        l = c.get("/v1/bildirimler", headers=H).json()
        assert l["acik"] == [] and l["digerleri"][0]["durum"] == "cozuldu"
        assert l["digerleri"][0]["baslik"] == "Swap %96 dolu" and l["digerleri"][0]["cozuldu"]
        # yeniden açılırsa aynı kart yeni dönemle açılır
        r = c.post("/v1/bildirimler", json=ev(), headers=U).json()
        assert r["durum"] == "acik" and r["cozuldu"] is None


def test_todo_gets_default_button_and_action_flows_back(tmp_path):
    with make(tmp_path) as c:
        c.post("/v1/bildirimler", json=ev(anahtar="mail-uyari:22", kaynak="mail-uyari", tur="yapilacak",
                                          baslik="Örnek kanal üyeliği yenilendi · ₺50,00",
                                          eylemler=[{"id": "tamam", "etiket": "İptal ettim"},
                                                    {"id": "kullaniyorum", "etiket": "Kullanıyorum"}]), headers=U)
        c.post("/v1/bildirimler", json=ev(anahtar="mail-uyari:23", kaynak="mail-uyari", tur="yapilacak",
                                          baslik="2FA kurtarma kodları"), headers=U)
        l = c.get("/v1/bildirimler", headers=H).json()
        assert {x["anahtar"]: [e["id"] for e in x["eylemler"]] for x in l["acik"]} == {
            "mail-uyari:22": ["tamam", "kullaniyorum"], "mail-uyari:23": ["tamam"]}
        assert c.post("/v1/bildirimler/mail-uyari:22/eylem", json={"eylem": "uydurma"}, headers=H).status_code == 422
        r = c.post("/v1/bildirimler/mail-uyari:22/eylem", json={"eylem": "kullaniyorum"}, headers=H).json()
        assert r["durum"] == "cozuldu" and r["eylem"] == "kullaniyorum"
        e = c.get("/v1/bildirimler/eylemler", params={"kaynak": "mail-uyari"}, headers=U).json()["eylemler"]
        assert [(x["anahtar"], x["eylem"]) for x in e] == [("mail-uyari:22", "kullaniyorum")]
        # üretici eylemi henüz çekmeden yine hatırlatırsa kart dirilmez
        r = c.post("/v1/bildirimler", json=ev(anahtar="mail-uyari:22", kaynak="mail-uyari", tur="yapilacak",
                                              baslik="YouTube"), headers=U).json()
        assert r["durum"] == "cozuldu"
        later = c.get("/v1/bildirimler/eylemler", params={"kaynak": "mail-uyari", "sonra": e[0]["zaman"]}, headers=U)
        assert later.json()["eylemler"] == []


def test_producer_token_is_narrow(tmp_path):
    with make(tmp_path) as c:
        assert c.get("/v1/bildirimler", headers=U).status_code == 401
        assert c.get("/v1/days", headers=U).status_code == 401
        assert c.post("/v1/bildirimler", json=ev(), headers={"Authorization": "Bearer yanlis"}).status_code == 401
        assert c.post("/v1/bildirimler", json=ev(), headers=H).status_code == 200


def test_validation(tmp_path):
    with make(tmp_path) as c:
        assert c.post("/v1/bildirimler", json=ev(tur="sohbet"), headers=U).status_code == 422
        assert c.post("/v1/bildirimler", json=ev(anahtar="bosluk var"), headers=U).status_code == 422
        assert c.post("/v1/bildirimler", json=ev(baglanti="http://x"), headers=U).status_code == 422
        assert c.post("/v1/bildirimler", json=ev(fazla=1), headers=U).status_code == 422


def test_alerts_context_block_for_ikarus(tmp_path):
    """İkarus Bildirimler sayfasındayken açık kartları ve kapananları bağlamda görür (21 Kas)."""
    from defter import asking
    with make(tmp_path) as c:
        c.post("/v1/bildirimler", json=ev(), headers=U)
        c.post("/v1/bildirimler", json=ev(anahtar="mail-uyari:23", kaynak="mail-uyari", tur="yapilacak",
                                          baslik="Abonelik yenilenecek", yapilacak="Kullanıyor musun?"), headers=U)
        c.post("/v1/bildirimler/mail-uyari:23/eylem", json={"eylem": "tamam"}, headers=H)

        class NB:
            bildirimler = c.app.state.bildirimler
        text, _ = asking._alerts_block(NB())
        assert "Açık: 1" in text and "Swap %94 dolu" in text
        assert "Abonelik yenilenecek" in text and "Osman 'tamam' dedi" in text
