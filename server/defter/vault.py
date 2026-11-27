"""Vault'un salt-okunur kopyası: Notion aynası, günlükler ve ders notları (sözleşme v1.1).

Bu modül yalnız okur; hiçbir yola yazmaz. Okuduğu yollar sabittir (aşağıdaki
`MIRROR_DIR`, `JOURNAL_DIR` ve `DERS_DIR`); istemciden gelen hiçbir değer dosya yoluna
dönüşmez. `ref`'ler bu modülün kurduğu dizindeki kimliklerdir.

Ayrıştırma sonucu dosya başına (mtime_ns, boyut) anahtarıyla bellekte tutulur;
dosya değişince bir sonraki istekte yeniden ayrıştırılır.
"""
from __future__ import annotations

import hashlib
import html
import json
import os
import re
import threading
import unicodedata
from functools import lru_cache
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable

from . import koleksiyon as kol

MIRROR_DIR = "🧠 500-Knowledge/Notion-Aynası"
JOURNAL_DIR = "📓 700-Gunluk"
DERS_DIR = "🏰 300-Projects/Okul-EEM"   # ders notları: hub + `ders:` frontmatter'lı notlar
DERS_HUB = f"{DERS_DIR}/Ders-Notlari.md"
DERS_OLD = "Eski notlar (Notion)"
# Araştırmalar 23 Kas 2026'dan beri vault'ta: Hermes → research-pass bir dosya yazar,
# eski Notion sayfaları da buraya taşındı. `README.md` sayfanın girişidir, not değildir.
RESEARCH_DIR = "🧠 500-Knowledge/Araştırmalar"
RESEARCH_HUB = "README.md"
_EMBED = re.compile(r"!\[\[([^\]|]+)(?:\|[^\]]*)?\]\]")
_TR_MONTHS = ("Oca", "Şub", "Mar", "Nis", "May", "Haz", "Tem", "Ağu", "Eyl", "Eki", "Kas", "Ara")
FORBIDDEN_PART = "400-Vault"          # `🔐 400-Vault`: hiçbir koşulda okunmaz

# (anahtar, etiket, SF Symbol, dosya, tür) — sözleşmedeki tablo.
COLLECTIONS: list[tuple[str, str, str, str, str]] = [
    ("kisisel", "Kişisel", "person.text.rectangle", "Kisisel.md", "pages"),
    ("kitaplar", "Kitaplar", "books.vertical", "Kitaplar.md", "table"),
    ("filmler", "Filmler", "film", "Filmler.md", "table"),
    ("siirler", "Şiir Defteri", "text.quote", "Siirler.md", "table"),
    ("ders", "Ders Notları", "graduationcap", "Ders-Notlari.md", "pages"),
    ("arastirmalar", "Araştırmalar", "magnifyingglass", "Arastirmalar.md", "pages"),
    ("yer-imleri", "Yer imleri", "bookmark", "Yer-Imleri.md", "pages"),
    ("arsiv", "Arşiv", "archivebox", "Arsiv.md", "pages"),
]
COLLECTION_BY_KEY = {c[0]: c for c in COLLECTIONS}
# v1.6 — Notion'daki görünüm: sayfa simgesi (emoji) ve Ana Sayfa'daki kutucuğun renk adı
# (Notion callout `<renk>_bg`). Aynanın başlığında emoji varsa o kazanır.
COLLECTION_STYLE: dict[str, tuple[str, str]] = {
    "kisisel": ("📓", "gray"),
    "kitaplar": ("📚", "blue"),
    "filmler": ("🎬", "orange"),
    "siirler": ("📒", "pink"),
    "ders": ("🎓", "purple"),
    "arastirmalar": ("🔬", "green"),
    "yer-imleri": ("🌐", "blue"),
    "arsiv": ("🗄️", "gray"),
    "gunluk": ("📅", "yellow"),
}
NOTION_COLORS = ("gray", "brown", "orange", "yellow", "green", "blue", "purple", "pink", "red")
HOME_COLLECTIONS = ["kisisel", "kitaplar", "filmler", "siirler", "ders", "arastirmalar"]
RECORD_MARKER = "<!-- notion-record -->"
# Yer imleri: Osman'ın "sonra bakalım" diye İkarus'a bıraktıkları (Obsidian gelen kutusu).
INBOX_DIRS = ("📥 000-Inbox/Dump", "📥 000-Inbox/Yakala")
INBOX_GROUP = "İkarus'a bıraktıkların"
_LINK_TAG = re.compile(r"<(?:bookmark|embed)\b[^>]*\bsource=\"([^\"]+)\"")
_LINK_TAG_FULL = re.compile(r"<(bookmark|embed)\b[^>]*>(?:\s*</\1>)?")
_MD_URL = re.compile(r"\[[^\]]*\]\((https?://[^)\s]+)\)")
_BARE_URL = re.compile(r"(?<![(\"=])\bhttps?://[^\s<>()\"\]]+")
DAY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
REF_RE = re.compile(r"^[a-z-]+:[0-9a-f]{12}$")


# ---------------------------------------------------------------- Türkçe katlama

def _fold_char(c: str, loose: bool) -> str:
    if c == "İ":
        return "i"
    if c == "I":
        return "i" if loose else "ı"
    if loose and c == "ı":
        return "i"
    low = c.lower()
    return low if len(low) == 1 else c


_STRICT = str.maketrans({"İ": "i", "I": "ı"})
_LOOSE = str.maketrans({"İ": "i", "I": "i", "ı": "i"})


@lru_cache(maxsize=32768)
def tr_fold(s: str, loose: bool = False) -> str:
    """Türkçe harf duyarsız biçim: İ→i, I→ı, sonra küçük harf.

    Uzunluk korunur (karakter başına), böylece katlanmış metindeki konum
    özgün (NFC) metinde de geçerlidir. `loose=True` i/ı/İ/I ayrımını da siler.
    """
    s = unicodedata.normalize("NFC", s)
    out = s.translate(_LOOSE if loose else _STRICT).lower()
    if loose:
        out = out.translate(_LOOSE)
    if len(out) != len(s):  # nadir: küçük harfi çok karakterli bir harf
        out = "".join(_fold_char(c, loose) for c in s)
    return out


def find_match(query: str, text: str) -> int:
    """Eşleşmenin `text` (NFC) içindeki konumu, yoksa -1.

    Önce Türkçe kural (İ/i, I/ı). Sorgu yalnız ASCII ise ikinci geçiş i/ı
    ayrımını gözetmez: "inception" İngilizce "Inception"ı bulur (Türkçe kuralda
    I→ı olduğu için bulamazdı). Türkçe harfli sorgu ("ılık") yalnız kesin kuralla
    eşleşir, "ilik"i bulmaz.
    """
    q = query.strip()
    if not q:
        return -1
    i = tr_fold(text).find(tr_fold(q))
    if i < 0 and q.isascii():
        i = tr_fold(text, loose=True).find(tr_fold(q, loose=True))
    return i


