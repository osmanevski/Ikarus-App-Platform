"""Koleksiyonların asıl kaynağı: vault'ta kayıt başına bir md dosyası (Osman, 19 Kas 2026).

`🧠 500-Knowledge/Koleksiyonlar/{Filmler,Kitaplar,Şiirler}/<başlık>.md`

    ---
    title: "Yalnızız"
    id: "3b956e63-…"            # sabit kimlik: ref bundan türer, ad değişse de kalır
    type: kitap
    created: "2026-11-19"
    modified: "2026-11-19"
    tags: ["koleksiyon", "kitap"]
    yazar: "Peyami Safa"
    durum: "Okundu"
    …
    ---

    <gövde: not, şiir metni>

Değerler JSON biçiminde yazılır (YAML'ın alt kümesi; Obsidian okur). Okurken
Obsidian'ın kendi yazdığı biçimler de kabul edilir: tırnaksız değer, `- öge`
blok listeleri.

Bu modül saf: dosya biçimi, şema, doğrulama ve düzenleme uygulama. Yazmayı
yayın betiği (`render_collections`) yapar; Defter süreci vault'a yazmaz.
"""
from __future__ import annotations

import hashlib
import json
import re
import unicodedata
import uuid
from dataclasses import dataclass, field
from datetime import date

ROOT = "🧠 500-Knowledge/Koleksiyonlar"


@dataclass(frozen=True)
class Field:
    key: str          # frontmatter anahtarı
    label: str        # uygulamadaki sütun adı (Notion aynasıyla aynı)
    type: str         # text | number | select | multi | date
    options: tuple[str, ...] = ()
    column: bool = True   # tablo sütunu mu (yoksa yalnız kayıt sayfasında)


@dataclass(frozen=True)
class Schema:
    key: str          # koleksiyon anahtarı (API)
    folder: str       # Koleksiyonlar/<folder>
    type: str         # frontmatter `type`
    title_label: str  # tablonun ilk sütunu
    fields: tuple[Field, ...]

    @property
    def columns(self) -> list[str]:
        return [self.title_label] + [f.label for f in self.fields if f.column]

    def field(self, key: str) -> Field | None:
        """Alan, frontmatter anahtarıyla ya da uygulamadaki adıyla ("Durum", "Yıl", "Puanım (10)").
        İkarus kartı görünen adı yazabilir (22 Kas: "bilinmeyen alan: 'Durum'"); ikisi de aynı alandır."""
        hit = next((f for f in self.fields if f.key == key), None)
        if hit is not None:
            return hit
        k = _fold(key)
        return next((f for f in self.fields if _fold(f.label) == k or _fold(f.key) == k
                     or _fold(f.label).split("(")[0].strip() == k), None)


def _fold(s: str) -> str:
    s = unicodedata.normalize("NFC", str(s or "")).replace("İ", "i").replace("I", "ı").lower()
    return re.sub(r"[\s_]+", " ", s).strip()


FILM_TUR = ("Dram", "Komedi", "Aksiyon", "Gerilim", "Korku", "Bilim Kurgu", "Fantastik", "Animasyon",
            "Belgesel", "Suç", "Romantik", "Savaş", "Tarih", "Macera", "Aile", "Gizem", "Müzik")
PLATFORM = ("Netflix", "Prime Video", "Disney+", "MUBI", "Max", "Apple TV+", "Apple TV Store",
            "YouTube", "TOD", "tabii", "TV+")

SCHEMAS: dict[str, Schema] = {
    "filmler": Schema("filmler", "Filmler", "film", "Film", (
        Field("yil", "Yıl", "number"),
        Field("durum", "Durum", "select", ("İzlenecek", "İzlendi")),
        Field("puan", "Puanım (10)", "number"),
        Field("yonetmen", "Yönetmen", "text"),
        Field("tur", "Tür", "multi", FILM_TUR),
        Field("platformlar", "Platformlar", "multi", PLATFORM),
        Field("izleme_listesi_tarihi", "Watchlist Tarihi", "date", column=False),
        Field("platform_kontrolu", "Platform Kontrolü", "date", column=False),
    )),
    "kitaplar": Schema("kitaplar", "Kitaplar", "kitap", "Kitaplar", (
        Field("yazar", "Yazar", "text"),
        Field("tur", "Tür", "select"),
        Field("durum", "Durum", "select", ("Planlandı", "Okunuyor", "Okundu")),
        Field("dil", "Dil", "select", ("Türkçe", "İngilizce")),
        Field("sayfa", "Sayfa Sayısı", "number"),
        Field("tarih", "Tarihler", "date"),
        Field("tarih_bitis", "Bitiş", "date", column=False),
    )),
    "siirler": Schema("siirler", "Şiirler", "siir", "Şir", (
        Field("yazar", "Yazar", "text"),
        Field("yil", "Yıl", "text"),
        Field("tarih_turu", "Tarih Türü", "select"),
        Field("kaynak", "Kaynak", "text"),
    )),
    # Defter'de açılan / düzenlenen serbest sayfalar (Notion'un sayfası). Kayıt biçimi aynı;
    # `koleksiyon` sayfanın göründüğü sayfa koleksiyonu, `onceki` yerini aldığı Notion aynası notu.
    "sayfalar": Schema("sayfalar", "Sayfalar", "sayfa", "Sayfa", (
        Field("koleksiyon", "Koleksiyon", "select"),
        Field("onceki", "Önceki", "text", column=False),
    )),
}
# Sayfa açılabilen koleksiyonlar (vault.COLLECTIONS'ta tür "pages" olanlar).
PAGE_COLLECTIONS = ("kisisel", "ders", "arastirmalar", "yer-imleri", "arsiv")
META_KEYS = ("title", "id", "type", "created", "modified", "tags", "notion")
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def nfc(s: str) -> str:
    return unicodedata.normalize("NFC", s or "")


