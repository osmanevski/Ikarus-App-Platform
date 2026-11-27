"""v1.6 Notlar görünümü: Notion simgeleri (emoji), kutucuk renkleri ve kapak görselleri."""
import json
import os

import pytest
from fastapi.testclient import TestClient

from conftest import TOKEN, H
from defter.app import build_app
from defter.config import load_settings
from defter.kapak import Covers
from defter.vault import split_emoji
from test_notes import MIRROR, OKUL, DERS_HUB, ders_vault, get, pages, ref_of, vault_dir, write  # noqa: F401

JPG = b"\xff\xd8\xff\xe0" + b"0" * 64


def client(tmp_path, vault, kapak=None):
    env = {"DEFTER_TOKEN": TOKEN, "DEFTER_DATA": str(tmp_path / "data"),
           "DEFTER_TRANSCRIBER": "fake", "DEFTER_ENGINE": "stub",
           "DEFTER_AUDIO_STORE": f"local:{tmp_path / 'drive'}", "DEFTER_VAULT": str(vault)}
    if kapak is not None:
        env["DEFTER_KAPAK"] = str(kapak)
    return TestClient(build_app(load_settings(env)))


@pytest.mark.parametrize("title,want", [
    ("🗺️ Moda 1951 Uydu Görüntüleri", ("🗺️", "Moda 1951 Uydu Görüntüleri")),
    ("🏛️ Alaeddin Tepesi", ("🏛️", "Alaeddin Tepesi")),
    ("📓 Kişisel", ("📓", "Kişisel")),
    ("👩‍💻 Kod", ("👩‍💻", "Kod")),                  # ZWJ dizisi tek simge
    ("🇹🇷 Türkiye", ("🇹🇷", "Türkiye")),             # bayrak
    ("Kişisel", (None, "Kişisel")),
    ("🎓", (None, "🎓")),                              # yalnız simge: başlık kalır
    ("🎓Ders", (None, "🎓Ders")),                       # boşluksuz: ayrılmaz
    ("1984", (None, "1984")),
    ("", (None, "")),
])
def test_split_emoji(title, want):
    assert split_emoji(title) == want


def test_page_and_collection_emoji(tmp_path, vault_dir):
    write(vault_dir, f"{MIRROR}/Arastirmalar.md", pages("🔬 Araştırmalar", "", [
        ("🗺️ Moda 1951", [], "Uydu."), ("Düz başlık", [], "x")]))
    with client(tmp_path, vault_dir) as c:
        a = get(c, "/v1/collections/arastirmalar")
        assert (a["emoji"], a["color"], a["cover"]) == ("🔬", "green", None)
        # Başlık değişmez (ref ve arama aynı kalır); simge ayrı alanda.
        assert [(i["title"], i["emoji"]) for i in a["items"]] == [("🗺️ Moda 1951", "🗺️"), ("Düz başlık", None)]
        n = get(c, f"/v1/notes/{ref_of(c, 'arastirmalar', '🗺️ Moda 1951')}")
        assert n["emoji"] == "🗺️" and n["cover"] is None
        hit = get(c, "/v1/search?q=moda")["results"][0]
        assert hit["emoji"] == "🗺️"
        k = get(c, "/v1/collections/kitaplar")      # aynada başlık "Kitap Listesi": varsayılan simge
        assert (k["emoji"], k["color"]) == ("📚", "blue")
        assert all(i["emoji"] is None for i in k["items"])


def test_course_icons_from_hub(tmp_path, ders_vault):
    hub = DERS_HUB.replace("donem: 2026-27 Güz\n", "donem: 2026-27 Güz\nikonlar:\n"
                           "  - Genel Kimya: 🎛️\n  - olasilik kurami: \"🧮\"\n  - Yok: 🫥\n")
    write(ders_vault, f"{OKUL}/Ders-Notlari.md", hub)
    with client(tmp_path, ders_vault) as c:
        items = get(c, "/v1/collections/ders")["items"]
        by = {i["title"]: i["emoji"] for i in items}
        assert by["Genel Kimya"] == "🎛️" and by["Olasılık Kuramı"] == "🧮"
        assert by["Kimya ezber notu"] is None
        n = get(c, f"/v1/notes/{ref_of(c, 'ders', 'Genel Kimya')}")
        assert n["title"] == "Genel Kimya" and n["emoji"] == "🎛️"