def nfc(s: str) -> str:
    return unicodedata.normalize("NFC", s)


@lru_cache(maxsize=32768)
def flat(s: str) -> str:
    """NFC + tek satır (boşluklar tek boşluğa)."""
    return " ".join(nfc(s or "").split())


# ---------------------------------------------------------------- Notion temizliği

_NOISE = [
    re.compile(r"<iconMetadata>.*?</iconMetadata>", re.S),
    re.compile(r"<blank-page>.*?</blank-page>", re.S),
    re.compile(r"<parent-data-source-schema\b[^>]*>.*?</parent-data-source-schema>", re.S),
    # Şema dökümü sarmalayıcısız da gelebilir (günlükler): açıklama + tablo.
    re.compile(r"The SQLite table definition for this page's parent data source.*?</sqlite-table>", re.S),
    re.compile(r"<sqlite-table>.*?</sqlite-table>", re.S),
    re.compile(r"^\s*</?(?:parent-(?:data-source|page|database)|ancestor-\d+-\w+)\b[^>]*>\s*$", re.M),
    re.compile(r"<!--.*?-->", re.S),
]
_ONLY_RULES = re.compile(r"^(?:\s*(?:---+|\*\*\*+|\*\(boş\)\*)\s*)*$")


def strip_notion_noise(text: str) -> str:
    """Notion boş sayfası (`<blank-page>`), şema dökümü (`<sqlite-table>`),
    soy satırları ve HTML yorumları atılır. Geriye yalnız ayırıcı kalırsa boştur."""
    for rx in _NOISE:
        text = rx.sub("", text)
    if _ONLY_RULES.match(text):
        return ""
    return text


_FENCE = re.compile(r"^(```|~~~).*?^\1[^\n]*$", re.S | re.M)
_CODE = re.compile(r"<code>(.*?)</code>", re.S)
_H = re.compile(r"<h([1-6])\b[^>]*>\s*(.*?)\s*</h\1>", re.S)
_LI = re.compile(r"<li\b[^>]*>\s*(.*?)\s*</li>", re.S)
_B = re.compile(r"<(b|strong)>(.*?)</\1>", re.S)
_I = re.compile(r"<(i|em)>(.*?)</\1>", re.S)
_NAMED = re.compile(r"<(mention|page|mention-page|mention-user|mention-date)\b[^>]*>(.*?)</\1>", re.S)
_IMG = re.compile(r"<image\b([^>]*)/?>(?:\s*</image>)?", re.S)
_ANY_TAG = re.compile(r"</?[a-zA-Z][\w-]*(?:\s[^<>]*)?/?>")


def _wrap(mark: str, inner: str) -> str:
    stripped = inner.strip()
    if not stripped:
        return inner
    lead = inner[: len(inner) - len(inner.lstrip())]
    trail = inner[len(inner.rstrip()):]
    return f"{lead}{mark}{stripped}{mark}{trail}"


def _img(m: re.Match) -> str:
    name = re.search(r"name=([^\"&\s]+)", m.group(1))
    return f"*(görsel: {name.group(1)})*" if name else "*(görsel)*"


def _convert_inline(text: str) -> str:
    stash: list[str] = []

    def keep(s: str) -> str:
        stash.append(s)
        return f"\x00{len(stash) - 1}\x00"

    text = _CODE.sub(lambda m: keep("`" + html.unescape(m.group(1)) + "`"), text)
    text = re.sub(r"<br\s*/?>", "\n", text)
    text = re.sub(r"<p\s*/>", "\n", text)
    text = re.sub(r"</?p\b[^>]*>", "\n", text)
    text = _H.sub(lambda m: "\n" + "#" * int(m.group(1)) + " " + " ".join(m.group(2).split()) + "\n", text)
    text = _LI.sub(lambda m: "- " + " ".join(x.strip() for x in m.group(1).splitlines() if x.strip()), text)
    text = re.sub(r"</?(?:ul|ol)\b[^>]*>", "", text)
    text = _NAMED.sub(lambda m: m.group(2), text)
    text = _IMG.sub(_img, text)
    for _ in range(2):  # iç içe <b><i>…</i></b>
        text = _B.sub(lambda m: _wrap("**", m.group(2)), text)
        text = _I.sub(lambda m: _wrap("*", m.group(2)), text)
    text = _ANY_TAG.sub("", text)        # bilinmeyen etiket atılır, metni kalır
    text = html.unescape(text)
    return re.sub(r"\x00(\d+)\x00", lambda m: stash[int(m.group(1))], text)


def notion_to_md(text: str) -> str:
    """Notion gövdesi → Markdown. Çitli kod blokları olduğu gibi kalır."""
    text = strip_notion_noise(nfc(text or ""))
    if not text:
        return ""
    out, pos = [], 0
    for m in _FENCE.finditer(text):
        out.append(_convert_inline(text[pos:m.start()]))
        out.append(m.group(0))
        pos = m.end()
    out.append(_convert_inline(text[pos:]))
    md = "".join(out)
    md = "\n".join(line.rstrip() for line in md.splitlines())
    md = re.sub(r"\n{3,}", "\n\n", md).strip()
    return "" if _ONLY_RULES.match(md) else md


_MD_ESC = re.compile(r"\\([\\`*_{}\[\]()#+\-.!|>~])")


def plain(text: str) -> str:
    """Başlık ve hücreler için düz metin: etiketler ve Markdown kaçışları atılır."""
    return " ".join(_MD_ESC.sub(r"\1", html.unescape(_ANY_TAG.sub("", nfc(text or "")))).split())


@lru_cache(maxsize=8192)
def md_plain(md: str) -> str:
    """Özet/snippet için Markdown işaretlerinden arındırılmış tek satır."""
    s = re.sub(r"^\s*(```|~~~).*$", "", md or "", flags=re.M)
    s = re.sub(r"^\s{0,3}(#{1,6}|>|[-*+]|\d+\.)\s+", "", s, flags=re.M)
    s = re.sub(r"(?<!\\)[*_`]+", "", s)
    s = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", s)
    s = _WIKI.sub(lambda m: (m.group(2) or m.group(1).rsplit("/", 1)[-1]).strip(), s)
    return " ".join(_MD_ESC.sub(r"\1", s).split())


# ---------------------------------------------------------------- frontmatter

def _scalar(v: str):
    v = v.strip()
    if v.startswith('"') and v.endswith('"') and len(v) >= 2:
        try:
            return json.loads(v)
        except ValueError:
            return v[1:-1].replace('\\"', '"').replace("\\\\", "\\")
    if v.startswith("[") and v.endswith("]"):
        inner = v[1:-1].strip()
        return [_scalar(p) for p in inner.split(",") if p.strip()] if inner else []
    return v