def ref_for(key: str, rid: str) -> str:
    return f"{key}:{hashlib.sha1(rid.encode('utf-8')).hexdigest()[:12]}"


def new_id() -> str:
    return str(uuid.uuid4())


# ---------------------------------------------------------------- biçim

def _value(raw: str):
    v = raw.strip()
    if not v:
        return None
    try:
        return json.loads(v)
    except ValueError:
        pass
    if v.startswith("[") and v.endswith("]"):
        inner = v[1:-1].strip()
        return [_value(p) for p in inner.split(",") if p.strip()] if inner else []
    if len(v) >= 2 and v[0] == v[-1] and v[0] in "'\"":
        return v[1:-1]
    return v


def parse_record(text: str) -> tuple[dict, str]:
    """Döner: (frontmatter, gövde). Frontmatter yoksa ({}, metin)."""
    text = nfc(text).replace("\r\n", "\n")
    if not text.startswith("---\n"):
        return {}, text.strip("\n")
    end = text.find("\n---", 3)
    if end < 0:
        return {}, text
    head, body = text[4:end], text[end + 4:]
    body = body.split("\n", 1)[1] if "\n" in body else ""
    meta: dict = {}
    cur = None
    for line in head.split("\n"):
        if not line.strip():
            continue
        if line[0] in " \t" or line.lstrip().startswith("- "):
            s = line.strip()
            if cur is not None and s.startswith("-"):
                if not isinstance(meta.get(cur), list):
                    meta[cur] = []
                item = _value(s[1:])
                if item is not None:
                    meta[cur].append(item)
            continue
        k, sep, v = line.partition(":")
        if not sep:
            continue
        cur = k.strip()
        meta[cur] = _value(v)
    return meta, body.strip("\n")


def _dump(v) -> str:
    return json.dumps(v, ensure_ascii=False)


def render_record(meta: dict, body: str) -> str:
    """Kararlı çıktı: önce üst alanlar (sabit sıra), sonra şema alanları (verilen sıra).
    Boş değer yazılmaz."""
    lines = ["---"]
    for k in META_KEYS:
        if meta.get(k) not in (None, "", []):
            lines.append(f"{k}: {_dump(meta[k]) if k != 'type' else meta[k]}")
    for k, v in meta.items():
        if k in META_KEYS or v in (None, "", []):
            continue
        lines.append(f"{k}: {_dump(v)}")
    lines.append("---")
    out = "\n".join(lines) + "\n"
    body = (body or "").strip("\n")
    return out + ("\n" + body + "\n" if body else "")


_BAD = re.compile(r'[\\/:*?"<>|#^\[\]\x00-\x1f]')


def file_stem(title: str) -> str:
    s = _BAD.sub(" ", nfc(title)).strip().strip(".")
    s = " ".join(s.split())[:120].strip()
    return s or "Adsız"


# ---------------------------------------------------------------- doğrulama

class Invalid(ValueError):
    pass


def _num(v):
    if v is None or v == "":
        return None
    if isinstance(v, bool):
        raise Invalid("sayı bekleniyordu")
    if isinstance(v, (int, float)):
        return int(v) if float(v).is_integer() else float(v)
    s = str(v).strip().replace(",", ".")
    try:
        f = float(s)
    except ValueError as e:
        raise Invalid(f"sayı değil: {v!r}") from e
    return int(f) if f.is_integer() else f


