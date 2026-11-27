"""Koleksiyon düzenleme kuyruğu: Defter yazar, yayın betiği vault'a uygular.

Defter süreci vault'a yazmaz (push anahtarı yok, kopyası salt-okunur). Her
düzenleme `collection_edits`'e bir satır olarak girer; `defter-koleksiyon-yayin`
(root, dakikada bir) bekleyenleri vault deposundaki dosyalara uygular, commit +
push eder ve satırları yayımlandı diye işaretler.

Okuma, vault kopyasındaki kayıtların üstüne bekleyen düzenlemeleri bindirir;
yayımlanan düzenleme vault kopyası tazelenene dek (BINDIRME_DK) bindirilmeye
devam eder. Düzenlemeler idempotenttir, iki kez uygulanmaları zararsızdır.
"""
from __future__ import annotations

import json
from datetime import datetime, timedelta

from . import koleksiyon as kol
from .db import Database, now_db, ts_db
from .service import ApiError
from .timeline import UTC
from .sayfalar import body_hash
from .vault import Vault

SCHEMA = """
CREATE TABLE IF NOT EXISTS collection_edits (
  seq INTEGER PRIMARY KEY AUTOINCREMENT,
  key TEXT NOT NULL, rid TEXT NOT NULL, op TEXT NOT NULL,
  payload TEXT NOT NULL, created_at TEXT NOT NULL,
  published_at TEXT, commit_sha TEXT, error TEXT);
CREATE INDEX IF NOT EXISTS collection_edits_pending ON collection_edits(published_at, seq);
"""
BINDIRME_DK = 20


