"""v1.8 İkarus eylemleri: modelin önerdiği işler (anımsatıcı, takvim olayı, koleksiyon kaydı,
günlüğe ek). Sunucu hiçbir eylemi YAPMAZ; yalnız cevaptaki ```ikarus-eylem bloğunu ayrıştırıp
doğrular ve `actions` alanında döndürür. Uygulama kartta gösterir, Osman "Ekle" demeden yazılmaz.
Anımsatıcı ve takvim olayı cihazda (EventKit) yapılır; sunucu takvime erişmez.
"""
from __future__ import annotations

import json
import re
from datetime import datetime

from . import koleksiyon as kol
from .vault import COLLECTION_BY_KEY

FENCE = "ikarus-eylem"
KINDS = {"reminder", "event", "collection_add", "collection_edit", "journal_append"}
_BLOCK = re.compile(r"```" + FENCE + r"\s*(.*?)```", re.S)
_DAY = re.compile(r"^\d{4}-\d{2}-\d{2}$")
MAX_ACTIONS = 5


def editable_collections() -> list[tuple[str, str]]:
    """Yazılabilen koleksiyonlar: vault'ta kayıt dosyası olanlar (Kitaplar, Filmler, Şiirler)."""
    return [(k, COLLECTION_BY_KEY[k][1]) for k in kol.SCHEMAS if k in COLLECTION_BY_KEY]


def _field_doc(f: kol.Field) -> str:
    kind = {"number": "sayı", "multi": "virgülle liste", "date": "YYYY-AA-GG", "select": "seçim"}.get(f.type, "metin")
    opts = f": {' | '.join(f.options)}" if f.options and f.type == "select" else ""
    return f"{f.key} ({f.label}, {kind}{opts})"


def collections_doc() -> str:
    """Koleksiyonların gerçek alanları: kart alan adını tahmin etmesin (22 Kas)."""
    out = []
    for k, label in editable_collections():
        sch = kol.SCHEMAS[k]
        out.append(f"- {k} ({label}): " + ", ".join(_field_doc(f) for f in sch.fields))
    return "\n".join(out) or "- yok"


def prompt(now: datetime, today: str) -> str:
    return "\n".join([
        "# İş önerme (v1.8)",
        f"Şu an: {now.strftime('%Y-%m-%d %H:%M')} (Europe/Istanbul). Osman'ın bugünü: {today} (gün 05:00'te başlar).",
        "Takvime ekleme, hatırlatma, koleksiyona ekleme, günlüğe yazma gibi işleri sen hazırlarsın: kısa bir",
        "cümleyle ne hazırladığını söyle ve cevabın SONUNA tek bir",
        f"```{FENCE} bloğu koy (JSON nesne ya da dizi, en çok {MAX_ACTIONS}). Kart Osman'a gösterilir; \"Ekle\" deyince",
        "takvimine (Apple Takvim ve Google) ya da ilgili yere yazılır. \"Yetkim yok\", \"bilgileri yaz da",
        "hazırlayayım\" deme: işi kartla öner, Osman onaylar. Fotoğrafta davetiye, bilet, randevu kâğıdı,",
        "afiş gibi tarihli bir şey varsa bilgiyi kendin oku ve etkinlik kartını hemen çıkar. Okuyamadığın",
        "alanı uydurma; bitiş saati yazmıyorsa `end` koyma.",
        "Türler ve alanlar:",
        '- {"kind":"reminder","title":"…","due":"YYYY-MM-DDTHH:MM"}  (due isteğe bağlı)',
        '- {"kind":"event","title":"…","start":"YYYY-MM-DDTHH:MM","end":"YYYY-MM-DDTHH:MM","location":"…"}  (end ve location isteğe bağlı)',
        '- {"kind":"collection_add","collection":"<anahtar>","title":"…","fields":{"<alan>":"…"}}',
        '- {"kind":"collection_edit","collection":"<anahtar>","title":"<kayıttaki tam ad>","fields":{"<alan>":"yeni değer"},"new_title":"…"}',
        "  (var olan kaydı düzeltir: yalnız değişen alanları yaz; new_title yalnız ad değişecekse. Boş",
        "  bırakılacak alan için \"\" yaz. Kayıt silinmez; bir satırı ikiye bölmek = düzelt + yeni ekle)",
        '- {"kind":"journal_append","day":"YYYY-MM-DD","title":"Günlüğe ek","body":"…"}',
        "Koleksiyonlar ve alanları (fields anahtarı olarak soldaki kısa adı kullan; seçenekli alanda",
        "yalnız listedeki değerler):",
        collections_doc(),
        "Koleksiyondaki bir kaydı düzeltmek gerekiyorsa (yıl, yönetmen, ad…) collection_edit kartı",
        "hazırla; \"elle düzelt\", \"benim/Hermes'in yazma yolu yok\" deme, Osman kartı onaylar.",
        "Önceki konuşmada \"[Kart: …]\" satırları kartların gerçek sonucudur (eklendi, hata, vazgeçildi);",
        "hata yazıyorsa sebebini oradan oku ve düzeltilmiş kartı yeniden öner.",
        "Günlüğe taslak istenirse gövdeyi Osman'ın ağzından, birinci tekil kişiyle, yalnız bağlamdaki",
        "kayıt ve duraklardan yaz; uydurma. Günlük taslağı eklenir, mevcut yazının üzerine yazılmaz.",
        "Osman iş istemediyse blok koyma.",
    ])