@pytest.fixture
def kapak_dir(tmp_path, vault_dir):
    d = tmp_path / "kapak"
    d.mkdir()
    (d / "ana-sayfa.jpg").write_bytes(JPG)
    (d / "kitaplar.jpg").write_bytes(JPG + b"k")
    (d / "moda.png").write_bytes(b"\x89PNG" + b"1" * 32)
    (d / "kotu.svg").write_text("<svg/>")
    (d / "bag.jpg").symlink_to(vault_dir / "🔐 400-Vault/Finans.md")
    (d / "kapaklar.json").write_text(json.dumps({
        "_not": "açıklama", "home": "ana-sayfa.jpg", "kitaplar": "kitaplar.jpg",
        "arastirmalar/Moda 1951": "moda.png",            # simgesiz yazılmış başlık da eşlenir
        "filmler": "kotu.svg", "siirler": "bag.jpg", "kisisel": "../vault/x.jpg", "ders": "yok.jpg",
    }), encoding="utf-8")
    write(vault_dir, f"{MIRROR}/Arastirmalar.md", pages("🔬 Araştırmalar", "", [("🗺️ Moda 1951", [], "Uydu.")]))
    return d


def test_covers(tmp_path, vault_dir, kapak_dir):
    with client(tmp_path, vault_dir, kapak_dir) as c:
        h = get(c, "/v1/home")
        assert h["cover"] and len(h["cover"]) == 16
        cards = {x["key"]: x["cover"] for x in h["collections"] + h["links"] + h["archive"]}
        assert cards["kitaplar"] and cards["kitaplar"] != h["cover"]
        # svg, sembolik bağ, kök dışı ve olmayan dosya: kapak yok.
        assert cards["filmler"] is None and cards["siirler"] is None
        assert cards["kisisel"] is None and cards["ders"] is None
        assert get(c, "/v1/collections/kitaplar")["cover"] == cards["kitaplar"]
        n = get(c, f"/v1/notes/{ref_of(c, 'arastirmalar', '🗺️ Moda 1951')}")
        assert n["cover"]
        r = c.get(f"/v1/kapak/{h['cover']}", headers=H)
        assert r.status_code == 200 and r.content == JPG
        assert r.headers["content-type"] == "image/jpeg" and "immutable" in r.headers["cache-control"]
        r = c.get(f"/v1/kapak/{n['cover']}", headers=H)
        assert r.headers["content-type"] == "image/png"
        assert c.get(f"/v1/kapak/{h['cover']}").status_code == 401
        for bad in ("0" * 16, "ana-sayfa.jpg", "..%2Fkapaklar.json", "ZZZZZZZZZZZZZZZZ"):
            r = c.get(f"/v1/kapak/{bad}", headers=H)
            assert r.status_code == 404, bad
        # Dosya değişince kimlik değişir (istemci önbelleği kimliğe bağlı).
        old = h["cover"]
        p = kapak_dir / "ana-sayfa.jpg"
        p.write_bytes(JPG + b"yeni")
        os.utime(p, ns=(p.stat().st_atime_ns, p.stat().st_mtime_ns + 10**9))
        new = get(c, "/v1/home")["cover"]
        assert new and new != old
        assert c.get(f"/v1/kapak/{old}", headers=H).status_code == 404


def test_covers_missing_dir_is_empty(tmp_path):
    assert Covers(None).for_key("home") is None
    assert Covers(tmp_path / "yok").for_key("home") is None
    (tmp_path / "k").mkdir()
    (tmp_path / "k" / "kapaklar.json").write_text("{bozuk")
    assert Covers(tmp_path / "k").for_key("home") is None
