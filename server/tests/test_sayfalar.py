"""Defter sayfaları (Notion'un sayfası): yeni sayfa, düzenleme, çakışma, aynanın yerini alma,
yayıncının dosyaya yazması ve [[bağlantı]] / geri bağlantı."""
import json
from pathlib import Path

from conftest import H
from defter import koleksiyon as kol
from defter import render_collections as rc
from test_notes import make_client, vault_dir  # noqa: F401 — fixture

PAGES = "🧠 500-Knowledge/Koleksiyonlar/Sayfalar"


def items(c, key):
    r = c.get(f"/v1/collections/{key}", headers=H)
    assert r.status_code == 200, r.text
    return r.json()


def new_page(c, title, body="", key="kisisel", **data):
    r = c.post("/v1/collections/sayfalar/items", headers=H,
               json={"title": title, "body_md": body, "data": {"koleksiyon": key, **data}})
    assert r.status_code == 200, r.text
    return r.json()


def test_create_edit_conflict(tmp_path, vault_dir):
    with make_client(tmp_path, vault_dir) as c:
        col = items(c, "kisisel")
        assert col["pages"] is True and items(c, "kitaplar")["pages"] is False
        p = new_page(c, "Yeni plan", "İlk satır.")
        assert p["source"] == "sayfa" and p["editable"] and p["ref"].startswith("sayfalar:")
        # Koleksiyonda başta görünür; not ucu ham gövdeyi ve özeti verir.
        assert items(c, "kisisel")["items"][0]["title"] == "Yeni plan"
        n = c.get(f"/v1/notes/{p['ref']}", headers=H).json()
        assert n["body_raw"] == "İlk satır." and n["page_key"] == "sayfalar"
        # Doğru özetle düzenleme
        r = c.patch(f"/v1/collections/sayfalar/items/{p['ref']}", headers=H,
                    json={"body_md": "İkinci hâl.", "base_hash": n["body_hash"]})
        assert r.status_code == 200 and r.json()["body_md"] == "İkinci hâl."
        # Eski özetle düzenleme: çakışma, üzerine yazılmaz
        r = c.patch(f"/v1/collections/sayfalar/items/{p['ref']}", headers=H,
                    json={"body_md": "Eski kopyadan.", "base_hash": n["body_hash"]})
        assert r.status_code == 409 and r.json()["error"]["code"] == "conflict"
        assert c.get(f"/v1/notes/{p['ref']}", headers=H).json()["body_raw"] == "İkinci hâl."
        # Yalnız başlık değişikliği özet istemez
        r = c.patch(f"/v1/collections/sayfalar/items/{p['ref']}", headers=H, json={"title": "Plan"})
        assert r.status_code == 200 and r.json()["title"] == "Plan"


def test_page_rules(tmp_path, vault_dir):
    with make_client(tmp_path, vault_dir) as c:
        r = c.post("/v1/collections/sayfalar/items", headers=H, json={"title": "X", "data": {}})
        assert r.status_code == 422
        r = c.post("/v1/collections/sayfalar/items", headers=H,
                   json={"title": "X", "data": {"koleksiyon": "kitaplar"}})
        assert r.status_code == 422          # tablo koleksiyonuna sayfa açılmaz


def test_replaces_mirror_note(tmp_path, vault_dir):
    with make_client(tmp_path, vault_dir) as c:
        old = next(i for i in items(c, "kisisel")["items"] if i["title"] == "Hedefler")
        src = c.get(f"/v1/notes/{old['ref']}", headers=H).json()
        assert src["source"] == "notion-aynasi" and not src["editable"]
        p = new_page(c, "Hedefler", src["body_md"] + "\n\nYeni madde.", onceki=old["ref"])
        titles = [i["title"] for i in items(c, "kisisel")["items"]]
        assert titles.count("Hedefler") == 1                # ayna notu gizlendi
        assert c.get(f"/v1/notes/{p['ref']}", headers=H).json()["body_raw"].endswith("Yeni madde.")
        # Sayfanın yerine sayfa açılmaz
        r = c.post("/v1/collections/sayfalar/items", headers=H,
                   json={"title": "Y", "data": {"koleksiyon": "kisisel", "onceki": p["ref"]}})
        assert r.status_code == 422


def test_publisher_writes_page_file(tmp_path, vault_dir):
    with make_client(tmp_path, vault_dir) as c:
        p = new_page(c, "Yayın / deneme", "Gövde [[Hedefler]].", key="arastirmalar")
        db = Path(tmp_path / "data" / "defter.sqlite3")
    out = tmp_path / "applied.json"
    assert rc.apply(db, vault_dir / "🧠 500-Knowledge/Koleksiyonlar", out) == 0
    files = list((vault_dir / PAGES).glob("*.md"))
    assert [f.name for f in files] == ["Yayın deneme.md"]
    meta, body = kol.parse_record(files[0].read_text(encoding="utf-8"))
    assert meta["type"] == "sayfa" and meta["koleksiyon"] == "arastirmalar" and body == "Gövde [[Hedefler]]."
    assert json.loads(out.read_text())["applied"]
    assert kol.ref_for("sayfalar", meta["id"]) == p["ref"]
    # Dosyadan okununca (kuyruk yayımlanmış sayılınca da) sayfa yerinde
    with make_client(tmp_path, vault_dir) as c:
        assert any(i["title"] == "Yayın / deneme" for i in items(c, "arastirmalar")["items"])


def test_wikilinks_and_backlinks(tmp_path, vault_dir):
    with make_client(tmp_path, vault_dir) as c:
        hedef = next(i for i in items(c, "kisisel")["items"] if i["title"] == "Hedefler")
        p = new_page(c, "Bağlayan", "Bkz. [[Hedefler]] ve [[Kişisel/Hedefler|hedeflerim]], [[Olmayan]].")
        n = c.get(f"/v1/notes/{p['ref']}", headers=H).json()
        link = f"ikarus://not/{hedef['ref']}?k=kisisel"
        assert n["body_md"] == f"Bkz. [Hedefler]({link}) ve [hedeflerim]({link}), Olmayan."
        assert n["body_raw"].startswith("Bkz. [[Hedefler]]")
        back = c.get(f"/v1/notes/{hedef['ref']}", headers=H).json()["backlinks"]
        assert back == [{"ref": p["ref"], "title": "Bağlayan", "collection": "kisisel"}]