def parse_frontmatter(text: str) -> tuple[dict, str]:
    """Düz `anahtar: değer` + `[a, b]` listeler + bir düzey `- k: v` blok listesi
    (Ana-Sayfa `devam_et`). Tam YAML değil; aynanın yazdığı biçim kadar."""
    if not text.startswith("---\n"):
        return {}, text
    end = text.find("\n---", 3)
    if end < 0:
        return {}, text
    head, rest = text[4:end], text[end + 4:]
    rest = rest[1:] if rest.startswith("\n") else rest
    meta: dict = {}
    cur_key = None
    for line in head.splitlines():
        if not line.strip():
            continue
        if line.startswith((" ", "\t")) and cur_key is not None:
            s = line.strip()
            lst = meta.setdefault(cur_key, [])
            if not isinstance(lst, list):
                continue
            if s.startswith("- "):
                s = s[2:]
                k, sep, v = s.partition(":")
                lst.append({k.strip(): _scalar(v)} if sep and not s.startswith('"') else _scalar(s))
            elif lst and isinstance(lst[-1], dict):
                k, sep, v = s.partition(":")
                if sep:
                    lst[-1][k.strip()] = _scalar(v)
            continue
        k, sep, v = line.partition(":")
        if not sep:
            continue
        cur_key = k.strip()
        meta[cur_key] = _scalar(v) if v.strip() else []
    return meta, rest


# ---------------------------------------------------------------- emoji simgesi

def _pictographic(cp: int) -> bool:
    return (0x1F000 <= cp <= 0x1FAFF or 0x2600 <= cp <= 0x27BF or 0x2B00 <= cp <= 0x2BFF
            or 0x2300 <= cp <= 0x23FF or 0x2190 <= cp <= 0x21FF or 0x25A0 <= cp <= 0x25FF
            or 0x2900 <= cp <= 0x297F or cp in (0x203C, 0x2049, 0x2122, 0x2139, 0x24C2,
                                                  0x3030, 0x303D, 0x3297, 0x3299))


def split_emoji(title: str) -> tuple[str | None, str]:
    """`"🗺️ Moda 1951"` → `("🗺️", "Moda 1951")`. Notion sayfa simgesini aynada başlığın
    önüne yazar; simge, ardından boşluk ve boş olmayan bir ad gelirse ayrılır."""
    s = title or ""
    if not s or not _pictographic(ord(s[0])):
        return None, s
    i, n = 1, len(s)
    if 0x1F1E6 <= ord(s[0]) <= 0x1F1FF:               # bayrak: iki bölge harfi
        if i < n and 0x1F1E6 <= ord(s[i]) <= 0x1F1FF:
            i += 1
    while i < n:
        cp = ord(s[i])
        if cp in (0xFE0F, 0xFE0E, 0x20E3) or 0x1F3FB <= cp <= 0x1F3FF or 0xE0020 <= cp <= 0xE007F:
            i += 1
        elif cp == 0x200D and i + 1 < n and _pictographic(ord(s[i + 1])):
            i += 2
        else:
            break
    rest = s[i:]
    if not rest[:1].isspace() or not rest.strip():
        return None, s
    return s[:i], rest.strip()


def _as_list(v) -> list[str]:
    if isinstance(v, list):
        return [str(x).strip() for x in v if str(x).strip()]
    if isinstance(v, str) and v.strip():
        return [v.strip()]
    return []


# ---------------------------------------------------------------- modeller

@dataclass
class Note:
    ref: str
    collection: str
    title: str
    parent_path: list[str]
    fields: dict[str, str]
    body_md: str
    _fold: str | None = field(default=None, repr=False)
    data: dict | None = None          # Koleksiyonlar/ kaydı: şema anahtarıyla ham değerler
    rid: str | None = None            # Koleksiyonlar/ kaydı: sabit kimlik
    notion: str | None = None         # göçten gelen kayıtta eski Notion sayfası (gözlemci kimliği)
    course: str | None = None         # Ders Notları hub'ının ders sayfası: dersin adı (PDF eşlemesi)
    icon: str | None = None           # v1.6: başlıkta olmayan simge (ders sayfası, hub `ikonlar`)
    origin: str | None = None         # "sayfa" (Defter sayfası) | "vault" (yazar notu) | None (ayna/kayıt)
    # Düzenlenebilir ders notu (vault): dosya yolu (vault köküne göre), hub bölümünün başlığı,
    # düzenleyiciye giden ham gövde ve gösterimde gövdeye eklenen üretilmiş kısım.
    vpath: str | None = None
    vsection: str | None = None
    edit_body: str | None = None
    suffix: str = ""
    url: str | None = None            # Yer imleri: bağlantının kendisi (bağlantı kartı / kaynak)
    subtitle: str | None = None       # türetilmiş alt satır yerine (Yer imleri: tür · tarih)

    @property
    def emoji(self) -> str | None:
        return self.icon or split_emoji(self.title)[0]

    @property
    def body_plain(self) -> str:
        return md_plain(self.body_md)


@dataclass
class Collection:
    key: str
    label: str
    icon: str
    kind: str
    exists: bool
    columns: list[str] = field(default_factory=list)
    intro: str | None = None
    exported: str | None = None
    items: list[Note] = field(default_factory=list)
    devam_et: list[dict] = field(default_factory=list)
    source: str = "notion-aynasi"     # "koleksiyon": vault'taki kayıt dosyaları (düzenlenebilir)
    title: str | None = None          # aynanın frontmatter başlığı (Notion simgesiyle: "📓 Kişisel")

    @property
    def emoji(self) -> str | None:
        return split_emoji(self.title or "")[0] or COLLECTION_STYLE.get(self.key, (None, None))[0]

    @property
    def color(self) -> str | None:
        return COLLECTION_STYLE.get(self.key, (None, None))[1]


@dataclass
class JournalDoc:
    day: str
    source: str               # "notion" | "mesajlar"
    body_md: str
    ozet: str
    kisiler: list[str]
    yerler: list[str]
    etiketler: list[str]

    @property
    def empty(self) -> bool:
        return not (self.body_md or self.ozet or self.kisiler or self.yerler or self.etiketler)


def make_ref(collection: str, title: str, parent_path: list[str], seen: set[str]) -> str:
    base = title + "\n" + " › ".join(parent_path)
    n, ref = 1, ""
    while True:
        key = base if n == 1 else f"{base}\n#{n}"
        ref = f"{collection}:{hashlib.sha1(key.encode('utf-8')).hexdigest()[:12]}"
        if ref not in seen:
            seen.add(ref)
            return ref
        n += 1


# ---------------------------------------------------------------- ayrıştırıcılar

def _split_row(line: str) -> list[str]:
    s = line.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|") and not s.endswith("\\|"):
        s = s[:-1]
    cells = re.split(r"(?<!\\)\|", s)
    return [c.strip().replace("\\|", "|") for c in cells]


_META_LINE = re.compile(r"^\*[^*].*\*$")


