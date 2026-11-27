"""v1.1 Notlarım: fixture vault ile her uç + gerçek vault'a duman testi."""
import json
import os
from datetime import datetime, timedelta
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from conftest import TOKEN, H, ist, uid
from defter import vault as vmod
from defter.app import build_app
from defter.config import load_settings
from defter.timeline import UTC, day_of
from defter.vault import Vault, find_match, notion_to_md, plain, tr_fold

MIRROR = "🧠 500-Knowledge/Notion-Aynası"
GUNLUK = "📓 700-Gunluk"
REAL_VAULT = Path(os.environ.get("DEFTER_TEST_VAULT", "/nonexistent"))  # gerçek vault ile duman testi

HEAD = """---
title: {title}
created: 2026-08-15
type: reference
status: 🟢 active
source: Notion (türetilmiş kopya)
exported: {exported}
records: 3
tags: [notion, ayna, salt-okunur]
---

> **Bu dosya Notion'dan üretildi. Elle düzenleme.**

"""

SCHEMA_DUMP = """<iconMetadata>null</iconMetadata>
<blank-page>This page is blank and has no content.</blank-page>

The SQLite table definition for this page's parent data source. Use these column names and option values to set this page's properties, create sibling pages, or query the data source.
Some columns or options are omitted. Fetch collection://0b8f for the full schema.
<sqlite-table>
CREATE TABLE IF NOT EXISTS "collection://0b8f" (
\turl TEXT UNIQUE,
\t"date:Tarih:start" TEXT, -- Use the expanded property (date:<column_name>:start) to set this value.
\t"Gün" TEXT
)
</sqlite-table>

---

<!-- dönüştürülemedi: <column_name> -->
<!-- dönüştürülemedi: <sqlite-table> -->
"""

KITAPLAR = HEAD.format(title="Kitap Listesi", exported="2026-11-18T07:25:54+00:00") + """# Kitap Listesi

| Kitaplar | Yazar | Tür | Durum | Dil |
|---|---|---|---|---|
| Yol Ayrımı | Kemal Tahir | Roman | Okunuyor | Türkçe |
| Ulysses | James Joyce | Roman | Planlandı | İngilizce |
| İstanbul Hatırası | Ahmet Ümit | Polisiye | Okundu | Türkçe |
| Boş Kitap | | Deneme | Planlandı | Türkçe |
| A \\| B | Yazar X | Deneme | Planlandı | Türkçe |

## Kayıt gövdeleri (3)

### Yol Ayrımı
*Dil: Türkçe · Yazar: Kemal Tahir · Durum: Okunuyor · Tür: Roman*

## Kısa Özet

Roman <b>1930</b>'da geçer; <mention url="https://app.notion.com/p/x">Esir Şehrin Mahpusu</mention> öncesi.
Satır<br/>kırılır. <code>a < b</code> ve <page url="https://app.notion.com/p/y">Bağlı Sayfa</page>.
<toggle>Gizli metin</toggle> kalır. Bağlantı: [Wiki](<https://tr.wikipedia.org/wiki/Yol_(roman)>)

### Eser Bilgisi

- **Yazar:** Kemal Tahir

### Ulysses
*Dil: İngilizce · Yazar: James Joyce · Durum: Planlandı · Tür: Roman*

<parent-data-source url="collection://ea41" name="Kitap Listesi"/>
<ancestor-2-database url="https://app.notion.com/p/7b33" title=""/>
""" + SCHEMA_DUMP.replace("---\n\n<!-- dönüştürülemedi: <column_name> -->\n<!-- dönüştürülemedi: <sqlite-table> -->\n", "") + """
### İstanbul Hatırası
*Dil: Türkçe · Yazar: Ahmet Ümit · Durum: Okundu · Tür: Polisiye*

ILIK bir sabah, gizemli bir cinayet.
"""

SIIRLER = HEAD.format(title="Şiirler", exported="2026-11-18T07:25:54+00:00") + """# Şiirler

| Şir | Yazar | Yıl |
|---|---|---|
| <b>Acıyı Bal Eyledik</b> | Hasan Hüseyin Korkmazgil | 1973 |

## Kayıt gövdeleri (1)

### <b>Acıyı Bal Eyledik</b>
*Yazar: Hasan Hüseyin Korkmazgil · Yıl: 1973*

<p />

bak şu bebelerin güzelliğine
"""

FILMLER = HEAD.format(title="Film Listesi", exported="2026-11-18T07:25:54+00:00") + """# Film Listesi

| Film | Yıl | Durum |
|---|---|---|
| Inception | 2010 | İzlendi |
| Akira | 1988 | İzlenecek |
"""


