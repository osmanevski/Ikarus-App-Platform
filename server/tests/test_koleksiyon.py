"""Koleksiyonlar: vault'ta kayıt başına dosya, Defter'den ekle/düzenle/sil, yayıncı uygular."""
import json
import shutil
from pathlib import Path

from fastapi.testclient import TestClient

from conftest import TOKEN, H
from defter import koleksiyon as kol
from defter import render_collections as rc
from defter.app import build_app
from defter.config import load_settings

ROOT = "🧠 500-Knowledge/Koleksiyonlar"
MIRROR = "🧠 500-Knowledge/Notion-Aynası"

BUNDLE = {
    "exported_at": "2026-11-19T09:19:35+00:00", "errors": [],
    "databases": {
        "filmler": {"label": "Film Listesi", "rows": [
            {"Film": "12 Angry Men", "Yıl": 1957, "Durum": "İzlendi", "Puanım (10)": 10,
             "Yönetmen": "Sidney Lumet", "Tür": "[\"Dram\"]", "Platformlar": "[\"MUBI\"]",
             "date:Watchlist Tarihi:start": "2023-12-09",
             "url": "https://app.notion.com/p/00000000000040008000000000000001"},
            {"Film": "The Thing", "Yıl": 1982, "Durum": "İzlenecek", "url": "https://app.notion.com/p/00000000000040008000000000000002"},
            {"Film": "The Thing", "Yıl": 2011, "Durum": "İzlenecek", "url": "https://app.notion.com/p/00000000000040008000000000000003"},
        ]},
        "kitaplar": {"label": "Kitap Listesi", "rows": [
            {"Kitaplar": "1984", "Yazar": "George Orwell", "Durum": "Okundu", "Dil": "İngilizce",
             "Sayfa Sayısı": "", "_body": "Here is the result of \"fetch\" for the Page with URL x as of y:\n\n"
             "{\"Dil\":\"İngilizce\"}\n\n## Notlar\n\nBüyük <b>Birader</b>.",
             "url": "https://app.notion.com/p/00000000000040008000000000000004"}]},
        "siirler": {"label": "Şiirler", "rows": [
            {"Şir": "<b>Selam Darağacı</b>", "Yazar": "[\"Nâzım Hikmet\"]", "Yıl": "1950",
             "_body": "Bir<br />İki", "url": "https://app.notion.com/p/00000000000040008000000000000005"}]},
    },
}


def migrated(tmp_path: Path) -> Path:
    vault = tmp_path / "vault"
    b = tmp_path / "bundle.json"
    b.write_text(json.dumps(BUNDLE, ensure_ascii=False), encoding="utf-8")
    assert rc.import_bundle(b, vault / ROOT) == 0
    return vault


def client(tmp_path: Path, vault: Path) -> TestClient:
    env = {"DEFTER_TOKEN": TOKEN, "DEFTER_DATA": str(tmp_path / "data"), "DEFTER_TRANSCRIBER": "fake",
           "DEFTER_ENGINE": "stub", "DEFTER_AUDIO_STORE": f"local:{tmp_path / 'drive'}",
           "DEFTER_VAULT": str(vault)}
    return TestClient(build_app(load_settings(env)))


def test_migration_files(tmp_path):
    root = migrated(tmp_path) / ROOT
    films = sorted(p.name for p in (root / "Filmler").glob("*.md"))
    assert films == ["12 Angry Men.md", "The Thing (2011).md", "The Thing.md"]
    meta, body = kol.parse_record((root / "Filmler/12 Angry Men.md").read_text())
    assert meta["id"] == "00000000-0000-4000-8000-000000000001"
    assert meta["izleme_listesi_tarihi"] == "2023-12-09" and meta["tur"] == ["Dram"] and meta["puan"] == 10
    meta, body = kol.parse_record((root / "Kitaplar/1984.md").read_text())
    assert body == "## Notlar\n\nBüyük **Birader**."
    assert "sayfa" not in meta
    meta, body = kol.parse_record((root / "Şiirler/Selam Darağacı.md").read_text())
    assert meta["yazar"] == "Nâzım Hikmet" and body == "Bir\nİki"
    # İkinci çalıştırma dolu klasöre dokunmaz.
    b = tmp_path / "bundle.json"
    assert rc.import_bundle(b, root) == 0
    assert len(list((root / "Filmler").glob("*.md"))) == 3


def test_obsidian_style_frontmatter():
    sch = kol.SCHEMAS["filmler"]
    rec = kol.record_from_file(sch, "---\ntitle: Dune\nid: abc\npuan: 8\ntur:\n  - Bilim Kurgu\n  - Dram\n---\nNot.\n", "Dune")
    assert rec.data == {"puan": 8, "tur": ["Bilim Kurgu", "Dram"]} and rec.body == "Not." and rec.ref == kol.ref_for("filmler", "abc")