def parse_table_file(key: str, text: str) -> tuple[dict, list[str], list[Note]]:
    meta, rest = parse_frontmatter(nfc(text))
    if str(meta.get("source") or "").startswith("Defter"):
        # Defter'in kendi yayını: kaynak Defter'in deposu, geri okunmaz (journal.sync_from_vault atlar).
        source = "defter-yayin"
    lines = rest.splitlines()
    i = 0
    while i < len(lines) and not lines[i].lstrip().startswith("|"):
        i += 1
    if i + 1 >= len(lines):
        return meta, [], []
    columns = [plain(c) for c in _split_row(lines[i])]
    i += 2  # başlık + ayırıcı
    rows: list[tuple[str, dict[str, str]]] = []      # (ham başlık, alanlar)
    while i < len(lines) and lines[i].lstrip().startswith("|"):
        cells = _split_row(lines[i])
        cells += [""] * (len(columns) - len(cells))
        rows.append((cells[0], {columns[j]: cells[j] for j in range(1, len(columns))}))
        i += 1

    # Kayıt gövdeleri: "### <ham başlık>" + isteğe bağlı "*k: v · …*". Gövdenin
    # kendi ### başlıkları olabilir; başlık ancak tablodaki sıradaki bir satırla
    # eşleşirse kayıt sınırıdır.
    bodies: dict[int, list[str]] = {}
    while i < len(lines) and not lines[i].startswith("## Kayıt gövdeleri"):
        i += 1
    ptr, cur = 0, None
    for j in range(i + 1, len(lines)):
        line = lines[j]
        if line.startswith("### "):
            t = line[4:].strip()
            nxt = lines[j + 1] if j + 1 < len(lines) else ""
            hit = next((k for k in range(ptr, len(rows)) if rows[k][0].strip() == t), None)
            if hit is not None:
                has_fields = any(v.strip() for v in rows[hit][1].values())
                if _META_LINE.match(nxt.strip()) or not has_fields:
                    cur, ptr = hit, hit + 1
                    bodies[cur] = []
                    continue
        if cur is not None:
            if not bodies[cur] and _META_LINE.match(line.strip()):
                continue
            bodies[cur].append(line)

    seen: set[str] = set()
    notes = []
    for idx, (raw_title, fields) in enumerate(rows):
        title = plain(raw_title) or "(başlıksız)"
        clean = {k: plain(v) for k, v in fields.items()}
        notes.append(Note(ref=make_ref(key, title, [], seen), collection=key, title=title,
                          parent_path=[], fields={k: v for k, v in clean.items() if v},
                          body_md=notion_to_md("\n".join(bodies.get(idx, [])))))
    return meta, columns, notes


def extract_links(text: str) -> list[str]:
    """Notion yer imi/gömme etiketleri, Markdown bağlantıları ve çıplak adresler; sırası
    korunur, aynısı bir kez (Notion'da aynı bağlantı hem yer imi hem gömme olabiliyor)."""
    found: list[tuple[int, str]] = []
    for rx in (_LINK_TAG, _MD_URL):
        found += [(m.start(), m.group(1)) for m in rx.finditer(text)]
    masked = _MD_URL.sub("", _LINK_TAG_FULL.sub("", text))
    found += [(10**9 + m.start(), m.group(0)) for m in _BARE_URL.finditer(masked)]
    out: list[str] = []
    seen: set[str] = set()
    for _, url in sorted(found):
        url = html.unescape(url).strip()
        k = url.rstrip("/")
        if k not in seen:
            seen.add(k)
            out.append(url)
    return out


def link_note(key: str, url: str) -> Note:
    ref = f"{key}:{hashlib.sha1(url.encode('utf-8')).hexdigest()[:12]}"
    return Note(ref=ref, collection=key, title=url, parent_path=[], fields={}, body_md="", url=url)


def parse_pages_file(key: str, text: str) -> tuple[dict, str | None, list[Note]]:
    meta, rest = parse_frontmatter(nfc(text))
    parts = rest.split(RECORD_MARKER)
    head = parts[0].splitlines()
    h1 = next((k for k, ln in enumerate(head) if ln.startswith("# ")), None)
    intro = notion_to_md("\n".join(head[h1 + 1:])) if h1 is not None else ""
    seen: set[str] = set()
    notes = []
    if key == "yer-imleri" and h1 is not None:
        # Bağlantılar giriş metninde değil, her biri bir kayıt (Mac'te bağlantı kartı).
        raw = "\n".join(head[h1 + 1:])
        notes = [link_note(key, u) for u in extract_links(raw)]
        seen = {n.ref for n in notes}
        intro = notion_to_md(_BARE_URL.sub("", _MD_URL.sub("", _LINK_TAG_FULL.sub("", raw))))
    for chunk in parts[1:]:
        lines = chunk.strip("\n").splitlines()
        k = 0
        while k < len(lines) and not lines[k].strip():
            k += 1
        if k >= len(lines):
            continue
        title_line = lines[k]
        title = plain(title_line[3:] if title_line.startswith("## ") else title_line) or "(başlıksız)"
        k += 1
        while k < len(lines) and not lines[k].strip():
            k += 1
        path: list[str] = []
        if k < len(lines):
            m = re.match(r"^\*Konum: (.*)\*$", lines[k].strip())
            if m:
                path = [plain(p) for p in m.group(1).split("›") if plain(p)]
                k += 1
        body = "\n".join(lines[k:]).strip()
        if body == "*(boş)*":
            body = ""
        notes.append(Note(ref=make_ref(key, title, path, seen), collection=key, title=title,
                          parent_path=path, fields={}, body_md=notion_to_md(body)))
    return meta, (intro or None), notes


# ---------------------------------------------------------------- ders notları (vault)
#
# "Ders Notları" koleksiyonu, `DERS_HUB` varsa vault'taki gerçek ders notlarından
# kurulur (yoksa yalnız Notion aynası, eski davranış):
#   - Hub dosyasının her `## Ders` bölümü bir ders sayfasıdır.
#   - `DERS_DIR` altında frontmatter'ında `ders: <Ders>` olan her .md o dersin notudur.
#     `sensitivity: sensitive` notlar atlanır.
#   - Notion aynasındaki eski notlar sona, `Eski notlar (Notion)` konumuyla eklenir;
#     ref'leri değişmez.

_WIKI = re.compile(r"\[\[([^\]|#]+)(?:#[^\]|]*)?(?:\|([^\]]+))?\]\]")
_LOCAL_LINK = re.compile(r"\[([^\]]+)\]\(<?(?:/|~|file:)[^)]*>?\)")
_DERS_RX = re.compile(r"^## (.+)$", re.M)


def vault_md(text: str) -> str:
    """Obsidian gövdesi → uygulamanın Markdown'ı: Mac'e özgü yerel bağlantılar düz metne
    iner. [[wikilink]] korunur; not çıktısında çözülüp tıklanabilir olur (`sayfalar.link_md`)."""
    text = _LOCAL_LINK.sub(lambda m: m.group(1), text)
    text = re.sub(r"<!--.*?-->", "", text, flags=re.S)
    text = "\n".join(line.rstrip() for line in text.splitlines())
    return re.sub(r"\n{3,}", "\n\n", text).strip()


