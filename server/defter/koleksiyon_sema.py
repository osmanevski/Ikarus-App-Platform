"""Koleksiyonun şema dosyası: seçenek renkleri ve adlı görünümler (Notion veri turu, 20 Kas 2026).

`🧠 500-Knowledge/Koleksiyonlar/<klasör>/_sema.json` — Notion'dan bir kez salt-okunur
aktarıldı, sahibi vault. Biçim (Türkçe anahtarlar, vault'taki kayıtlar gibi):

    {"surum": 1,
     "alanlar": {"durum": {"secenekler": [{"ad": "Okundu", "renk": "purple"}, …]}, …},
     "gorunumler": [
       {"ad": "Okunacak Kitaplar", "duzen": "tablo",          # tablo | pano | zaman
        "alanlar": ["title", "yazar", …],                     # gösterilen alanlar (sırayla)
        "suzgec": {"hepsi": [{"alan": "durum", "degil": "Okundu"}]},   # hepsi | herhangi
        "siralama": [{"alan": "durum", "yon": "artan"}],      # artan | azalan
        "grupla": "platformlar", "bos_gruplari_gizle": true,  # pano
        "zaman": {"baslangic": "tarih", "bitis": "tarih_bitis"}}]}  # zaman çizelgesi

Kural anahtarları: `esit`, `degil`, `icerir`, `icermez`, `bos`, `dolu`. Alan adı şemanın
frontmatter anahtarıdır; `title` kaydın başlığı.

Bu modül saf: dosyayı API biçimine çevirir (İngilizce anahtarlar). Bilinmeyen alan,
düzen, renk ya da kural sessizce düşer; bozuk dosya görünümsüz koleksiyon demektir.
"""
from __future__ import annotations

import json
import re
import unicodedata

from . import koleksiyon as kol

FILE = "_sema.json"
COLORS = ("default", "gray", "brown", "orange", "yellow", "green", "blue", "purple", "pink", "red")
LAYOUTS = {"tablo": "table", "pano": "board", "zaman": "timeline"}
OPS = {"esit": "is", "degil": "is_not", "icerir": "contains", "icermez": "not_contains",
       "bos": "empty", "dolu": "not_empty"}
TITLE = "title"


def _nfc(s) -> str:
    return unicodedata.normalize("NFC", str(s or "")).strip()


def _slug(name: str, seen: set[str]) -> str:
    s = kol.nfc(name).lower()
    for a, b in (("ı", "i"), ("ğ", "g"), ("ü", "u"), ("ş", "s"), ("ö", "o"), ("ç", "c"), ("â", "a"), ("î", "i")):
        s = s.replace(a, b)
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode()
    s = re.sub(r"[^a-z0-9]+", "-", s).strip("-") or "gorunum"
    base, i = s, 2
    while s in seen:
        s, i = f"{base}-{i}", i + 1
    seen.add(s)
    return s


def _field_ok(schema: kol.Schema, key) -> bool:
    return isinstance(key, str) and (key == TITLE or schema.field(key) is not None)


def _rule(schema: kol.Schema, r) -> dict | None:
    if not isinstance(r, dict) or not _field_ok(schema, r.get("alan")):
        return None
    for k, op in OPS.items():
        if k not in r:
            continue
        if op in ("empty", "not_empty"):
            return {"field": r["alan"], "op": op, "value": None}
        v = _nfc(r[k])
        return {"field": r["alan"], "op": op, "value": v} if v else None
    return None


def _view(schema: kol.Schema, v, seen: set[str]) -> dict | None:
    if not isinstance(v, dict):
        return None
    name = _nfc(v.get("ad"))
    layout = LAYOUTS.get(_nfc(v.get("duzen")))
    if not name or layout is None:
        return None
    props = [p for p in (v.get("alanlar") or []) if _field_ok(schema, p)]
    if TITLE not in props:
        props.insert(0, TITLE)
    out = {"id": _slug(name, seen), "name": name, "layout": layout, "properties": props,
           "filter": None, "sort": [], "group_by": None, "hide_empty_groups": False, "timeline": None}
    f = v.get("suzgec")
    if isinstance(f, dict):
        match = "any" if "herhangi" in f else "all"
        rules = [x for x in (_rule(schema, r) for r in f.get("herhangi" if match == "any" else "hepsi") or [])
                 if x]
        if rules:
            out["filter"] = {"match": match, "rules": rules}
    for s in v.get("siralama") or []:
        if isinstance(s, dict) and _field_ok(schema, s.get("alan")):
            out["sort"].append({"field": s["alan"], "dir": "desc" if s.get("yon") == "azalan" else "asc"})
    if layout == "board":
        g = v.get("grupla")
        f = schema.field(g) if isinstance(g, str) else None
        if f is None or f.type not in ("select", "multi"):
            out["layout"] = "table"           # grupsuz pano yok: tablo olarak göster
        else:
            out["group_by"] = g
            out["hide_empty_groups"] = bool(v.get("bos_gruplari_gizle"))
    if layout == "timeline":
        z = v.get("zaman") or {}
        start = z.get("baslangic") if isinstance(z, dict) else None
        f = schema.field(start) if isinstance(start, str) else None
        if f is None or f.type != "date":
            return None
        end = z.get("bitis")
        fe = schema.field(end) if isinstance(end, str) else None
        out["timeline"] = {"start": start, "end": end if fe is not None and fe.type == "date" else None}
    return out


def parse(schema: kol.Schema, text: str) -> dict:
    """Döner: {"options": {alan: [(ad, renk), …]}, "views": [...]}. Bozuk dosya → boş."""
    try:
        raw = json.loads(text)
    except ValueError:
        raw = None
    if not isinstance(raw, dict):
        return {"options": {}, "views": []}
    options: dict[str, list[tuple[str, str]]] = {}
    for key, spec in (raw.get("alanlar") or {}).items():
        if schema.field(key) is None or not isinstance(spec, dict):
            continue
        seen: set[str] = set()
        lst = []
        for o in spec.get("secenekler") or []:
            if not isinstance(o, dict):
                continue
            name = _nfc(o.get("ad"))
            if not name or name in seen:
                continue
            seen.add(name)
            color = _nfc(o.get("renk"))
            lst.append((name, color if color in COLORS else "default"))
        if lst:
            options[key] = lst
    vseen: set[str] = set()
    views = [x for x in (_view(schema, v, vseen) for v in raw.get("gorunumler") or []) if x]
    return {"options": options, "views": views}


def apply(fields: list[dict], sema: dict) -> list[dict]:
    """API şemasına renkleri ekler; şema dosyasındaki seçenekler (Notion sırası) önce gelir."""
    for f in fields:
        opts = sema.get("options", {}).get(f["key"])
        if not opts:
            continue
        names = [n for n, _ in opts]
        f["options"] = names + [o for o in f["options"] if o not in names]
        f["colors"] = {n: c for n, c in opts}
    return fields