class CollectionStore:
    def __init__(self, db: Database, vault: Vault):
        self.db = db
        self.vault = vault
        c = db.connect()
        try:
            c.executescript(SCHEMA)
        finally:
            c.close()
        vault.overlay = self.overlay
        vault.ders_overlay = self.ders_overlay

    # ------------------------------------------------------------ okuma

    def _live_edits(self, key: str | None = None) -> list[dict]:
        since = ts_db(datetime.now(UTC) - timedelta(minutes=BINDIRME_DK))
        q = "SELECT * FROM collection_edits WHERE (published_at IS NULL OR published_at > ?)"
        args: list = [since]
        if key:
            q += " AND key=?"
            args.append(key)
        with self.db.read() as c:
            rows = c.execute(q + " ORDER BY seq", args).fetchall()
        return [dict(r) for r in rows]

    def overlay(self, key: str, recs: list) -> list:
        edits = self._live_edits(key)
        if not edits:
            return recs
        sch = kol.SCHEMAS[key]
        by_id = {r.id: r for r in recs}
        order = [r.id for r in recs]
        for e in edits:
            payload = json.loads(e["payload"])
            cur = by_id.get(e["rid"])
            new = kol.apply_edit(sch, cur, e["op"], payload)
            if new is None:
                by_id.pop(e["rid"], None)
            else:
                if e["rid"] not in by_id:
                    order.append(e["rid"])
                by_id[e["rid"]] = new
        from .vault import tr_fold
        out = [by_id[i] for i in order if i in by_id]
        out.sort(key=lambda r: tr_fold(r.title, loose=True))
        return out

    def ders_overlay(self) -> dict[str, str]:
        """Yayımlanmamış (ya da yeni yayımlanmış) ders notu düzenlemeleri: rid → son gövde."""
        out: dict[str, str] = {}
        for e in self._live_edits("ders-not"):
            out[e["rid"]] = json.loads(e["payload"]).get("body_md", "")
        return out

    def patch_ders(self, ref: str, body: dict) -> dict:
        """Ders notu (vault) gövdesini düzenler: dosyaya `defter-koleksiyon-yayin` yazar."""
        from .ders_edit import rid_for, safe_rel
        n = self.vault.note(ref)
        if n is None or n.collection != "ders":
            raise ApiError(404, "note_not_found", "ders notu bulunamadı")
        if not n.vpath or not safe_rel(n.vpath):
            raise ApiError(409, "not_editable", "bu not düzenlenemez (Notion aynası ya da korunan dosya)")
        new = body.get("body_md")
        if not isinstance(new, str):
            raise ApiError(422, "nothing_to_update", "ders notunda yalnız gövde düzenlenir")
        base = body.get("base_hash")
        if base is not None and base != body_hash(n.edit_body or ""):
            raise ApiError(409, "conflict", "not bu arada değişti; güncel hâli yükleyip yeniden dene")
        self._add("ders-not", rid_for(n.vpath, n.vsection), "patch",
                  {"path": n.vpath, "section": n.vsection, "body_md": new})
        cur = self.vault.note(ref)
        return note_json(cur, editable=True) | {"body_raw": cur.edit_body}

    def pending(self) -> list[dict]:
        with self.db.read() as c:
            rows = c.execute("SELECT * FROM collection_edits WHERE published_at IS NULL ORDER BY seq").fetchall()
        return [dict(r) for r in rows]

    # ------------------------------------------------------------ yazma

    def _schema(self, key: str) -> kol.Schema:
        sch = kol.SCHEMAS.get(key)
        if sch is None:
            raise ApiError(404, "collection_not_editable", f"bu koleksiyon düzenlenemez: {key!r}")
        if key != "sayfalar" and self.vault.records_dir(key) is None:
            raise ApiError(409, "collection_not_migrated",
                           "koleksiyon henüz vault kayıtlarına taşınmadı; düzenleme kapalı")
        return sch

    def _current(self, key: str, ref: str) -> kol.Record:
        if key == "sayfalar":
            r = next((r for r in self.vault.pages() if r.ref == ref), None)
            if r is None:
                raise ApiError(404, "note_not_found", "sayfa bulunamadı")
            return kol.Record(key=key, id=r.id, title=r.title, data=dict(r.data), body=r.body)
        col = self.vault.collection(key)
        n = next((n for n in (col.items if col else []) if n.ref == ref), None)
        if n is None or n.rid is None:
            raise ApiError(404, "note_not_found", "kayıt bulunamadı")
        return kol.Record(key=key, id=n.rid, title=n.title, data=dict(n.data or {}), body=n.body_md)

    def _add(self, key: str, rid: str, op: str, payload: dict) -> None:
        with self.db.write() as c:
            c.execute("INSERT INTO collection_edits (key, rid, op, payload, created_at) VALUES (?,?,?,?,?)",
                      (key, rid, op, json.dumps(payload, ensure_ascii=False), now_db()))

    @staticmethod
    def _clean(sch: kol.Schema, body: dict, need_title: bool) -> dict:
        out: dict = {}
        title = body.get("title")
        if title is not None:
            title = kol.nfc(str(title)).strip()
            if not title:
                raise ApiError(422, "title_required", "başlık boş olamaz")
            out["title"] = title
        elif need_title:
            raise ApiError(422, "title_required", "başlık gerekli")
        try:
            data = kol.clean_data(sch, body.get("data") or {})
        except kol.Invalid as e:
            raise ApiError(422, "invalid_field", str(e)) from e
        if data:
            out["data"] = data
        if body.get("body_md") is not None:
            out["body_md"] = kol.nfc(str(body["body_md"])).strip("\n")
        return out

    def _check_page(self, data: dict, creating: bool) -> None:
        k = data.get("koleksiyon")
        if creating and not k:
            raise ApiError(422, "invalid_field", "sayfanın koleksiyonu gerekli")
        if k is not None and k not in kol.PAGE_COLLECTIONS:
            raise ApiError(422, "invalid_field", f"bu koleksiyona sayfa açılmaz: {k!r}")
        old = data.get("onceki")
        if old is not None:
            n = self.vault.note(old)
            if n is None or n.rid is not None or n.origin is not None:
                raise ApiError(422, "invalid_field", "yalnız Notion aynasındaki bir notun yerine sayfa açılır")

    def create(self, key: str, body: dict) -> dict:
        sch = self._schema(key)
        payload = self._clean(sch, body, need_title=True)
        if key == "sayfalar":
            self._check_page(payload.get("data") or {}, creating=True)
        payload["id"] = kol.new_id()
        self._add(key, payload["id"], "create", payload)
        return self._note(key, kol.ref_for(key, payload["id"]))

    def patch(self, key: str, ref: str, body: dict) -> dict:
        if key == "ders":
            return self.patch_ders(ref, body)
        sch = self._schema(key)
        cur = self._current(key, ref)
        base = body.get("base_hash")
        if base is not None and body.get("body_md") is not None and base != body_hash(cur.body):
            # Bu arada gövde başka yerden (Obsidian, başka cihaz) değişti: üzerine yazılmaz.
            raise ApiError(409, "conflict", "sayfa bu arada değişti; güncel hâli yükleyip yeniden dene")
        payload = self._clean(sch, body, need_title=False)
        if key == "sayfalar":
            self._check_page(payload.get("data") or {}, creating=False)
        if not payload:
            raise ApiError(422, "nothing_to_update", "değişiklik yok")
        self._add(key, cur.id, "patch", payload)
        return self._note(key, ref)

    def delete(self, key: str, ref: str) -> dict:
        self._schema(key)
        cur = self._current(key, ref)
        # Geri alma için kaydın son hâli saklanır.
        self._add(key, cur.id, "delete", {"title": cur.title, "data": cur.data, "body_md": cur.body})
        return {"ok": True, "ref": ref}

    def restore(self, key: str, ref: str) -> dict:
        """Son silinen hâli geri getirir (yayımlanmış olsa da)."""
        self._schema(key)
        with self.db.read() as c:
            rows = c.execute("SELECT * FROM collection_edits WHERE key=? AND op='delete' ORDER BY seq DESC",
                             (key,)).fetchall()
        row = next((r for r in rows if kol.ref_for(key, r["rid"]) == ref), None)
        if row is None:
            raise ApiError(404, "note_not_found", "silinmiş kayıt bulunamadı")
        p = json.loads(row["payload"])
        p["id"] = row["rid"]
        self._add(key, row["rid"], "create", p)
        return self._note(key, ref)

    def _note(self, key: str, ref: str) -> dict:
        if key == "sayfalar":
            n = self.vault.note(ref)
            if n is None:
                raise ApiError(404, "note_not_found", "sayfa bulunamadı")
            return note_json(n, editable=True)
        col = self.vault.collection(key)
        n = next((n for n in col.items if n.ref == ref), None)
        if n is None:
            raise ApiError(404, "note_not_found", "kayıt bulunamadı")
        return note_json(n, editable=True)


