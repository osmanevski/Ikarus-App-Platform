"""22 Kas: harcamalar gün yanıtında, işyeri adı çözülmüş; aynı işlem iki kez yüklenmez; gece 05:00 kuralı."""
from fastapi.testclient import TestClient

from defter.app import build_app
from defter.config import load_settings

from conftest import H, TOKEN


def make(tmp_path):
    s = load_settings({"DEFTER_TOKEN": TOKEN, "DEFTER_DATA": str(tmp_path / "d"),
                       "DEFTER_AUDIO_STORE": f"local:{tmp_path / 'drive'}"})
    return TestClient(build_app(s))


def test_import_resolves_merchant_and_dedupes(tmp_path):
    body = {"isyerleri": [{"ham": "ORNEK GIDA", "ad": "Örnek Fırın", "grup": "Yeme-içme"}],
            "harcamalar": [{"tarih": "2026-09-12", "isyeri": "Ornek Gida", "tutar": 145.5, "kaynak": "ekstre"},
                           {"tarih": "2026-09-13", "saat": "01:20", "isyeri": "LIMAN KAHVE", "tutar": 90, "kaynak": "posta"}]}
    with make(tmp_path) as c:
        assert c.post("/v1/harcamalar", json=body, headers=H).json()["eklenen"] == 2
        assert c.post("/v1/harcamalar", json=body, headers=H).json()["eklenen"] == 0
        d = c.get("/v1/days/2026-09-12", headers=H).json()["harcamalar"]
        assert [(x["ad"], x["saat"], x["tutar"]) for x in d] == [("Liman Kahve", "01:20", 90.0), ("Örnek Fırın", None, 145.5)]


def test_same_day_same_amount_twice_kept(tmp_path):
    h = {"tarih": "2026-09-12", "isyeri": "LIMAN", "tutar": 90, "kaynak": "ekstre"}
    with make(tmp_path) as c:
        assert c.post("/v1/harcamalar", json={"harcamalar": [h, h]}, headers=H).json()["eklenen"] == 2
        assert c.post("/v1/harcamalar", json={"harcamalar": [h, h]}, headers=H).json()["eklenen"] == 0


def test_merchant_location_kept_on_update(tmp_path):
    with make(tmp_path) as c:
        c.post("/v1/harcamalar", json={"isyerleri": [{"ham": "LIMAN", "ad": "Liman", "grup": "Yeme-içme"}],
                                       "harcamalar": [{"tarih": "2026-09-12", "isyeri": "LIMAN", "tutar": 90, "kaynak": "ekstre"}]}, headers=H)
        c.post("/v1/harcamalar", json={"isyerleri": [{"ham": "LIMAN", "ad": "Liman", "lat": 40.99, "lon": 29.03}]}, headers=H)
        h = c.get("/v1/days/2026-09-12", headers=H).json()["harcamalar"][0]
        assert (h["grup"], h["lat"], h["lon"]) == ("Yeme-içme", 40.99, 29.03)


def test_mail_time_moves_to_statement_row(tmp_path):
    """22 Kas: Akbank postası saati verir, ekstre işyerini; tutar + tarih eşleşince tek satır olur."""
    posta = {"tarih": "2026-11-22", "saat": "04:49", "isyeri": "KART HARCAMASI", "tutar": 219.99,
             "kaynak": "posta", "posta_id": "1a200f15d55ca95b"}
    ekstre = {"tarih": "2026-11-22", "isyeri": "LIMAN", "tutar": 219.99, "kaynak": "ekstre"}
    with make(tmp_path) as c:
        assert c.post("/v1/harcamalar", json={"harcamalar": [posta]}, headers=H).json()["eklenen"] == 1
        assert c.post("/v1/harcamalar", json={"harcamalar": [posta]}, headers=H).json()["eklenen"] == 0
        # Ekstre gelmeden: posta satırı gece kuralıyla önceki günde, "Kart harcaması".
        d = c.get("/v1/days/2026-11-21", headers=H).json()["harcamalar"]
        assert [(x["ad"], x["saat"]) for x in d] == [("Kart harcaması", "04:49")]
        r = c.post("/v1/harcamalar", json={"harcamalar": [ekstre]}, headers=H).json()
        assert r["saat_eslesen"] == 1
        d = c.get("/v1/days/2026-11-21", headers=H).json()["harcamalar"]
        assert [(x["ad"], x["saat"], x["kaynak"]) for x in d] == [("Liman", "04:49", "ekstre")]
        assert c.get("/v1/days/2026-11-22", headers=H).json()["harcamalar"] == []
        # Aynı posta yeniden çekilirse ikinci satır doğmaz.
        assert c.post("/v1/harcamalar", json={"harcamalar": [posta]}, headers=H).json()["eklenen"] == 0
        assert len(c.get("/v1/days/2026-11-21", headers=H).json()["harcamalar"]) == 1