def pages(title: str, intro: str, records: list[tuple[str, list[str], str]]) -> str:
    out = HEAD.format(title=title, exported="2026-11-19T06:00:00+00:00").replace("type: reference", "type: note")
    out += f"# {title}\n\n"
    if intro:
        out += intro + "\n\n"
    for t, path, body in records:
        out += f"<!-- notion-record -->\n## {t}\n"
        if path:
            out += f"\n*Konum: {' › '.join(path)}*\n"
        out += f"\n{body or '*(boş)*'}\n\n"
    return out


DERS = pages("🎓 Ders Notları", "Üniversite ders notları.", [
    ("Görsel Programlama (MATLAB)", [], "1. Temizle: <code>clc</code>\n\n```matlab\nif a<b> 0\n  disp('<b>x</b>')\nend\n```\n"),
    ("Komutlar Listesi", ["Görsel Programlama (MATLAB)"], "<ul>\n<li>\nOver-charge koruma\n</li>\n</ul>\n<h2>\n BMS \n</h2>"),
])
KISISEL = pages("Kişisel", "", [
    ("Hedefler", [], "Bu yıl **maraton** koşmak."),
    ("Okuma Alışkanlığı", ["Hedefler"], ""),
])
YER_IMLERI = pages("Yer imleri", "Kaydedilen bağlantılar burada.", [])
ARSIV = pages("Arşiv", "", [("Eski Proje", [], "Arşivdeki not.")])
ANA_SAYFA = HEAD.format(title="🧭 Ana Sayfa", exported="2026-11-19T06:00:00+00:00").replace(
    "tags: [notion, ayna, salt-okunur]\n---",
    'tags: [notion, ayna, salt-okunur]\ndevam_et:\n  - title: "İstanbul Hatırası"\n    url: "https://app.notion.com/p/c"\n'
    '  - title: "Yol Ayrımı"\n    url: "https://app.notion.com/p/a"\n'
    '  - title: "Notion\'da kalan sayfa"\n    url: "https://app.notion.com/p/b"\n---') + "# 🧭 Ana Sayfa\n"


def journal_md(day: str, body: str, ozet: str = "", kisiler: str = "[]", yerler: str = "[]",
               etiketler: str = "[]", source: str = "Notion (türetilmiş kopya)") -> str:
    return (f"---\ntitle: {day}\ncreated: {day}\ndate: {day}\ntype: gunluk\ndurum: ⚪ Kapalı\n"
            f"ozet: {json.dumps(ozet, ensure_ascii=False)}\nkisiler: {kisiler}\nyerler: {yerler}\n"
            f"etiketler: {etiketler}\nsource: {source}\n---\n\n# {day}\n\n"
            + (f"> {ozet}\n\n" if ozet and "Notion" in source else "") + body)


def write(root: Path, rel: str, text: str) -> Path:
    p = root / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text, encoding="utf-8")
    return p


TODAY = day_of(datetime.now(UTC))


@pytest.fixture
def vault_dir(tmp_path: Path) -> Path:
    root = tmp_path / "vault"
    write(root, f"{MIRROR}/Kitaplar.md", KITAPLAR)
    write(root, f"{MIRROR}/Siirler.md", SIIRLER)
    write(root, f"{MIRROR}/Filmler.md", FILMLER)
    write(root, f"{MIRROR}/Ders-Notlari.md", DERS)
    write(root, f"{MIRROR}/Kisisel.md", KISISEL)
    write(root, f"{MIRROR}/Yer-Imleri.md", YER_IMLERI)
    write(root, f"{MIRROR}/Arsiv.md", ARSIV)
    write(root, f"{MIRROR}/Ana-Sayfa.md", ANA_SAYFA)
    # Notion: boş gün (gerçek 2026-11-17 biçimi), dolu gün, bugün.
    write(root, f"{GUNLUK}/2026/2026-11-17.md",
          journal_md("2026-11-17", SCHEMA_DUMP).replace("ozet: \"\"", "ozet: \"\""))
    write(root, f"{GUNLUK}/2026/2026-10-12.md",
          journal_md("2026-10-12", "Bugün <b>okula</b> erken gittim, kütüphanede İstanbul tarihi çalıştım.\n",
                     ozet='Okula erken gitti; "Taslak" işleri.', kisiler="[Can, Ece]",
                     etiketler="[okul, iş]"))
    write(root, f"{GUNLUK}/{TODAY.year}/{TODAY.isoformat()}.md",
          journal_md(TODAY.isoformat(), "Bugünün notu.\n", ozet="Bugün yazdı."))
    # Mesajlar: aynı gün (2026-10-12) ikinci kaynak + eski yıl.
    write(root, f"{GUNLUK}/mesajlardan/2026/2026-10-12.md",
          journal_md("2026-10-12", "- Can ile konuştum.\n", ozet="Can ile konuştu.",
                     kisiler="[Can, Deniz]", yerler="[Yoğurtçu Parkı]", source="Mesajlar (geriye dönük, Jarvis)"))
    write(root, f"{GUNLUK}/mesajlardan/2022/2022-03-05.md",
          journal_md("2022-03-05", "- ILIK bir gündü, Moda'ya gittim.\n", ozet="Moda'ya gitti.",
                     yerler="[Moda]", source="Mesajlar (geriye dönük, Jarvis)"))
    write(root, f"{GUNLUK}/index.md", "# dizin\n")
    # Asla okunmamalı.
    write(root, "🔐 400-Vault/Finans.md", "gizlikelime banka hesabı\n")
    return root