def schema_json(key: str) -> list[dict] | None:
    sch = kol.SCHEMAS.get(key)
    if sch is None:
        return None
    return [{"key": f.key, "label": f.label, "type": f.type, "options": list(f.options),
             "column": f.column} for f in sch.fields]


def note_source(n) -> str:
    """sayfa: Defter sayfası · koleksiyon: kayıt · vault: yazar notu · notion-aynasi: ayna."""
    if n.origin == "sayfa":
        return "sayfa"
    if n.rid:
        return "koleksiyon"
    return "vault" if n.origin == "vault" else "notion-aynasi"


def note_json(n, editable: bool) -> dict:
    src = note_source(n)
    out = {"ref": n.ref, "collection": n.collection, "title": n.title,
           "parent_path": n.parent_path, "fields": n.fields, "body_md": n.body_md,
           "source": src, "data": n.data if n.rid else None,
           "editable": bool(editable and (n.rid or getattr(n, "vpath", None))),
           "body_hash": body_hash(n.edit_body if getattr(n, "vpath", None) else n.body_md)}
    if src == "sayfa":
        out["page_key"] = "sayfalar"
    return out


# ---------------------------------------------------------------- eser yakalama

CAPTURE_PROMPT = """Osman Telegram'dan bir kitap, film ya da şiir adı gönderdi. Mesajı sınıflandır ve
YALNIZ tek bir JSON nesnesi döndür (açıklama, kod çiti yok).

Kurallar (Osman'ın listeleri):
- Diziler (dizi, mini dizi, sezon, bölüm) listeye girmez → "tur": "dizi".
- Kitap mı film mi güvenle anlaşılmıyorsa → "tur": "belirsiz" ve "soru": "kitap mı film mi?".
- Film: "izledim" → durum "İzlendi"; "izliyorum" ya da yalnız ad → "İzlenecek".
  Puan 10 üzerindendir; açıkça "5 üzerinden" denirse ikiyle çarp.
- Kitap: "okudum" → "Okundu"; "okuyorum" → "Okunuyor"; yalnız ad → "Planlandı".
- Film adını listedeki biçimde yaz: özgün (çoğunlukla İngilizce) ad. Kitapta Osman'ın yazdığı ad.
- Yıl, yönetmen, yazar, tür, özgün dil yalnız emin olduğunda; emin değilsen alanı hiç yazma, uydurma.
- Film türü şu listeden: {film_tur}. Mesajda yorum varsa "not" alanına Osman'ın sözleriyle aynen koy.
- Liste dışı bir şeyse (eser değil) → "tur": "yok".

Biçim:
{{"tur": "film|kitap|siir|dizi|belirsiz|yok", "baslik": "…", "yil": 2014, "durum": "…", "puan": 8,
  "yonetmen": "…", "turler": ["…"], "yazar": "…", "kitap_turu": "…", "dil": "…", "not": "…", "soru": "…"}}

Mesaj:
<<<
{text}
>>>"""