def _clean(a: dict) -> dict | None:
    if not isinstance(a, dict) or a.get("kind") not in KINDS:
        return None
    out = {"kind": a["kind"], "title": str(a.get("title") or "").strip()[:200]}
    for k in ("due", "start", "end"):
        if isinstance(a.get(k), str) and a[k].strip():
            out[k] = a[k].strip()[:40]
    if a["kind"] == "event" and isinstance(a.get("location"), str) and a["location"].strip():
        out["location"] = a["location"].strip()[:200]
    if a["kind"] == "event" and a.get("all_day") is True:
        out["all_day"] = True
    kind = a["kind"]
    if kind == "event" and "start" not in out:
        return None
    if kind in ("collection_add", "collection_edit"):
        key = str(a.get("collection") or "")
        if key not in dict(editable_collections()):
            return None
        out["collection"] = key
        f = a.get("fields")
        if isinstance(f, dict):
            sch = kol.SCHEMAS[key]
            fields = {}
            for k, v in list(f.items())[:12]:
                fld = sch.field(str(k))
                if fld is None or not isinstance(v, (str, int, float)):
                    continue   # bilinmeyen alan kartı düşürmez, yalnız o alan gitmez
                fields[fld.key] = ", ".join(map(str, v)) if isinstance(v, list) else str(v)[:200]
            if fields:
                out["fields"] = fields
    if kind == "collection_edit":
        nt = str(a.get("new_title") or "").strip()[:200]
        if nt and nt != out["title"]:
            out["new_title"] = nt
        if not out.get("fields") and "new_title" not in out:
            return None
    if kind == "journal_append":
        body = str(a.get("body") or "").strip()
        day = str(a.get("day") or "")
        if not body or not _DAY.match(day):
            return None
        out["body"] = body[:8000]
        out["day"] = day
        out["title"] = out["title"] or "Günlüğe ek"
    if kind in ("reminder", "event", "collection_add", "collection_edit") and not out["title"]:
        return None
    return out


def extract(answer: str) -> tuple[str, list[dict]]:
    """(blok çıkarılmış cevap, doğrulanmış eylemler). Bozuk blok metinde kalmaz, eylemi de olmaz."""
    m = _BLOCK.search(answer or "")
    if not m:
        return answer, []
    text = (answer[:m.start()] + answer[m.end():]).strip()
    try:
        raw = json.loads(m.group(1))
    except (ValueError, TypeError):
        return text, []
    items = raw if isinstance(raw, list) else [raw]
    acts = [c for c in (_clean(x) for x in items[:MAX_ACTIONS]) if c]
    return text, acts


def resolve_edits(actions: list[dict], collection) -> tuple[list[dict], list[str]]:
    """Düzeltme kartlarını gerçek kayda bağlar: `ref` ve ekranda gösterilecek `changes`
    (alan, eski → yeni). Kayıt bulunamazsa kart düşer, sebebi cevaba not edilir.
    `collection(key)` → {"items": [{"ref","title","fields":{etiket: değer}}]}."""
    out, notes = [], []
    for a in actions:
        if a.get("kind") != "collection_edit":
            out.append(a)
            continue
        try:
            items = collection(a["collection"])["items"]
        except Exception:  # noqa: BLE001 — koleksiyon okunamadı: kart gösterilmez
            notes.append(f"“{a['title']}” için düzeltme kartı hazırlanamadı: koleksiyon okunamadı.")
            continue
        want = kol._fold(a["title"])
        hits = [it for it in items if kol._fold(it.get("title")) == want]
        if len(hits) != 1:
            why = "bu adla kayıt bulunamadı" if not hits else "bu adla birden çok kayıt var"
            notes.append(f"“{a['title']}” için düzeltme kartı hazırlanamadı: {why}.")
            continue
        it = hits[0]
        sch = kol.SCHEMAS[a["collection"]]
        changes = []
        for k, v in (a.get("fields") or {}).items():
            f = sch.field(k)
            cur = (it.get("fields") or {}).get(f.label)
            cur = "" if cur is None else (", ".join(map(str, cur)) if isinstance(cur, list) else str(cur))
            if cur.strip() != v.strip():
                changes.append({"key": f.key, "label": f.label, "from": cur, "to": v})
        if a.get("new_title"):
            changes.insert(0, {"key": "title", "label": "Ad", "from": it["title"], "to": a["new_title"]})
        if not changes:
            notes.append(f"“{a['title']}” zaten istenen hâlde; düzeltme gerekmedi.")
            continue
        out.append({**a, "ref": it["ref"], "changes": changes})
    return out, notes