def make_client(tmp_path: Path, vault: Path | None):
    env = {"DEFTER_TOKEN": TOKEN, "DEFTER_DATA": str(tmp_path / "data"),
           "DEFTER_TRANSCRIBER": "fake", "DEFTER_ENGINE": "stub",
           "DEFTER_AUDIO_STORE": f"local:{tmp_path / 'drive'}"}
    if vault is not None:
        env["DEFTER_VAULT"] = str(vault)
    return TestClient(build_app(load_settings(env)))


@pytest.fixture
def nc(tmp_path, vault_dir):
    with make_client(tmp_path, vault_dir) as c:
        yield c


def get(c, url):
    r = c.get(url, headers=H)
    assert r.status_code == 200, r.text
    return r.json()


def ref_of(c, key, title):
    items = get(c, f"/v1/collections/{key}")["items"]
    return next(i["ref"] for i in items if i["title"] == title)


# ---------------------------------------------------------------- birim

def test_turkish_casefold():
    assert tr_fold("İSTANBUL") == "istanbul"
    assert tr_fold("ILIK") == "ılık"
    assert "İstanbul".lower() != "istanbul"          # Python'un hatası; bu yüzden tr_fold
    assert find_match("istanbul", "Güzel İstanbul") == 6
    assert find_match("ılık", "ILIK bir sabah") == 0
    assert find_match("ILIK", "ılık su") == 0
    assert find_match("ılık", "ilik") == -1          # Türkçe harfli sorgu kesin kural
    assert find_match("inception", "Inception") == 0  # ASCII sorgu i/ı ayrımı gözetmez


def test_notion_html_to_markdown():
    md = notion_to_md('<b>Kalın</b> <i>eğik</i> <code>x<y</code><br>alt '
                      '<mention url="u">Ad</mention> <page url="p">Sayfa</page> '
                      '<custom-tag a="1">metin</custom-tag> [L](<https://a.b/c_(d)>)')
    assert md == "**Kalın** *eğik* `x<y`\nalt Ad Sayfa metin [L](<https://a.b/c_(d)>)"
    assert notion_to_md("```\n<b>kod</b>\n```") == "```\n<b>kod</b>\n```"
    assert notion_to_md(SCHEMA_DUMP) == ""
    assert notion_to_md("*(boş)*") == ""
    assert plain(r"ChatGPT\_dokum <b>x</b>") == "ChatGPT_dokum x"


# ---------------------------------------------------------------- uçlar

def test_new_endpoints_need_auth(nc):
    for u in ("/v1/home", "/v1/collections/kitaplar", "/v1/notes/kitaplar:000000000000",
              "/v1/journal", "/v1/search?q=a"):
        assert nc.get(u).status_code == 401


def test_home(nc):
    h = get(nc, "/v1/home")
    assert [c["key"] for c in h["collections"]] == ["kisisel", "kitaplar", "filmler", "siirler", "ders", "arastirmalar"]
    counts = {c["key"]: c["count"] for c in h["collections"]}
    assert counts == {"kisisel": 2, "kitaplar": 5, "filmler": 2, "siirler": 1, "ders": 2, "arastirmalar": 0}
    # v1.6: Notion simgesi (aynanın başlığında yoksa varsayılan) + kutucuk rengi + kapak.
    assert h["collections"][0] == {"key": "kisisel", "label": "Kişisel", "icon": "person.text.rectangle", "count": 2,
                                   "emoji": "📓", "color": "gray", "cover": None}
    assert h["links"] == [{"key": "yer-imleri", "label": "Yer imleri", "icon": "bookmark", "count": 0,
                           "emoji": "🌐", "color": "blue", "cover": None}]
    assert h["archive"][0]["count"] == 1
    # boş Notion günü (11-17) sayılmaz; 10-12 iki kaynaklı tek gün.
    assert h["archive"][1] == {"key": "gunluk", "label": "Günlükler", "icon": "calendar", "count": 3,
                               "emoji": "📅", "color": "yellow", "cover": None}
    assert h["continue"] == [
        {"title": "Yol Ayrımı", "collection": "kitaplar", "ref": ref_of(nc, "kitaplar", "Yol Ayrımı"), "emoji": None},
        {"title": "Notion'da kalan sayfa", "collection": None, "ref": None, "emoji": None}]
    assert h["cover"] is None
    assert h["today"] == {"day": TODAY.isoformat(), "entry_count": 0, "first_line": None, "has_journal": True}
    assert h["mirror_exported"] == "2026-11-19T06:00:00+00:00"