def _drop_h1(body: str) -> str:
    lines = body.splitlines()
    k = next((i for i, ln in enumerate(lines) if ln.strip()), None)
    if k is not None and lines[k].startswith("# "):
        del lines[k]
    return "\n".join(lines)


def parse_course_hub(text: str) -> tuple[dict, str | None, list[tuple[str, str, str, str]]]:
    """Döner: (meta, giriş, [(ders, gövde, ham başlık, ham gövde)]). Çitli kod içindeki `##` sayılmaz."""
    meta, rest = parse_frontmatter(nfc(text))
    fences = [(m.start(), m.end()) for m in _FENCE.finditer(rest)]
    heads = [m for m in _DERS_RX.finditer(rest) if not any(a <= m.start() < b for a, b in fences)]
    head = rest[: heads[0].start()] if heads else rest
    intro = vault_md(_drop_h1(head)) or None
    sections = []
    for i, m in enumerate(heads):
        end = heads[i + 1].start() if i + 1 < len(heads) else len(rest)
        raw = rest[m.end():end]
        sections.append((plain(m.group(1)), vault_md(raw), m.group(1).strip(), raw.strip("\n")))
    return meta, intro, sections


def parse_research_note(text: str) -> tuple[str, str, str, bool, str] | None:
    """Döner: (başlık, gövde, alt satır, hassas, created). Alt satır: tarih · Özet'in başı."""
    meta, rest = parse_frontmatter(nfc(text))
    title = meta.get("title") if isinstance(meta.get("title"), str) else ""
    if not title:
        title = next((ln[2:] for ln in rest.splitlines() if ln.startswith("# ")), "")
    if not title.strip():
        return None
    body = _EMBED.sub(lambda m: f"*(görsel: {m.group(1).rsplit('/', 1)[-1]})*", _drop_h1(rest))
    body = vault_md(body)
    created = str(meta.get("created") or "")[:10]
    when = ""
    if DAY_RE.match(created):
        y, mo, d = created.split("-")
        when = f"{int(d)} {_TR_MONTHS[int(mo) - 1]} {y}"
    m = re.search(r"^## Özet\s*$(.*?)(?=^## |\Z)", body, re.S | re.M)
    lead = md_plain(m.group(1) if m else re.sub(r"^>.*$", "", body, flags=re.M)).strip()
    lead = " ".join(lead.split())[:90]
    sensitive = str(meta.get("sensitivity") or "").strip().lower() == "sensitive"
    return plain(title), body, " · ".join(x for x in (when, lead) if x), sensitive, created


def parse_course_note(text: str) -> tuple[str, str, str, bool, str] | None:
    """Döner: (ders, başlık, gövde, hassas, ham gövde) ya da `ders:` yoksa None."""
    meta, rest = parse_frontmatter(nfc(text))
    ders = meta.get("ders")
    if not isinstance(ders, str) or not ders.strip():
        return None
    title = meta.get("title") if isinstance(meta.get("title"), str) else ""
    if not title:
        title = next((ln[2:] for ln in rest.splitlines() if ln.startswith("# ")), "")
    sensitive = str(meta.get("sensitivity") or "").strip().lower() == "sensitive"
    from .ders_edit import note_body
    return plain(ders), plain(title) or "(başlıksız)", vault_md(_drop_h1(rest)), sensitive, note_body(nfc(text))


def parse_journal_file(day: str, source: str, text: str) -> JournalDoc:
    meta, rest = parse_frontmatter(nfc(text))
    if str(meta.get("source") or "").startswith("Defter"):
        # Defter'in kendi yayını: kaynak Defter'in deposu, geri okunmaz (journal.sync_from_vault atlar).
        source = "defter-yayin"
    lines = rest.splitlines()
    h1 = next((k for k, ln in enumerate(lines) if ln.startswith("# ")), None)
    body_lines = lines[h1 + 1:] if h1 is not None else lines
    ozet = meta.get("ozet")
    ozet = ozet.strip() if isinstance(ozet, str) else ""
    # Notion günlüğünün başındaki "> özet" satırı türetilmiş alanın tekrarıdır.
    nonblank = [k for k, ln in enumerate(body_lines) if ln.strip()]
    if ozet and nonblank and body_lines[nonblank[0]].strip() == f"> {ozet}":
        del body_lines[nonblank[0]]
    return JournalDoc(day=day, source=source, body_md=notion_to_md("\n".join(body_lines)),
                      ozet=ozet, kisiler=_as_list(meta.get("kisiler")),
                      yerler=_as_list(meta.get("yerler")),
                      etiketler=_as_list(meta.get("etiketler")))


# ---------------------------------------------------------------- dizin