def _fold(s: str) -> str:
    from .vault import tr_fold
    import re as _re
    return _re.sub(r"[^\w]+", " ", tr_fold(kol.nfc(s or ""), loose=True)).strip()


def _parse_json(out: str) -> dict:
    s = (out or "").strip()
    a, b = s.find("{"), s.rfind("}")
    if a < 0 or b <= a:
        raise ApiError(502, "capture_unparsed", "motor JSON döndürmedi")
    try:
        return json.loads(s[a:b + 1])
    except ValueError as e:
        raise ApiError(502, "capture_unparsed", "motor JSON'u okunamadı") from e


def classify(text: str, llm) -> dict:
    """Mesajı motora sınıflandırtır; yazmaz. Döner: motorun ham tahmini (JSON)."""
    text = kol.nfc(text or "").strip()
    if not text:
        raise ApiError(422, "text_required", "metin boş")
    if llm is None:
        raise ApiError(503, "engine_unavailable", "eser yakalama için motor yok")
    return _parse_json(llm(CAPTURE_PROMPT.format(text=text, film_tur=", ".join(kol.FILM_TUR))))


def _resolve(g: dict) -> dict:
    """Tahmin → {"key", "title", "data", "note"} ya da {"action": "none"|"ask", …}."""
    tur = str(g.get("tur") or "").strip()
    if tur in ("dizi", "yok"):
        return {"action": "none", "reason": tur,
                "message": "Dizi listeye girmez; günlüğe yazılabilir." if tur == "dizi" else "Eser adı değil."}
    if tur == "belirsiz" or tur not in ("film", "kitap", "siir"):
        return {"action": "ask", "message": g.get("soru") or "Kitap mı film mi?"}
    key = {"film": "filmler", "kitap": "kitaplar", "siir": "siirler"}[tur]
    title = kol.nfc(str(g.get("baslik") or "")).strip()
    if not title:
        return {"action": "ask", "message": "Eserin adını anlayamadım."}
    if tur == "film":
        data = {"yil": g.get("yil"), "durum": g.get("durum") or "İzlenecek", "puan": g.get("puan"),
                "yonetmen": g.get("yonetmen"),
                "tur": [t for t in (g.get("turler") or []) if t in kol.FILM_TUR] or None}
    elif tur == "kitap":
        data = {"yazar": g.get("yazar"), "tur": g.get("kitap_turu"), "durum": g.get("durum") or "Planlandı",
                "dil": g.get("dil")}
    else:
        data = {"yazar": g.get("yazar"), "yil": g.get("yil")}
    data = {k: v for k, v in data.items() if v not in (None, "", [])}
    return {"key": key, "title": title, "data": data, "note": kol.nfc(str(g.get("not") or "")).strip()}