def test_collection_table(nc):
    c = get(nc, "/v1/collections/kitaplar")
    assert c["kind"] == "table" and c["label"] == "Kitaplar" and c["intro"] is None
    assert c["columns"] == ["Kitaplar", "Yazar", "Tür", "Durum", "Dil"]
    assert c["facets"] == {"Durum": ["Planlandı", "Okunuyor", "Okundu"]}
    yol = c["items"][0]
    assert yol["title"] == "Yol Ayrımı" and yol["has_body"] is True
    assert yol["fields"] == {"Yazar": "Kemal Tahir", "Tür": "Roman", "Durum": "Okunuyor", "Dil": "Türkçe"}
    assert yol["subtitle"] == "Kemal Tahir · Roman"
    assert yol["ref"].startswith("kitaplar:") and len(yol["ref"]) == len("kitaplar:") + 12
    by = {i["title"]: i for i in c["items"]}
    assert by["Ulysses"]["has_body"] is False            # yalnız blank-page + şema
    assert by["Boş Kitap"]["subtitle"] == "Deneme · Planlandı"
    assert "A | B" in by                                  # \| kaçışı
    assert [i["title"] for i in get(nc, "/v1/collections/kitaplar?status=Okunuyor")["items"]] == ["Yol Ayrımı"]
    assert [i["title"] for i in get(nc, "/v1/collections/kitaplar?q=istanbul")["items"]] == ["İstanbul Hatırası"]
    assert [i["title"] for i in get(nc, "/v1/collections/kitaplar?q=JOYCE")["items"]] == ["Ulysses"]
    s = get(nc, "/v1/collections/siirler")
    assert s["items"][0]["title"] == "Acıyı Bal Eyledik" and s["items"][0]["has_body"] is True
    assert "facets" in s and s["facets"] == {}


def test_collection_pages_and_missing(nc, tmp_path):
    d = get(nc, "/v1/collections/ders")
    assert d["kind"] == "pages" and d["intro"] == "Üniversite ders notları." and d["columns"] == []
    assert [i["subtitle"] for i in d["items"]] == ["Temizle: clc if a<b> 0 disp('<b>x</b>') end",
                                                   "Görsel Programlama (MATLAB)"]
    y = get(nc, "/v1/collections/yer-imleri")
    assert y["items"] == [] and y["intro"] == "Kaydedilen bağlantılar burada."
    k = get(nc, "/v1/collections/kisisel")
    assert [i["has_body"] for i in k["items"]] == [True, False]
    a = get(nc, "/v1/collections/arastirmalar")             # dosya yok → boş, hata yok
    assert a["items"] == [] and a["label"] == "Araştırmalar"
    r = nc.get("/v1/collections/yok", headers=H)
    assert r.status_code == 404 and r.json()["error"]["code"] == "collection_not_found"


def test_note_body_markdown(nc):
    n = get(nc, f"/v1/notes/{ref_of(nc, 'kitaplar', 'Yol Ayrımı')}")
    assert n["collection"] == "kitaplar" and n["source"] == "notion-aynasi" and n["parent_path"] == []
    body = n["body_md"]
    assert body.startswith("## Kısa Özet")
    assert "Roman **1930**'da geçer; Esir Şehrin Mahpusu öncesi." in body
    assert "Satır\nkırılır. `a < b` ve Bağlı Sayfa." in body
    assert "Gizli metin kalır." in body and "<" not in body.replace("`a < b`", "").replace("(<https", "")
    assert "### Eser Bilgisi" in body                     # gövdenin kendi ### başlığı kayıtta kalır
    assert get(nc, f"/v1/notes/{ref_of(nc, 'kitaplar', 'Ulysses')}")["body_md"] == ""
    d = get(nc, f"/v1/notes/{ref_of(nc, 'ders', 'Komutlar Listesi')}")
    assert d["parent_path"] == ["Görsel Programlama (MATLAB)"]
    assert d["body_md"] == "- Over-charge koruma\n\n## BMS"
    m = get(nc, f"/v1/notes/{ref_of(nc, 'ders', 'Görsel Programlama (MATLAB)')}")["body_md"]
    assert "```matlab\nif a<b> 0\n  disp('<b>x</b>')\nend\n```" in m   # kod bloğu dokunulmaz