def clean_value(f: Field, v):
    """API'den gelen değeri şemaya göre denetler/biçimler. None = alanı boşalt."""
    if v is None:
        return None
    if f.type == "number":
        return _num(v)
    if f.type == "multi":
        if isinstance(v, str):
            v = [p for p in v.split(",")]
        if not isinstance(v, list):
            raise Invalid(f"{f.label}: liste bekleniyordu")
        out = []
        for x in v:
            x = nfc(str(x)).strip()
            if x and x not in out:
                out.append(x)
        return out or None
    if f.type == "date":
        s = str(v).strip()[:10]
        if not s:
            return None
        if not DATE_RE.match(s):
            raise Invalid(f"{f.label}: tarih YYYY-AA-GG olmalı")
        date.fromisoformat(s)
        return s
    s = nfc(str(v)).strip()
    return s or None


def clean_data(schema: Schema, data: dict) -> dict:
    out = {}
    for k, v in (data or {}).items():
        f = schema.field(k)
        if f is None:
            raise Invalid(f"bilinmeyen alan: {k!r}")
        out[f.key] = clean_value(f, v)   # görünen adla gelse de dosyaya anahtarla yazılır
    return out


# ---------------------------------------------------------------- görüntü

def display(f: Field, v) -> str:
    if v is None or v == "" or v == []:
        return ""
    if isinstance(v, list):
        return ", ".join(str(x) for x in v if str(x).strip())
    if isinstance(v, float) and v.is_integer():
        v = int(v)
    return " ".join(str(v).split())


@dataclass
class Record:
    key: str
    id: str
    title: str
    data: dict                       # şema anahtarı → değer (yalnız dolu olanlar)
    body: str
    meta: dict = field(default_factory=dict)   # dosyanın tüm frontmatter'ı
    path: str | None = None          # Koleksiyonlar/ altındaki göreli yol

    @property
    def ref(self) -> str:
        return ref_for(self.key, self.id)

    def fields(self, schema: Schema) -> dict[str, str]:
        out = {}
        for f in schema.fields:
            s = display(f, self.data.get(f.key))
            if s:
                out[f.label] = s
        return out


def record_from_file(schema: Schema, text: str, stem: str, rel: str | None = None) -> Record:
    meta, body = parse_record(text)
    title = meta.get("title")
    title = nfc(str(title)).strip() if title not in (None, "") else nfc(stem)
    rid = str(meta.get("id") or "").strip() or f"dosya:{nfc(stem)}"
    data = {}
    for f in schema.fields:
        v = meta.get(f.key)
        if v in (None, "", []):
            continue
        try:
            data[f.key] = clean_value(f, v)
        except (Invalid, ValueError):
            data[f.key] = v if not isinstance(v, list) else [str(x) for x in v]
        if data[f.key] in (None, []):
            data.pop(f.key)
    return Record(key=schema.key, id=rid, title=title, data=data, body=body, meta=meta, path=rel)


def record_text(schema: Schema, rec: Record, today: str) -> str:
    meta = {k: v for k, v in rec.meta.items()}
    meta["title"] = rec.title
    meta["id"] = rec.id
    meta["type"] = schema.type
    meta.setdefault("created", today)
    meta["modified"] = today
    meta.setdefault("tags", ["koleksiyon", schema.type])
    for f in schema.fields:
        meta.pop(f.key, None)
    ordered = {k: meta[k] for k in META_KEYS if k in meta}
    for f in schema.fields:
        if rec.data.get(f.key) not in (None, "", []):
            ordered[f.key] = rec.data[f.key]
    for k, v in meta.items():          # elle eklenmiş başka alanlar korunur
        if k not in ordered:
            ordered[k] = v
    return render_record(ordered, rec.body)


def apply_edit(schema: Schema, rec: Record | None, op: str, payload: dict) -> Record | None:
    """Düzenlemeyi kayda uygular. `create`: yeni kayıt; `patch`: yalnız verilen
    alanlar; `delete`: None. İdempotent: aynı düzenleme iki kez uygulanırsa sonuç aynı."""
    if op == "delete":
        return None
    if op == "create" and rec is None:
        rec = Record(key=schema.key, id=payload["id"], title=payload.get("title") or "Adsız",
                     data={}, body="", meta={})
    if rec is None:
        return None
    rec = Record(key=rec.key, id=rec.id, title=rec.title, data=dict(rec.data), body=rec.body,
                 meta=dict(rec.meta), path=rec.path)
    if payload.get("title"):
        rec.title = payload["title"]
    for k, v in (payload.get("data") or {}).items():
        if v in (None, "", []):
            rec.data.pop(k, None)
        else:
            rec.data[k] = v
    if payload.get("body_md") is not None:
        rec.body = payload["body_md"]
    return rec
