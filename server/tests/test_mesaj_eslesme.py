"""22 Kas: mesaj günlüğü maddeleri saatleriyle gün yanıtına girer; yeniden içe aktarma çoğaltmaz."""
from fastapi.testclient import TestClient

from defter.app import build_app
from defter.config import load_settings

from conftest import H, TOKEN


def make(tmp_path):
    s = load_settings({"DEFTER_TOKEN": TOKEN, "DEFTER_DATA": str(tmp_path / "d"),
                       "DEFTER_AUDIO_STORE": f"local:{tmp_path / 'drive'}"})
    return TestClient(build_app(s))


def test_import_and_day_response(tmp_path):
    m = {"day": "2025-04-25", "madde": 3, "metin": "Akşam trene binip eve döndüm.",
         "kaynak": ["20:41", "21:33"], "tur": "anlik", "olay_saati": "21:33", "sohbet": "Grup"}
    with make(tmp_path) as c:
        assert c.post("/v1/mesaj-eslesme", json={"maddeler": [m]}, headers=H).json() == {"gun": 1, "madde": 1}
        assert c.post("/v1/mesaj-eslesme", json={"maddeler": [m]}, headers=H).json()["madde"] == 1
        d = c.get("/v1/days/2025-04-25", headers=H).json()
        assert d["mesaj_maddeleri"] == [{k: v for k, v in m.items() if k != "day"}]
        assert c.delete("/v1/mesaj-eslesme", params={"gun": "2025-04-25"}, headers=H).json() == {"silinen": 1}
        assert c.get("/v1/days/2025-04-25", headers=H).json()["mesaj_maddeleri"] == []


def test_rejects_bad_time(tmp_path):
    with make(tmp_path) as c:
        r = c.post("/v1/mesaj-eslesme", json={"maddeler": [{"day": "2025-04-25", "madde": 1, "metin": "x",
                                                            "tur": "anlik", "olay_saati": "25h"}]}, headers=H)
        assert r.status_code == 422