OKUL = "🏰 300-Projects/Okul-EEM"
DERS_HUB = """---
title: Ders Notları — 2026-27 Güz
donem: 2026-27 Güz
---

# Ders Notları — 2026-27 Güz

Bu dönemin dersleri. [[🏰 300-Projects/Okul-EEM/README|Okul]] · [kâğıt](</tmp/dersler/a.pdf>)

## Genel Kimya

**Durum:** Vize 6 Kas.

```
## kod içinde başlık sayılmaz
```

## Olasılık Kuramı

### Vize
- Test.
"""


def course_note(title, ders, body, extra=""):
    return f"---\ntitle: {title}\nstatus: 🟢 active\nders: {ders}\n{extra}---\n\n# {title}\n\n{body}\n"


@pytest.fixture
def ders_vault(vault_dir):
    write(vault_dir, f"{OKUL}/Ders-Notlari.md", DERS_HUB)
    write(vault_dir, f"{OKUL}/Olasilik-Ezber.md", course_note("Olasılık ezber notu", "Olasılık Kuramı",
                                                           "p→q ≡ ¬p∨q. Bkz. [[Vize-Haftasi|vize haftası]]."))
    write(vault_dir, f"{OKUL}/Notlar/Kimya-Ezber.md", course_note("Kimya ezber notu", "genel kimya",
                                                                    "| s | t |\n|---|---|\n| 1/s | 1 |"))
    write(vault_dir, f"{OKUL}/Odev.md", course_note("Gizli ödev", "Olasılık Kuramı", "mail", "sensitivity: sensitive\n"))
    write(vault_dir, f"{OKUL}/Fizik.md", course_note("Fizik notu", "Fizik", "F=ma"))
    write(vault_dir, f"{OKUL}/README.md", "---\ntitle: Okul\n---\n\n# Okul\n")   # ders: yok → girmez
    (vault_dir / f"{OKUL}/Notlar/Sizinti.md").symlink_to(vault_dir / "🔐 400-Vault/Finans.md")
    return vault_dir


def test_ders_from_vault_hub(ders_vault, tmp_path):
    v = Vault(ders_vault)
    with make_client(tmp_path, ders_vault) as c:
        d = get(c, "/v1/collections/ders")
        assert d["kind"] == "pages"
        assert d["intro"] == "Bu dönemin dersleri. Okul · kâğıt"
        rows = [(i["title"], i["subtitle"]) for i in d["items"]]
        assert rows == [
            ("Genel Kimya", "2026-27 Güz"),
            ("Kimya ezber notu", "Genel Kimya"),
            ("Olasılık Kuramı", "2026-27 Güz"),
            ("Olasılık ezber notu", "Olasılık Kuramı"),
            ("Fizik notu", "Fizik"),                                 # hub'da bölümü yok, yine görünür
            ("Görsel Programlama (MATLAB)", "Eski notlar (Notion)"),
            ("Komutlar Listesi", "Eski notlar (Notion) › Görsel Programlama (MATLAB)"),
        ]
        k = get(c, f"/v1/notes/{ref_of(c, 'ders', 'Genel Kimya')}")
        assert k["parent_path"] == ["2026-27 Güz"]
        assert "## kod içinde başlık sayılmaz" in k["body_md"]
        assert k["body_md"].endswith("### Bu dersin notları\n\n- Kimya ezber notu")
        a = get(c, f"/v1/notes/{ref_of(c, 'ders', 'Olasılık ezber notu')}")
        assert a["body_md"] == "p→q ≡ ¬p∨q. Bkz. vize haftası."     # H1 ve wikilink atılır
        assert get(c, "/v1/search?q=gizlikelime")["results"] == []
        assert "Gizli ödev" not in [r["title"] for r in get(c, "/v1/search?q=ödev")["results"]]
        assert get(c, "/v1/home")["collections"][4] == {"key": "ders", "label": "Ders Notları",
                                                        "icon": "graduationcap", "count": 7,
                                                        "emoji": "🎓", "color": "purple", "cover": None}
    # Eski Notion notlarının ref'i hub gelince değişmez.
    (ders_vault / f"{OKUL}/Ders-Notlari.md").rename(ders_vault / f"{OKUL}/hub.txt")
    with make_client(tmp_path / "b", ders_vault) as c2:
        old = ref_of(c2, "ders", "Komutlar Listesi")
        assert [i["title"] for i in get(c2, "/v1/collections/ders")["items"]] == [
            "Görsel Programlama (MATLAB)", "Komutlar Listesi"]       # hub yok → eski davranış
    (ders_vault / f"{OKUL}/hub.txt").rename(ders_vault / f"{OKUL}/Ders-Notlari.md")
    with make_client(tmp_path / "c", ders_vault) as c3:
        assert ref_of(c3, "ders", "Komutlar Listesi") == old
    # Not dosyası değişince bir sonraki okumada görünür (mtime önbelleği).
    assert len(v.collection("ders").items) == 7
    write(ders_vault, f"{OKUL}/Notlar/Yeni.md", course_note("Yeni not", "Olasılık Kuramı", "x"))
    assert len(v.collection("ders").items) == 8