def plan(store: "CollectionStore", g: dict) -> dict:
    """Tahminin koleksiyonda ne yapacağı, yazmadan.

    Döner: `{"action": "create"|"update"|"unchanged", "collection", "title", "data", "note",
    "ref"?, "body"?}` ya da `_resolve`'un `none`/`ask` sonucu."""
    r = _resolve(g)
    if "action" in r:
        return r
    key, title, data, note = r["key"], r["title"], r["data"], r["note"]
    # Benzer kayıt: başlık (noktalama/Türkçe harf duyarsız) + varsa yıl.
    col = store.vault.collection(key)
    want = _fold(title)
    year = str(data.get("yil") or "")
    hits = [n for n in (col.items if col else []) if _fold(n.title) == want]
    if len(hits) > 1 and year:
        hits = [n for n in hits if str((n.data or {}).get("yil") or "") == year] or hits
    out = {"collection": key, "title": title, "data": data, "note": note}
    if hits:
        n = hits[0]
        cur = n.data or {}
        # Var olan kayıtta yalnız Osman'ın mesajının taşıdığı şeyler değişir: durum, puan, not.
        patch: dict = {}
        for k in ("durum", "puan"):
            if k in data and data[k] != cur.get(k):
                patch[k] = data[k]
        for k, v in data.items():          # boş alanları doldur, doluya dokunma
            if k not in ("durum", "puan") and not cur.get(k):
                patch[k] = v
        body = {"data": patch} if patch else {}
        if note and note not in (n.body_md or ""):
            body["body_md"] = ((n.body_md or "").rstrip() + "\n\n" + note).strip()
        return {**out, "action": "update" if body else "unchanged", "ref": n.ref, "title": n.title,
                "body": body}
    data = dict(data)
    if key == "filmler" and data.get("durum") == "İzlenecek":
        from datetime import date
        data["izleme_listesi_tarihi"] = date.today().isoformat()
    return {**out, "action": "create", "data": data}


def apply_guess(store: "CollectionStore", g: dict) -> dict:
    """Tahmini koleksiyona yazar (var olanı günceller, yoksa ekler)."""
    p = plan(store, g)
    act = p.get("action")
    if act in ("none", "ask"):
        return p
    key, title = p["collection"], p["title"]
    if act == "unchanged":
        return {"action": "unchanged", "collection": key, "ref": p["ref"], "title": title,
                "message": f"{title} zaten listede, değişiklik yok."}
    if act == "update":
        res = store.patch(key, p["ref"], p["body"])
        return {"action": "updated", "collection": key, "ref": p["ref"], "title": title,
                "fields": res["fields"], "message": f"{title} güncellendi."}
    note = p["note"]
    res = store.create(key, {"title": title, "data": p["data"], **({"body_md": note} if note else {})})
    return {"action": "created", "collection": key, "ref": res["ref"], "title": title,
            "fields": res["fields"], "message": f"{title} listeye eklendi."}


def capture(store: "CollectionStore", text: str, llm) -> dict:
    """Telegram eser mesajı → koleksiyon kaydı (var olanı günceller, yoksa ekler)."""
    return apply_guess(store, classify(text, llm))
