"""Ders notlarını yerinde düzenleme (Osman, 20 Kas: "Evet, onlar da")."""
import json
from pathlib import Path

from conftest import H
from test_notes import OKUL, ders_vault, get, make_client, ref_of, vault_dir  # noqa: F401

from defter import ders_edit as de
from defter import render_collections as rc

NOTE = "---\ntitle: X\nders: Fizik\n---\n\n# X\n\nEski gövde.\n<!-- gizli yorum -->\n"
HUB = "---\ndonem: G\n---\n\n# Ders\n\nGiriş.\n\n## A\n\nA metni.\n\n```\n## kod\n```\n\n## B\n\nB metni.\n"


def test_note_body_keeps_frontmatter_and_title():
    assert de.note_body(NOTE) == "Eski gövde.\n<!-- gizli yorum -->"      # ham: yorum korunur
    out = de.replace_note_body(NOTE, "Yeni gövde.")
    assert out == "---\ntitle: X\nders: Fizik\n---\n\n# X\n\nYeni gövde.\n"
    assert de.note_body(out) == "Yeni gövde."


def test_hub_section_replaces_only_that_section():
    assert de.hub_sections(HUB)["A"] == "A metni.\n\n```\n## kod\n```"     # çitteki ## bölüm değil
    out = de.replace_hub_section(HUB, "A", "Yeni A.")
    assert "## A\n\nYeni A.\n\n## B\n\nB metni.\n" in out and out.startswith(HUB.split("## A")[0])
    out2 = de.replace_hub_section(HUB, "B", "Yeni B.")
    assert out2.endswith("## B\n\nYeni B.\n") and "A metni." in out2


def test_safe_rel_only_okul_md():
    assert de.safe_rel(f"{OKUL}/Notlar/a.md")
    for bad in [f"{OKUL}/../🔐 400-Vault/x.md", "/etc/x.md", f"{OKUL}/a.txt", "🧠 500-Knowledge/a.md",
                f"{OKUL}/.gizli/a.md"]:
        assert not de.safe_rel(bad), bad


def test_edit_course_note_and_section_end_to_end(ders_vault, tmp_path):
    with make_client(tmp_path, ders_vault) as c:
        ref = ref_of(c, "ders", "Fizik notu")
        n = get(c, f"/v1/notes/{ref}")
        assert n["editable"] and n["body_raw"] == "F=ma"
        r = c.patch(f"/v1/collections/ders/items/{ref}", headers=H,
                    json={"body_md": "F=ma, a=F/m.", "base_hash": n["body_hash"]})
        assert r.status_code == 200, r.text
        assert get(c, f"/v1/notes/{ref}")["body_raw"] == "F=ma, a=F/m."     # yayımlanmadan görünür
        # Eski özetle: çakışma
        r = c.patch(f"/v1/collections/ders/items/{ref}", headers=H,
                    json={"body_md": "eski", "base_hash": n["body_hash"]})
        assert r.status_code == 409
        # Ders sayfası (hub bölümü): üretilmiş liste düzenlenen gövdeye girmez
        kref = ref_of(c, "ders", "Genel Kimya")
        k = get(c, f"/v1/notes/{kref}")
        assert "Bu dersin notları" not in k["body_raw"] and k["editable"]
        assert c.patch(f"/v1/collections/ders/items/{kref}", headers=H,
                       json={"body_md": "**Durum:** Vize bitti."}).status_code == 200
        k2 = get(c, f"/v1/notes/{kref}")
        assert k2["body_md"].startswith("**Durum:** Vize bitti.") and k2["body_md"].endswith("- Kimya ezber notu")
        # Notion aynasındaki eski ders notu bu yoldan düzenlenmez
        old = ref_of(c, "ders", "Komutlar Listesi")
        assert c.patch(f"/v1/collections/ders/items/{old}", headers=H, json={"body_md": "x"}).status_code == 409
    db = Path(tmp_path / "data" / "defter.sqlite3")
    out = tmp_path / "applied.json"
    # Vault kökü verilmeden ders düzenlemesi uygulanmaz, bekler
    rc.apply(db, ders_vault / "🧠 500-Knowledge/Koleksiyonlar", out)
    assert json.loads(out.read_text())["applied"] == []
    assert rc.apply(db, ders_vault / "🧠 500-Knowledge/Koleksiyonlar", out, ders_vault) == 0
    assert len(json.loads(out.read_text())["applied"]) == 2
    fizik = (ders_vault / f"{OKUL}/Fizik.md").read_text()
    assert fizik.startswith("---\ntitle: Fizik notu\n") and "# Fizik notu\n\nF=ma, a=F/m.\n" in fizik
    hub = (ders_vault / f"{OKUL}/Ders-Notlari.md").read_text()
    assert "## Genel Kimya\n\n**Durum:** Vize bitti.\n\n## Olasılık Kuramı" in hub
    assert "Bu dersin notları" not in hub


def test_publisher_rejects_unsafe_path(ders_vault, tmp_path):
    from defter.db import Database
    from defter.koleksiyon_store import SCHEMA
    db_path = tmp_path / "d.sqlite3"
    db = Database(db_path)
    c = db.connect()
    c.executescript(SCHEMA)
    c.execute("INSERT INTO collection_edits (key, rid, op, payload, created_at) VALUES (?,?,?,?,?)",
              ("ders-not", "x", "patch", json.dumps({"path": "🔐 400-Vault/Finans.md", "body_md": "x"}), "t"))
    c.commit(); c.close()
    out = tmp_path / "a.json"
    rc.apply(db_path, ders_vault / "🧠 500-Knowledge/Koleksiyonlar", out, ders_vault)
    assert json.loads(out.read_text())["skipped"][0]["error"] == "izinsiz yol"