def test_note_refs_stable_and_not_paths(nc, tmp_path, vault_dir):
    ref = ref_of(nc, "kitaplar", "Yol Ayrımı")
    with make_client(tmp_path / "b", vault_dir) as c2:
        assert ref_of(c2, "kitaplar", "Yol Ayrımı") == ref
    for bad in ("..%2F..%2F%F0%9F%94%90%20400-Vault%2FFinans.md", "kitaplar:..", "gun:2026-10-12",
                "kitaplar:zzzzzzzzzzzz", "Kitaplar.md"):
        r = nc.get(f"/v1/notes/{bad}", headers=H)
        assert r.status_code == 404, bad


def test_journal_list(nc):
    eid = uid()
    meta = {"id": eid, "created_at": ist(2026, 10, 12, 21).isoformat(), "kind": "text", "text": "Defter notu Can"}
    assert nc.post("/v1/entries", headers=H, data={"meta": json.dumps(meta)}).status_code == 202
    j = get(nc, "/v1/journal")["days"]                   # son 60 gün
    days = [d["day"] for d in j]
    assert TODAY.isoformat() in days and "2022-03-05" not in days and "2026-11-17" not in days
    assert days == sorted(days, reverse=True)
    j = get(nc, "/v1/journal?from=2026-10-01&to=2026-10-31")["days"]
    assert j == [{"day": "2026-10-12", "ozet": 'Okula erken gitti; "Taslak" işleri.',
                  "kisiler": ["Can", "Ece", "Deniz"], "yerler": ["Yoğurtçu Parkı"],
                  "etiketler": ["okul", "iş"], "sources": ["notion", "mesajlar", "defter"],
                  "entry_count": 1,
                  "onizleme": "Bugün okula erken gittim, kütüphanede İstanbul tarihi çalıştım. Can ile konuştum."}]
    q = get(nc, "/v1/journal?q=ılık")["days"]             # tüm yıllar
    assert [d["day"] for d in q] == ["2022-03-05"] and q[0]["sources"] == ["mesajlar"]
    assert [d["day"] for d in get(nc, "/v1/journal?q=defter notu")["days"]] == ["2026-10-12"]
    r = nc.get("/v1/journal?from=2026-10-10&to=2026-10-01", headers=H)
    assert r.status_code == 422 and r.json()["error"]["code"] == "invalid_range"


def test_day_journal_field(nc):
    d = get(nc, "/v1/days/2026-10-12")
    # v1.3 (Osman, 19 Kas): iki kaynaklı gün tek belgede birleşir; Notion üstte, mesajlardan altta.
    assert [x["source"] for x in d["journal"]] == ["notion+mesajlar"]
    assert d["journal"][0]["body_md"] == ("Bugün **okula** erken gittim, kütüphanede İstanbul tarihi çalıştım.\n\n"  # "> özet" tekrarı atılır
                                          "## Mesajlardan\n\n- Can ile konuştum.")
    assert d["fields"] == {"ozet": 'Okula erken gitti; "Taslak" işleri.', "kisiler": ["Can", "Ece", "Deniz"],
                           "yerler": ["Yoğurtçu Parkı"], "etiketler": ["okul", "iş"]}
    blank = get(nc, "/v1/days/2026-11-17")               # Notion boş sayfası
    assert blank["journal"] == [] and blank["fields"]["ozet"] is None
    assert "grid" in blank and len(blank["grid"]) == 48  # v1 alanları yerinde


