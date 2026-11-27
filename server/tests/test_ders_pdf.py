"""v1.5 Ders PDF'leri: ders sayfasında liste, kimlikle indirme, yol güvenliği."""
import os
import unicodedata
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from conftest import TOKEN, H
from defter.app import build_app
from defter.config import load_settings
from defter.ders_pdf import CoursePdfs, pdf_title
from test_notes import ders_vault, get, ref_of, vault_dir, write  # noqa: F401 — fixture'lar

PDF = b"%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n"


@pytest.fixture
def pdf_dir(tmp_path, ders_vault):
    d = tmp_path / "ders-pdf"
    # macOS'tan rsync'le gelen ad NFD olabilir; hub'daki ad NFC.
    k = d / unicodedata.normalize("NFD", "Genel Kimya")
    k.mkdir(parents=True)
    (k / "Kimya-Ezber-Notu-Telefon.pdf").write_bytes(PDF)
    (k / "Kimya-Vize-Calisma-Kagidi-Telefon.pdf").write_bytes(PDF + b"x")
    (k / ".gizli.pdf").write_bytes(PDF)
    (k / "notlar.txt").write_text("pdf değil")
    (k / "Sizinti.pdf").symlink_to(ders_vault / "🔐 400-Vault/Finans.md")
    a = d / unicodedata.normalize("NFD", "Olasılık Kuramı")
    a.mkdir()
    (a / "Olasilik-Ezber-Notu-Telefon.pdf").write_bytes(PDF)
    (d / "Sahipsiz").mkdir()
    (d / "Sahipsiz" / "X-Telefon.pdf").write_bytes(PDF)
    (d / "kokte.pdf").write_bytes(PDF)                    # ders klasörü dışında: sayılmaz
    (d / "Bag").symlink_to(ders_vault, target_is_directory=True)
    return d


def client(tmp_path, vault, pdfs):
    env = {"DEFTER_TOKEN": TOKEN, "DEFTER_DATA": str(tmp_path / "data"),
           "DEFTER_TRANSCRIBER": "fake", "DEFTER_ENGINE": "stub",
           "DEFTER_AUDIO_STORE": f"local:{tmp_path / 'drive'}", "DEFTER_VAULT": str(vault)}
    if pdfs is not None:
        env["DEFTER_DERS_PDF"] = str(pdfs)
    return TestClient(build_app(load_settings(env)))


def test_title():
    assert pdf_title("Kimya-Vize-Calisma-Kagidi-Telefon.pdf") == "Kimya Vize Calisma Kagidi"
    assert pdf_title("Ozet_notu.PDF") == "Ozet notu"


def test_scan_skips_hidden_symlinks_and_loose(pdf_dir):
    files = sorted(p.file for p in CoursePdfs(pdf_dir).scan())
    assert files == ["Kimya-Ezber-Notu-Telefon.pdf", "Kimya-Vize-Calisma-Kagidi-Telefon.pdf",
                     "Olasilik-Ezber-Notu-Telefon.pdf", "X-Telefon.pdf"]
    assert all(unicodedata.is_normalized("NFC", p.course) for p in CoursePdfs(pdf_dir).scan())
    assert CoursePdfs(pdf_dir / "yok").scan() == [] and CoursePdfs(None).scan() == []


def test_course_page_lists_and_serves(tmp_path, ders_vault, pdf_dir):
    with client(tmp_path, ders_vault, pdf_dir) as c:
        items = {i["title"]: i for i in get(c, "/v1/collections/ders")["items"]}
        assert items["Genel Kimya"]["pdf_count"] == 2
        assert items["Olasılık Kuramı"]["pdf_count"] == 1
        assert "pdf_count" not in items["Kimya ezber notu"]        # ders sayfası değil
        k = get(c, f"/v1/notes/{ref_of(c, 'ders', 'Genel Kimya')}")
        assert [(p["title"], p["file"], p["size"]) for p in k["pdfs"]] == [
            ("Kimya Ezber Notu", "Kimya-Ezber-Notu-Telefon.pdf", len(PDF)),
            ("Kimya Vize Calisma Kagidi", "Kimya-Vize-Calisma-Kagidi-Telefon.pdf", len(PDF) + 1)]
        assert k["pdfs"][0]["modified"].endswith("+00:00")
        n = get(c, f"/v1/notes/{ref_of(c, 'ders', 'Kimya ezber notu')}")
        assert "pdfs" not in n                                        # yalnız ders sayfası taşır
        pid = k["pdfs"][1]["id"]
        r = c.get(f"/v1/ders-pdf/{pid}", headers=H)
        assert r.status_code == 200 and r.content == PDF + b"x"
        assert r.headers["content-type"] == "application/pdf"
        assert r.headers["content-disposition"].startswith("inline")
        assert c.get(f"/v1/ders-pdf/{pid}").status_code == 401        # kimliksiz
        # Kimlik yol değildir: yol, gizli dosya, bozuk kimlik → 404.
        for bad in ("..%2F..%2Fetc%2Fpasswd", "Genel%20Kimya%2FKimya-Ezber-Notu-Telefon.pdf",
                    "0000000000000000", "ABCDEF0123456789", pid + "0", "%2E%2E"):
            r = c.get(f"/v1/ders-pdf/{bad}", headers=H)
            assert r.status_code == 404, bad
            assert r.json()["error"]["code"] in ("pdf_not_found", "not_found")


def test_ids_stable_across_nfc_nfd(tmp_path, pdf_dir):
    a = {p.file: p.id for p in CoursePdfs(pdf_dir).scan()}
    nfc = tmp_path / "nfc"
    (nfc / "Genel Kimya").mkdir(parents=True)
    (nfc / "Genel Kimya" / "Kimya-Ezber-Notu-Telefon.pdf").write_bytes(PDF)
    b = {p.file: p.id for p in CoursePdfs(nfc).scan()}
    assert b["Kimya-Ezber-Notu-Telefon.pdf"] == a["Kimya-Ezber-Notu-Telefon.pdf"]


def test_no_pdf_dir_course_has_empty_list(tmp_path, ders_vault):
    with client(tmp_path, ders_vault, None) as c:
        k = get(c, f"/v1/notes/{ref_of(c, 'ders', 'Genel Kimya')}")
        assert k["pdfs"] == []
        assert get(c, "/v1/collections/ders")["items"][0]["pdf_count"] == 0
        assert c.get("/v1/ders-pdf/0000000000000000", headers=H).status_code == 404


def test_dir_created_after_start(tmp_path, ders_vault):
    d = tmp_path / "sonra"
    with client(tmp_path, ders_vault, d) as c:
        ref = ref_of(c, "ders", "Olasılık Kuramı")
        assert get(c, f"/v1/notes/{ref}")["pdfs"] == []
        (d / "Olasılık Kuramı").mkdir(parents=True)
        (d / "Olasılık Kuramı" / "A-Telefon.pdf").write_bytes(PDF)
        assert [p["title"] for p in get(c, f"/v1/notes/{ref}")["pdfs"]] == ["A"]