def test_read_edit_publish(tmp_path):
    vault = migrated(tmp_path)
    with client(tmp_path, vault) as c:
        col = c.get("/v1/collections/filmler", headers=H).json()
        assert col["editable"] and col["columns"][0] == "Film" and len(col["items"]) == 3
        assert {f["key"] for f in col["schema"]} >= {"durum", "puan", "izleme_listesi_tarihi"}
        film = next(i for i in col["items"] if i["title"] == "12 Angry Men")
        assert film["fields"]["Puanım (10)"] == "10" and film["fields"]["Tür"] == "Dram"
        note = c.get(f"/v1/notes/{film['ref']}", headers=H).json()
        assert note["editable"] and note["data"]["platformlar"] == ["MUBI"]

        # Ekle
        r = c.post("/v1/collections/filmler/items", headers=H,
                   json={"title": "Dune: Part Two", "data": {"yil": "2024", "durum": "İzlendi", "puan": 9,
                                                             "tur": ["Bilim Kurgu"]}})
        assert r.status_code == 200, r.text
        dune = r.json()
        assert dune["fields"]["Yıl"] == "2024" and dune["data"]["puan"] == 9
        # Düzenle
        r = c.patch(f"/v1/collections/filmler/items/{film['ref']}", headers=H,
                    json={"data": {"puan": 9, "platformlar": None}, "body_md": "Jüri odası."})
        assert r.status_code == 200, r.text
        assert r.json()["fields"]["Puanım (10)"] == "9" and "Platformlar" not in r.json()["fields"]
        # Sil + geri al
        thing = next(i for i in col["items"] if i["title"] == "The Thing" and "1982" in i["fields"].get("Yıl", ""))
        assert c.delete(f"/v1/collections/filmler/items/{thing['ref']}", headers=H).status_code == 200
        titles = [i["title"] for i in c.get("/v1/collections/filmler", headers=H).json()["items"]]
        assert titles.count("The Thing") == 1 and "Dune: Part Two" in titles
        # Hatalı alan
        bad = c.patch(f"/v1/collections/filmler/items/{film['ref']}", headers=H, json={"data": {"yok": 1}})
        assert bad.status_code == 422
        bad = c.post("/v1/collections/filmler/items", headers=H, json={"data": {"puan": 3}})
        assert bad.status_code == 422
        db = Path(c.app.state.svc.db.path)

    # Yayıncı: kuyruğu vault deposunun bir kopyasına uygular.
    work = tmp_path / "work"
    shutil.copytree(vault, work)
    out = tmp_path / "applied.json"
    assert rc.apply(db, work / ROOT, out) == 0
    assert len(json.loads(out.read_text())["applied"]) == 3
    films = work / ROOT / "Filmler"
    meta, body = kol.parse_record((films / "12 Angry Men.md").read_text())
    assert meta["puan"] == 9 and "platformlar" not in meta and body == "Jüri odası."
    assert meta["izleme_listesi_tarihi"] == "2023-12-09"       # dokunulmayan alan kalır
    meta, _ = kol.parse_record((films / "Dune Part Two.md").read_text())
    assert meta["title"] == "Dune: Part Two" and meta["type"] == "film"
    assert not (films / "The Thing.md").exists() and (films / "The Thing (2011).md").exists()
    # İkinci uygulama idempotent.
    before = {p.name: p.read_text() for p in films.glob("*.md")}
    assert rc.apply(db, work / ROOT, out) == 0
    assert before == {p.name: p.read_text() for p in films.glob("*.md")}
    assert rc.mark(db, out, "abc123") == 0

    # Yayımlanan vault'u okuyan Defter aynı sonucu görür (bindirme çift uygulamaz).
    with client(tmp_path, work) as c:
        items = c.get("/v1/collections/filmler", headers=H).json()["items"]
        assert sorted(i["title"] for i in items) == ["12 Angry Men", "Dune: Part Two", "The Thing"]


def test_mirror_fallback_not_editable(tmp_path):
    vault = tmp_path / "vault"
    (vault / MIRROR).mkdir(parents=True)
    (vault / MIRROR / "Filmler.md").write_text("---\ntitle: F\n---\n\n| Film | Yıl |\n|---|---|\n| Dune | 2021 |\n")
    with client(tmp_path, vault) as c:
        col = c.get("/v1/collections/filmler", headers=H).json()
        assert col["editable"] is False and col["items"][0]["title"] == "Dune"
        r = c.post("/v1/collections/filmler/items", headers=H, json={"title": "X"})
        assert r.status_code == 409


def test_capture_creates_updates_and_refuses(tmp_path):
    from defter.koleksiyon_store import capture
    vault = migrated(tmp_path)
    with client(tmp_path, vault) as c:
        store = c.app.state.kstore
        answers = iter([
            '{"tur": "film", "baslik": "12 Angry Men", "yil": 1957, "durum": "İzlendi", "puan": 9, "not": "yine izledim"}',
            'Tamam: {"tur": "film", "baslik": "Dune: Part Two", "yil": 2024, "yonetmen": "Denis Villeneuve", "turler": ["Bilim Kurgu", "Uydurma"]}',
            '{"tur": "dizi", "baslik": "Stranger Things"}',
            '{"tur": "belirsiz", "soru": "kitap mı film mi?"}',
        ])
        llm = lambda p: next(answers)
        r = capture(store, "12 angry men izledim 9", llm)
        assert r["action"] == "updated" and r["fields"]["Puanım (10)"] == "9"
        r = capture(store, "Dune Part Two", llm)
        assert r["action"] == "created" and r["fields"]["Tür"] == "Bilim Kurgu" and r["fields"]["Durum"] == "İzlenecek"
        assert capture(store, "stranger things 5. sezon", llm)["action"] == "none"
        assert capture(store, "Masumiyet", llm)["action"] == "ask"
        items = c.get("/v1/collections/filmler", headers=H).json()["items"]
        angry = next(i for i in items if i["title"] == "12 Angry Men")
        assert angry["notion"].endswith("00000000000040008000000000000001") and angry["data"]["puan"] == 9
        dune = next(i for i in items if i["title"] == "Dune: Part Two")
        assert dune["notion"] is None and dune["data"]["izleme_listesi_tarihi"]
        assert c.post("/v1/collections/capture", headers=H, json={"text": "x"}).status_code == 503