def test_search(nc):
    eid = uid()
    meta = {"id": eid, "created_at": ist(2026, 11, 2, 10).isoformat(), "kind": "text",
            "text": "İstanbul'a bilet baktım"}
    nc.post("/v1/entries", headers=H, data={"meta": json.dumps(meta)})
    res = get(nc, "/v1/search?q=istanbul")["results"]
    kinds = [(r["kind"], r["title"]) for r in res]
    assert kinds[0] == ("note", "İstanbul Hatırası")
    assert ("entry", "2026-11-02 · Not") in kinds and ("day", "2026-10-12") in kinds
    day = next(r for r in res if r["kind"] == "day")
    assert day["ref"] == "gun:2026-10-12" and day["day"] == "2026-10-12" and day["collection"] is None
    assert "İstanbul" in day["snippet"] and len(day["snippet"]) <= 122
    ent = next(r for r in res if r["kind"] == "entry")
    assert ent["ref"] == eid and ent["day"] == "2026-11-02"
    ilik = get(nc, "/v1/search?q=ılık")["results"]
    assert {(r["kind"], r["title"]) for r in ilik} == {("note", "İstanbul Hatırası"), ("day", "2022-03-05")}
    note = next(r for r in ilik if r["kind"] == "note")
    assert note["collection"] == "kitaplar" and "ILIK" in note["snippet"]
    assert get(nc, "/v1/search?q=inception")["results"][0]["title"] == "Inception"
    assert get(nc, "/v1/search?q=gizlikelime")["results"] == []     # 🔐 400-Vault okunmaz
    r = nc.get("/v1/search?q=%20", headers=H)
    assert r.status_code == 422 and r.json()["error"]["code"] == "query_required"


def test_no_vault_gives_empty_valid_answers(tmp_path):
    for vault in (None, tmp_path / "yok"):
        with make_client(tmp_path / str(bool(vault)), vault) as c:
            h = get(c, "/v1/home")
            assert all(x["count"] == 0 for x in h["collections"] + h["links"] + h["archive"])
            assert h["continue"] == [] and h["mirror_exported"] is None and h["today"]["has_journal"] is False
            k = get(c, "/v1/collections/kitaplar")
            assert k["items"] == [] and k["columns"] == [] and k["facets"] == {}
            assert get(c, "/v1/journal")["days"] == []
            assert get(c, "/v1/search?q=kitap")["results"] == []
            assert get(c, "/v1/days/2026-10-12")["journal"] == []


def test_forbidden_vault_paths(vault_dir, tmp_path):
    # Ayna dosyası 🔐 400-Vault'a sembolik bağ olsa bile okunmaz.
    target = vault_dir / f"{MIRROR}/Kisisel.md"
    target.unlink()
    target.symlink_to(vault_dir / "🔐 400-Vault/Finans.md")
    v = Vault(vault_dir)
    assert v.collection("kisisel").exists is False
    assert v._safe("🔐 400-Vault/Finans.md") is None
    assert v._safe("../dışarı.md") is None
    assert Vault(vault_dir / "🔐 400-Vault").root is None
    # Günlük klasöründe sembolik bağ da atlanır.
    link = vault_dir / f"{GUNLUK}/2026/2026-01-01.md"
    link.symlink_to(vault_dir / "🔐 400-Vault/Finans.md")
    assert "2026-01-01" not in v.journal()
    with make_client(tmp_path / "f", vault_dir) as c:
        assert get(c, "/v1/search?q=gizlikelime")["results"] == []


def test_mtime_cache(vault_dir, monkeypatch):
    v = Vault(vault_dir)
    calls = {"n": 0}
    real = vmod.parse_table_file

    def counting(*a):
        calls["n"] += 1
        return real(*a)

    monkeypatch.setattr(vmod, "parse_table_file", counting)
    assert len(v.collection("filmler").items) == 2
    assert len(v.collection("filmler").items) == 2
    assert calls["n"] == 1                               # değişmeyen dosya yeniden ayrıştırılmaz
    p = vault_dir / f"{MIRROR}/Filmler.md"
    p.write_text(FILMLER + "| Ran | 1985 | İzlenecek |\n", encoding="utf-8")
    st = p.stat()
    os.utime(p, ns=(st.st_atime_ns, st.st_mtime_ns + 1_000_000_000))
    assert [n.title for n in v.collection("filmler").items][-1] == "Ran"
    assert calls["n"] == 2
    before = len(v.journal())
    write(vault_dir, f"{GUNLUK}/mesajlardan/2023/2023-05-05.md", journal_md("2023-05-05", "- yeni\n"))
    assert len(v.journal()) == before + 1


# ---------------------------------------------------------------- gerçek vault (salt-okunur)