class Vault:
    """Salt-okunur vault okuyucu. `root=None` ya da olmayan dizin → her şey boş."""

    def __init__(self, root: Path | str | None):
        self.root: Path | None = None
        if root:
            p = Path(root).expanduser()
            if p.is_dir() and FORBIDDEN_PART not in str(p.resolve()):
                self.root = p.resolve()
        self._lock = threading.Lock()
        self._files: dict[Path, tuple[tuple, object]] = {}
        self._refs: tuple[tuple, dict[str, Note]] | None = None
        self._journal: tuple[tuple, dict[str, list[JournalDoc]]] | None = None
        # Defter'in bekleyen koleksiyon düzenlemeleri (yayımlanana dek okumaya bindirilir).
        self.overlay: Callable[[str, list], list] | None = None
        # Yayımlanmamış ders notu düzenlemeleri (rid → ham gövde); CollectionStore bağlar.
        self.ders_overlay: Callable[[], dict[str, str]] | None = None

    # -------------------------------------------------- yol güvenliği

    def _safe(self, rel: str | Path) -> Path | None:
        if self.root is None:
            return None
        p = (self.root / rel).resolve()
        try:
            parts = p.relative_to(self.root).parts
        except ValueError:
            return None                       # kök dışı (sembolik bağ, ..)
        if any(FORBIDDEN_PART in part for part in parts):
            return None
        return p

    def _cached(self, path: Path | None, parse: Callable[[str], object]):
        """Döner: (anahtar, değer) ya da dosya yoksa (None, None)."""
        if path is None:
            return None, None
        try:
            st = path.stat()
        except OSError:
            return None, None
        if not os.path.isfile(path):
            return None, None
        key = (st.st_mtime_ns, st.st_size)
        with self._lock:
            hit = self._files.get(path)
        if hit and hit[0] == key:
            return key, hit[1]
        value = parse(path.read_text(encoding="utf-8", errors="replace"))
        with self._lock:
            self._files[path] = (key, value)
        return key, value

    # -------------------------------------------------- koleksiyonlar

    def records_dir(self, key: str) -> Path | None:
        """`Koleksiyonlar/<klasör>` varsa ve içinde kayıt varsa yolu; yoksa None."""
        sch = kol.SCHEMAS.get(key)
        if sch is None:
            return None
        d = self._safe(f"{kol.ROOT}/{sch.folder}")
        if d is None or not d.is_dir():
            return None
        return d

    def collection_sema(self, key: str) -> dict:
        """`Koleksiyonlar/<klasör>/_sema.json`: seçenek renkleri + adlı görünümler (yoksa boş)."""
        from . import koleksiyon_sema as ks
        sch = kol.SCHEMAS.get(key)
        d = self.records_dir(key)
        if sch is None or d is None:
            return {"options": {}, "views": []}
        _, val = self._cached(d / ks.FILE, lambda t: ks.parse(sch, t))
        return val or {"options": {}, "views": []}

    def _record_files(self, d: Path) -> list[tuple[str, Path, tuple]]:
        out = []
        for e in os.scandir(d):
            if not e.name.endswith(".md") or e.name.startswith(".") or not e.is_file(follow_symlinks=False):
                continue
            st = e.stat(follow_symlinks=False)
            out.append((e.name, Path(e.path), (st.st_mtime_ns, st.st_size)))
        out.sort()
        return out

    def records(self, key: str) -> list[kol.Record] | None:
        """Koleksiyonlar/ kayıtları (başlığa göre sıralı), klasör yoksa None."""
        d = self.records_dir(key)
        if d is None:
            return None
        sch = kol.SCHEMAS[key]
        files = self._record_files(d)
        if not files:
            return None
        recs = []
        for name, path, _ in files:
            stem = name[:-3]
            _, rec = self._cached(path, lambda t, s=stem, n=name: kol.record_from_file(
                sch, t, s, f"{sch.folder}/{n}"))
            if rec is not None:
                recs.append(rec)
        recs.sort(key=lambda r: tr_fold(r.title, loose=True))
        return recs

    def _records_collection(self, key: str, recs: list) -> tuple[tuple, Collection]:
        k, label, icon, fname, kind = COLLECTION_BY_KEY[key]
        sch = kol.SCHEMAS[key]
        sig = ("kol", len(recs), hashlib.sha1("\n".join(
            f"{r.id}\x00{r.title}\x00{json.dumps(r.data, ensure_ascii=False, sort_keys=True)}\x00{len(r.body)}"
            for r in recs).encode()).hexdigest())
        items = [Note(ref=r.ref, collection=k, title=r.title, parent_path=[], fields=r.fields(sch),
                      body_md=r.body, data=dict(r.data), rid=r.id,
                      notion=(r.meta or {}).get("notion")) for r in recs]
        return sig, Collection(key=k, label=label, icon=icon, kind="table", exists=True,
                               columns=sch.columns, items=items, source="koleksiyon")

    def _mirror_collection(self, key: str) -> tuple[tuple | None, Collection]:
        k, label, icon, fname, kind = COLLECTION_BY_KEY[key]
        recs = self.records(key) if key in kol.SCHEMAS else None
        if recs is not None:
            if self.overlay is not None:
                recs = self.overlay(key, recs)
            return self._records_collection(key, recs)
        path = self._safe(f"{MIRROR_DIR}/{fname}")
        parser = (lambda t: parse_table_file(k, t)) if kind == "table" else (lambda t: parse_pages_file(k, t))
        fkey, parsed = self._cached(path, parser)
        if parsed is None:
            return None, Collection(key=k, label=label, icon=icon, kind=kind, exists=False)
        if kind == "table":
            meta, columns, items = parsed
            intro = None
        else:
            meta, intro, items = parsed
            columns = []
        exported = meta.get("exported") if isinstance(meta.get("exported"), str) else None
        mtitle = meta.get("title") if isinstance(meta.get("title"), str) else None
        return fkey, Collection(key=k, label=label, icon=icon, kind=kind, exists=True,
                                columns=columns, intro=intro, exported=exported, items=items,
                                title=mtitle)

    # -------------------------------------------------- Yer imleri: gelen kutusu

    def _inbox_files(self) -> list[tuple[Path, tuple]]:
        out = []
        for rel in INBOX_DIRS:
            d = self._safe(rel)
            if d is None or not d.is_dir():
                continue
            for f in sorted(d.rglob("*.md")):
                if any(part.startswith(".") for part in f.relative_to(d).parts) or f.is_symlink():
                    continue
                st = f.stat()
                out.append((f, (str(f), st.st_mtime_ns, st.st_size)))
        return out

    @staticmethod
    def _inbox_note(path: Path, text: str) -> Note | None:
        meta, body = parse_frontmatter(nfc(text))
        if str(meta.get("sensitivity", "")).lower() == "sensitive":
            return None
        body = vault_md(_drop_h1(body))
        if not body and not meta:
            return None
        title = str(meta.get("title") or path.stem).strip()
        url = next((str(meta[k]).strip() for k in ("url", "source", "kaynak") if meta.get(k)), None)
        if not url:
            links = extract_links(body)
            url = links[0] if links else None
        yakala = meta.get("type") == "yakala"
        if yakala:
            kind = {"x": "X gönderisi", "youtube": "Video", "dosya": "Dosya", "metin": "Metin"}.get(
                str(meta.get("kaynak_turu") or ""), "Sayfa")
        elif "Transkript" in path.name or (url or "").startswith("https://www.youtube.com"):
            kind = "Video dökümü"
        else:
            kind = "Not"
        created = str(meta.get("created") or "")[:10]
        state = " · işlendi" if meta.get("durum") == "islendi" else ""
        n = Note(ref="", collection="yer-imleri", title=title, parent_path=[INBOX_GROUP], fields={},
                 body_md=body, origin="inbox", url=url,
                 subtitle=" · ".join(x for x in (kind, created) if x) + state)
        n.data = {"created": created}
        return n

    def _with_inbox(self, fkey: tuple | None, col: Collection) -> tuple[tuple | None, Collection]:
        files = self._inbox_files()
        if not files:
            return fkey, col
        notes = []
        for f, _ in files:
            _, n = self._cached(f, lambda t, f=f: self._inbox_note(f, t))
            if n is not None:
                notes.append(n)
        # En yeni bırakılan önce.
        notes.sort(key=lambda n: (n.data or {}).get("created", ""), reverse=True)
        seen = {n.ref for n in col.items}
        items = list(col.items)
        for n in notes:
            items.append(Note(ref=make_ref("yer-imleri", n.title, n.parent_path, seen), collection=n.collection,
                              title=n.title, parent_path=n.parent_path, fields={}, body_md=n.body_md,
                              origin="inbox", url=n.url, subtitle=n.subtitle))
        sig = (fkey, "inbox", tuple(k for _, k in files))
        return sig, Collection(key=col.key, label=col.label, icon=col.icon, kind=col.kind or "pages",
                               exists=True, columns=col.columns, intro=col.intro, exported=col.exported,
                               items=items, devam_et=col.devam_et, source=col.source, title=col.title)

    def _collection_with_key(self, key: str) -> tuple[tuple | None, Collection]:
        fkey, col = self._mirror_collection(key)
        if key == "yer-imleri":
            fkey, col = self._with_inbox(fkey, col)
        if key == "ders":
            fkey, col = self._ders_collection(fkey, col)
        if key == "arastirmalar":
            fkey, col = self._research_collection(fkey, col)
        if key in kol.PAGE_COLLECTIONS:
            fkey, col = self._with_pages(key, fkey, col)
        return fkey, col

    # -------------------------------------------------- Defter sayfaları

    def pages(self) -> list[kol.Record]:
        """`Koleksiyonlar/Sayfalar/` kayıtları + yayımlanmamış Defter düzenlemeleri."""
        recs = self.records("sayfalar") or []
        if self.overlay is not None:
            recs = self.overlay("sayfalar", recs)
        return recs

    def _with_pages(self, key: str, fkey: tuple | None, col: Collection) -> tuple[tuple | None, Collection]:
        """Sayfa koleksiyonuna Defter sayfalarını ekler; bir ayna notunun yerini alan sayfa
        (`onceki`) o notu gizler. Sayfalar koleksiyonun başında, en yeni düzenlenen önce değil
        başlık sırasıyla durur."""
        pages = [r for r in self.pages() if r.data.get("koleksiyon") == key]
        if not pages:
            return fkey, col
        sig = (fkey, "sayfa", tuple((r.id, r.title, len(r.body), hash(r.body),
                                     json.dumps(r.data, sort_keys=True)) for r in pages))
        replaced = {r.data.get("onceki") for r in pages if r.data.get("onceki")}
        items = [Note(ref=r.ref, collection=key, title=r.title, parent_path=[], fields={},
                      body_md=r.body, data=dict(r.data), rid=r.id, origin="sayfa") for r in pages]
        items += [n for n in col.items if n.ref not in replaced]
        return sig, Collection(key=col.key, label=col.label, icon=col.icon, kind=col.kind or "pages",
                               exists=True, columns=col.columns, intro=col.intro, exported=col.exported,
                               items=items, devam_et=col.devam_et, source=col.source, title=col.title)

    # -------------------------------------------------- araştırmalar

    def _research_collection(self, mkey: tuple | None, mirror: Collection) -> tuple[tuple | None, Collection]:
        """Araştırmalar vault'tan: en yeni önce. Aynadaki eski sayfa vault'a taşındıysa
        (aynı başlık) ref'i ve simgesi korunur; taşınmamış olan sonda kalır."""
        base = self._safe(RESEARCH_DIR)
        if base is None or not base.is_dir():
            return mkey, mirror
        files = []
        for e in sorted(os.scandir(base), key=lambda e: e.name):
            if (e.name.endswith(".md") and e.name != RESEARCH_HUB and not e.name.startswith(".")
                    and e.is_file(follow_symlinks=False)):
                st = e.stat(follow_symlinks=False)
                files.append((Path(e.path), (st.st_mtime_ns, st.st_size)))
        hkey, hub = self._cached(self._safe(f"{RESEARCH_DIR}/{RESEARCH_HUB}"),
                                 lambda t: vault_md(_drop_h1(parse_frontmatter(nfc(t))[1])) or None)
        sig = ("arastirma", mkey, hkey, tuple((str(p), k) for p, k in files))
        old = {tr_fold(split_emoji(n.title)[1], loose=True): n for n in mirror.items}
        notes = []
        for path, _ in files:
            _, parsed = self._cached(path, parse_research_note)
            if parsed and not parsed[3]:
                notes.append(parsed)
        notes.sort(key=lambda x: (x[4], x[0]), reverse=True)
        seen: set[str] = set()
        items: list[Note] = []
        moved = set()
        for title, body, sub, _, _ in notes:
            fk = tr_fold(title, loose=True)
            prev = old.get(fk)
            if prev is not None and prev.ref not in seen:
                seen.add(prev.ref)
                ref, icon = prev.ref, prev.emoji
                moved.add(prev.ref)
            else:
                ref, icon = make_ref("arastirmalar", title, [], seen), None
            items.append(Note(ref=ref, collection="arastirmalar", title=title, parent_path=[], fields={},
                              body_md=body, icon=icon, origin="vault", subtitle=sub or None))
        for n in mirror.items:
            if n.ref not in moved and n.ref not in seen:
                seen.add(n.ref)
                items.append(n)
        return sig, Collection(key="arastirmalar", label=mirror.label, icon=mirror.icon, kind="pages",
                               exists=True, intro=hub, exported=mirror.exported, items=items,
                               title=mirror.title)

    # -------------------------------------------------- ders notları

    def _course_files(self) -> list[tuple[Path, tuple]]:
        """`DERS_DIR` altındaki .md dosyaları (hub hariç); sembolik bağ ve gizli
        klasör atlanır, kök dışına çıkılmaz."""
        base = self._safe(DERS_DIR)
        if base is None or not base.is_dir():
            return []
        out = []
        stack = [base]
        while stack:
            d = stack.pop()
            for e in os.scandir(d):
                if e.name.startswith("."):
                    continue
                if e.is_dir(follow_symlinks=False):
                    stack.append(Path(e.path))
                elif e.name.endswith(".md") and e.is_file(follow_symlinks=False):
                    p = Path(e.path)
                    if self._safe(p.relative_to(self.root)) != p or (d == base and p.name == Path(DERS_HUB).name):
                        continue
                    st = e.stat(follow_symlinks=False)
                    out.append((p, (st.st_mtime_ns, st.st_size)))
        out.sort()
        return out

    def _ders_collection(self, mkey: tuple | None, mirror: Collection) -> tuple[tuple | None, Collection]:
        hkey, hub = self._cached(self._safe(DERS_HUB), parse_course_hub)
        if hub is None:
            return mkey, mirror                       # hub yok: eski davranış (yalnız ayna)
        meta, intro, sections = hub
        files = self._course_files()
        from .ders_edit import DERS_HUB as HUB_REL, rid_for
        edits = self.ders_overlay() if self.ders_overlay else {}
        sig = ("ders", mkey, hkey, tuple((str(p), k) for p, k in files), tuple(sorted(edits.items())))
        notes: dict[str, list[tuple[str, str, str, str]]] = {}
        order: list[str] = []                         # katlanmış ders adı, ilk görülen yazımıyla
        spelled: dict[str, str] = {}
        for path, _ in files:
            _, parsed = self._cached(path, parse_course_note)
            if not parsed:
                continue
            ders, title, body, sensitive, raw = parsed
            if sensitive:
                continue
            rel = path.relative_to(self.root).as_posix()
            if rid_for(rel, None) in edits:
                raw = edits[rid_for(rel, None)]
                body = vault_md(raw)
            fk = tr_fold(ders, loose=True)
            if fk not in notes:
                notes[fk] = []
                order.append(fk)
                spelled[fk] = ders
            notes[fk].append((title, body, raw, rel))
        seen = {n.ref for n in mirror.items}
        items: list[Note] = []
        names = {tr_fold(t, loose=True): t for t, *_ in sections}
        term = str(meta.get("donem") or "").strip()
        # v1.6: `ikonlar:` blok listesi (`- Ders adı: 🎛️`): ders sayfasının simgesi.
        # Başlığa yazılmaz ki ref, PDF klasörü ve notların `ders:` eşlemesi değişmesin.
        icons: dict[str, str] = {}
        for row in meta.get("ikonlar") if isinstance(meta.get("ikonlar"), list) else []:
            if isinstance(row, dict):
                for name, em in row.items():
                    if isinstance(em, str) and em.strip():
                        icons[tr_fold(plain(str(name)), loose=True)] = em.strip()
        for title, body, head, raw in sections:
            fk = tr_fold(title, loose=True)
            own = sorted(notes.get(fk, []), key=lambda x: tr_fold(x[0], loose=True))
            if rid_for(HUB_REL, head) in edits:
                raw = edits[rid_for(HUB_REL, head)]
                body = vault_md(raw)
            suffix = ""
            if own:
                suffix = "### Bu dersin notları\n\n" + "\n".join(f"- {t}" for t, *_ in own)
            shown = (body + "\n\n" if body else "") + suffix if suffix else body
            items.append(Note(ref=make_ref("ders", title, [], seen), collection="ders", title=title,
                              parent_path=[term] if term else [], fields={}, body_md=shown, course=title,
                              icon=icons.get(fk), origin="vault", vpath=HUB_REL, vsection=head,
                              edit_body=raw, suffix=suffix))
            for t, b, r, rel in own:
                items.append(Note(ref=make_ref("ders", t, [title], seen), collection="ders", title=t,
                                  parent_path=[title], fields={}, body_md=b, origin="vault",
                                  vpath=rel, edit_body=r))
        for fk in order:                              # hub'da bölümü olmayan ders
            if fk in names:
                continue
            for t, b, r, rel in sorted(notes[fk], key=lambda x: tr_fold(x[0], loose=True)):
                items.append(Note(ref=make_ref("ders", t, [spelled[fk]], seen), collection="ders", title=t,
                                  parent_path=[spelled[fk]], fields={}, body_md=b, origin="vault",
                                  vpath=rel, edit_body=r))
        for n in mirror.items:                        # Notion'daki eski notlar, ref'leri aynı
            items.append(Note(ref=n.ref, collection=n.collection, title=n.title,
                              parent_path=[DERS_OLD, *n.parent_path], fields=n.fields, body_md=n.body_md))
        return sig, Collection(key="ders", label=mirror.label, icon=mirror.icon, kind="pages", exists=True,
                               intro=intro, exported=mirror.exported, items=items, title=mirror.title)

    def collection(self, key: str) -> Collection | None:
        if key not in COLLECTION_BY_KEY:
            return None
        return self._collection_with_key(key)[1]

    def collections(self) -> list[Collection]:
        return [self.collection(c[0]) for c in COLLECTIONS]

    def _ref_map(self) -> dict[str, Note]:
        pairs = [self._collection_with_key(c[0]) for c in COLLECTIONS]
        sig = tuple(p[0] for p in pairs)
        with self._lock:
            if self._refs and self._refs[0] == sig:
                return self._refs[1]
        refs = {n.ref: n for _, col in pairs for n in col.items}
        with self._lock:
            self._refs = (sig, refs)
        return refs

    def note(self, ref: str) -> Note | None:
        if not REF_RE.match(ref or ""):
            return None
        return self._ref_map().get(ref)

    def all_notes(self) -> list[Note]:
        return list(self._ref_map().values())

    def home_meta(self) -> dict:
        """Ana-Sayfa.md frontmatter'ı (`devam_et`), yoksa {}."""
        _, meta = self._cached(self._safe(f"{MIRROR_DIR}/Ana-Sayfa.md"),
                               lambda t: parse_frontmatter(nfc(t))[0])
        return meta or {}

    def mirror_exported(self) -> str | None:
        vals = [c.exported for c in self.collections() if c.exported]
        return max(vals) if vals else None

    # -------------------------------------------------- günlükler

    def _journal_files(self) -> list[tuple[str, str, Path, tuple]]:
        """(gün, kaynak, yol, (mtime_ns, boyut)). Yıl klasörleri kökte güvenlik
        denetiminden geçer; dosya adı gün kalıbına uymalı, sembolik bağ atlanır."""
        base = self._safe(JOURNAL_DIR)
        if base is None or not base.is_dir():
            return []
        out = []
        for source, d in (("notion", base), ("mesajlar", self._safe(f"{JOURNAL_DIR}/mesajlardan"))):
            if d is None or not d.is_dir():
                continue
            for year in sorted(os.scandir(d), key=lambda e: e.name):
                if not (re.fullmatch(r"\d{4}", year.name) and year.is_dir(follow_symlinks=False)):
                    continue
                for f in os.scandir(year.path):
                    stem = f.name[:-3] if f.name.endswith(".md") else ""
                    if not (DAY_RE.match(stem) and stem.startswith(year.name)):
                        continue
                    if not f.is_file(follow_symlinks=False):
                        continue
                    st = f.stat(follow_symlinks=False)
                    out.append((stem, source, Path(f.path), (st.st_mtime_ns, st.st_size)))
        return out

    def journal(self) -> dict[str, list[JournalDoc]]:
        """gün → boş olmayan günlük belgeleri (notion önce, sonra mesajlar)."""
        files = self._journal_files()
        sig = tuple((p, k) for _, _, p, k in files)
        with self._lock:
            if self._journal and self._journal[0] == sig:
                return self._journal[1]
        days: dict[str, list[JournalDoc]] = {}
        for day, source, path, _ in files:
            _, doc = self._cached(path, lambda t, d=day, s=source: parse_journal_file(d, s, t))
            if doc is not None and not doc.empty:
                days.setdefault(day, []).append(doc)
        for docs in days.values():
            docs.sort(key=lambda d: 0 if d.source == "notion" else 1)
        with self._lock:
            self._journal = (sig, days)
        return days

    def journal_day(self, day: str) -> list[JournalDoc]:
        if not DAY_RE.match(day):
            return []
        docs = []
        for source, rel in (("notion", f"{JOURNAL_DIR}/{day[:4]}/{day}.md"),
                            ("mesajlar", f"{JOURNAL_DIR}/mesajlardan/{day[:4]}/{day}.md")):
            _, doc = self._cached(self._safe(rel), lambda t, s=source: parse_journal_file(day, s, t))
            if doc is not None and not doc.empty:
                docs.append(doc)
        return docs