@pytest.mark.skipif(not (REAL_VAULT / MIRROR / "Kitaplar.md").exists(), reason="gerçek vault yok")
def test_real_vault_smoke(tmp_path):
    with make_client(tmp_path, REAL_VAULT) as c:
        h = get(c, "/v1/home")
        counts = {x["key"]: x["count"] for x in h["collections"]}
        assert counts["kitaplar"] == 112
        assert 700 <= counts["filmler"] <= 800
        assert h["archive"][1]["count"] > 1000
        k = get(c, "/v1/collections/kitaplar")
        assert {"Okunuyor", "Okundu", "Planlandı"} <= set(k["facets"]["Durum"])
        assert all(i["fields"].get("Durum") == "Okunuyor"
                   for i in get(c, "/v1/collections/kitaplar?status=Okunuyor")["items"])
        d = get(c, "/v1/days/2026-10-12")
        assert d["journal"] and d["journal"][0]["body_md"]
        assert "<blank-page>" not in json.dumps(d) and "sqlite-table" not in json.dumps(d)
        assert get(c, "/v1/days/2026-11-17")["journal"] == [] or all(
            "sqlite" not in x["body_md"] for x in get(c, "/v1/days/2026-11-17")["journal"])
        res = get(c, "/v1/search?q=istanbul")["results"]
        assert res and {r["kind"] for r in res} >= {"note", "day"}
        assert get(c, "/v1/journal?q=istanbul")["days"]


def test_yer_imleri_links_become_items():
    from defter.vault import extract_links, parse_pages_file
    text = HEAD.format(title="🌐 Yer imleri", exported="2026-11-19T06:00:00+00:00") + """
# 🌐 Yer imleri

Kaydedilenler.

<columns>
<column><bookmark source="https://a.example/x" /></column>
</columns>

[https://x.com/u/status/1](https://x.com/u/status/1)

<embed source="https://a.example/x" />

http://radio.garden
"""
    assert extract_links(text) == ["https://a.example/x", "https://x.com/u/status/1", "http://radio.garden"]
    _, intro, notes = parse_pages_file("yer-imleri", text)
    assert intro == "Kaydedilenler."
    assert [n.url for n in notes] == ["https://a.example/x", "https://x.com/u/status/1", "http://radio.garden"]
    assert len({n.ref for n in notes}) == 3


def test_research_from_vault(tmp_path, vault_dir):
    """Araştırmalar vault klasöründen: en yeni önce, aynadan taşınan ref'ini ve simgesini korur,
    README giriş olur ve listede yer almaz, taşınmamış ayna sayfası sonda kalır."""
    write(vault_dir, f"{MIRROR}/Arastirmalar.md", pages("🔬 Araştırmalar", "Eski giriş", [
        ("🗺️ Moda 1951", [], "Uydu."), ("Taşınmamış", [], "x")]))
    d = "🧠 500-Knowledge/Araştırmalar"
    write(vault_dir, f"{d}/README.md", "---\ntitle: Araştırmalar\n---\n\n# Araştırmalar\n\nYeni giriş.\n")
    write(vault_dir, f"{d}/2026-07-31 Moda.md",
          "---\ntitle: \"Moda 1951\"\ncreated: 2026-07-31\n---\n\n# Moda 1951\n\nUydu.\n\n![[ekler/k.png]]\n")
    write(vault_dir, f"{d}/2026-11-23 Töre.md",
          "---\ntitle: \"Töre: kavram\"\ncreated: 2026-11-23\n---\n\n# Töre: kavram\n\n## Özet\n\nTörü **yasa** demek.\n")
    write(vault_dir, f"{d}/gizli.md", "---\ntitle: Gizli\nsensitivity: sensitive\n---\n\nx\n")
    with TestClient(build_app(load_settings({"DEFTER_TOKEN": TOKEN, "DEFTER_DATA": str(tmp_path / "data"),
                                              "DEFTER_TRANSCRIBER": "fake", "DEFTER_ENGINE": "stub",
                                              "DEFTER_AUDIO_STORE": f"local:{tmp_path / 'drive'}",
                                              "DEFTER_VAULT": str(vault_dir)}))) as c:
        a = get(c, "/v1/collections/arastirmalar")
        assert a["intro"] == "Yeni giriş."
        assert [i["title"] for i in a["items"]] == ["Töre: kavram", "Moda 1951", "Taşınmamış"]
        assert a["items"][0]["subtitle"] == "23 Kas 2026 · Törü yasa demek."
        assert a["items"][1]["emoji"] == "🗺️"
        n = get(c, f"/v1/notes/{a['items'][1]['ref']}")
        assert "*(görsel: k.png)*" in n["body_md"] and not n["editable"]
