"""Günlük kayıtlarından eser önerisi: "Filmlere ekleyeyim mi?" (Osman, 20 Kas 2026).

Sesli/yazılı kayıt yalnız günlüğe gider. 19 Kas'ta "Dehet Bey izledim. Kötüydü. … Hani dört."
dedi ve Filmler'e hiç ulaşmadı. Kalıcı çözüm: kayıt izlenen bir filmden söz ediyorsa uygulama
**sorar**; Osman "Ekle" demeden koleksiyona hiçbir şey yazılmaz.

Akış:
1. Ucuz ön süzgeç (kelime): "izledim", "seyrettik", "film", "sinema" … geçmeyen kayıt modele
   hiç gitmez.
2. Süzgeçten geçen kayıt için tek model çağrısı: hangi filmleri izlediğini söylüyor, puan, not.
   Sonuç `koleksiyon_store.plan` ile yazmadan değerlendirilir (yeni mi, var olanı mı günceller,
   zaten aynı mı). Değişiklik getirmeyen öneri hiç oluşmaz.
3. Öneri `eser_oneri` tablosunda bekler. "Ekle" → `apply_guess` (Hermes'in `capture`'ıyla aynı
   yazma yolu, Osman'ın gördüğü tahminle); "Yoksay" → kalıcı olarak yoksayıldı.

Kayıt metni değişirse (döküm düzeltmesi) yeniden taranır; aynı kayıtta aynı eser için ikinci
öneri açılmaz, yoksayılan yoksayılı kalır.
"""
from __future__ import annotations

import hashlib
import json
import logging
import re
import uuid
from datetime import datetime, timedelta
from typing import Callable

from . import koleksiyon as kol
from . import timeline as tl
from .db import Database, now_db
from .koleksiyon_store import CollectionStore, _fold, _parse_json, apply_guess, plan
from .service import ApiError, iso_db_out
from .vault import tr_fold

log = logging.getLogger("defter.eser")

SCHEMA = """
CREATE TABLE IF NOT EXISTS eser_oneri (
  id TEXT PRIMARY KEY, entry_id TEXT NOT NULL, day TEXT NOT NULL,
  collection TEXT NOT NULL, title TEXT NOT NULL, title_fold TEXT NOT NULL,
  guess TEXT NOT NULL, excerpt TEXT, status TEXT NOT NULL,
  created_at TEXT NOT NULL, resolved_at TEXT, result TEXT,
  UNIQUE (entry_id, collection, title_fold));
CREATE INDEX IF NOT EXISTS eser_oneri_status ON eser_oneri(status, created_at);
CREATE TABLE IF NOT EXISTS eser_tarama (
  entry_id TEXT PRIMARY KEY, sig TEXT NOT NULL, outcome TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0, at TEXT NOT NULL);
"""

# Ön süzgeç: katlanmış (Türkçe harf duyarsız, i/ı ayrımsız) metinde kelime başı.
CUE = re.compile(r"\b(izled|izlemis|izliyordu|seyrett|seyretmis|film|sinema)")
SETTLE = timedelta(minutes=2)       # döküm/yazı yeni geldiyse biraz bekle
AUTO_DAYS = 3                       # arka plan turu son 3 günün kayıtlarına bakar
PER_RUN = 5                         # tur başına en çok model çağrısı
MAX_ATTEMPTS = 3                    # motor hatasında yeniden deneme sınırı
MAX_TEXT = 6000

LABEL = {"filmler": "Filmler", "kitaplar": "Kitaplar", "siirler": "Şiirler"}
ASK_ADD = {"filmler": "Filmlere ekleyeyim mi?", "kitaplar": "Kitaplara ekleyeyim mi?",
           "siirler": "Şiirlere ekleyeyim mi?"}
ASK_UPDATE = {"filmler": "Filmlerdeki kaydı güncelleyeyim mi?", "kitaplar": "Kitaplardaki kaydı güncelleyeyim mi?",
              "siirler": "Şiirlerdeki kaydı güncelleyeyim mi?"}

PROMPT = """Aşağıda Osman'ın günlüğünden bir kayıt var (ses dökümü olabilir: adlar yanlış
duyulmuş, noktalama bozuk olabilir). Osman'ın bu kayıtta İZLEDİĞİNİ söylediği filmleri çıkar.
YALNIZ tek bir JSON nesnesi döndür (açıklama, kod çiti yok).

Kurallar:
- Yalnız Osman'ın (ya da birlikte) izlediği filmler. Diziler, izlemek istediği, başkasının
  izlediği, yalnız adı geçen filmler girmez. Film yoksa "eserler": [].
- Döküm hatalıysa adı bildiğin filme düzelt ("Dehet Bey" → "Dehşet Bey"); emin değilsen
  duyduğun gibi bırak. Adı listedeki biçimde yaz: özgün ad (yerli filmde Türkçe ad).
- puan: Osman açıkça puan verdiyse, 10 üzerinden sayı ("dört" → 4). "5 üzerinden" derse
  ikiyle çarp. Puan vermediyse alanı yazma.
- not: Osman'ın film hakkındaki yorumu, kendi sözleriyle kısa ve aynen ("Kötüydü."). Yoksa yazma.
- alinti: kayıttan filmin geçtiği kısa parça, Osman'ın sözleri aynen (en çok 160 karakter).
- Yıl, yönetmen, tür yalnız emin olduğunda; emin değilsen alanı hiç yazma, uydurma.
- Film türü şu listeden: {film_tur}.

Biçim:
{{"eserler": [{{"baslik": "…", "yil": 2014, "puan": 4, "yonetmen": "…", "turler": ["…"],
  "not": "…", "alinti": "…"}}]}}

Kayıt:
<<<
{text}
>>>"""

Llm = Callable[[str], str]


def cue(text: str) -> bool:
    return bool(CUE.search(tr_fold(kol.nfc(text or ""), loose=True)))


def _sig(text: str) -> str:
    return hashlib.sha1(kol.nfc(text).encode("utf-8")).hexdigest()


def _excerpt(text: str, quote: str | None) -> str:
    """Kartta gösterilecek parça: modelin alıntısı metinde gerçekten geçiyorsa o, yoksa
    süzgecin yakaladığı yerin çevresi."""
    t = " ".join(kol.nfc(text).split())
    q = " ".join(kol.nfc(quote or "").split())
    ft = tr_fold(t, loose=True)
    if q and tr_fold(q, loose=True) in ft:
        return q[:200]
    m = CUE.search(ft)
    if not m:
        return t[:160]
    a = max(0, m.start() - 60)
    b = min(len(t), m.end() + 100)
    return ("…" if a else "") + t[a:b].strip() + ("…" if b < len(t) else "")


class EserOneri:
    def __init__(self, db: Database, store: CollectionStore, llm: Llm | None):
        self.db = db
        self.store = store
        self.llm = llm
        c = db.connect()
        try:
            c.executescript(SCHEMA)
        finally:
            c.close()

    # ------------------------------------------------------------ tarama

    def _candidates(self, days: int, now: datetime) -> list:
        since = (tl.day_of(now) - timedelta(days=max(0, days - 1))).isoformat()
        with self.db.read() as c:
            rows = c.execute(
                "SELECT id, day, kind, text, transcript, status, updated_at FROM entries "
                "WHERE day >= ? AND deleted_at IS NULL ORDER BY created_at", (since,)).fetchall()
            seen = {r["entry_id"]: dict(r) for r in c.execute("SELECT * FROM eser_tarama")}
        out = []
        for r in rows:
            text = (r["text"] if r["kind"] == "text" else r["transcript"]) or ""
            if not text.strip() or (r["kind"] == "voice" and r["status"] != "done"):
                continue
            if datetime.fromisoformat(r["updated_at"]) > now - SETTLE:
                continue
            s = _sig(text)
            prev = seen.get(r["id"])
            if prev and prev["sig"] == s and (prev["outcome"] != "hata" or prev["attempts"] >= MAX_ATTEMPTS):
                continue
            out.append((r, text, s, prev))
        return out

    def _mark(self, eid: str, sig: str, outcome: str, prev: dict | None) -> None:
        attempts = (prev["attempts"] + 1 if prev and prev["sig"] == sig else 1) if outcome == "hata" else 0
        with self.db.write() as c:
            c.execute("INSERT OR REPLACE INTO eser_tarama(entry_id, sig, outcome, attempts, at) VALUES (?,?,?,?,?)",
                      (eid, sig, outcome, attempts, now_db()))

    def scan(self, days: int = AUTO_DAYS, limit: int | None = PER_RUN,
             now: datetime | None = None) -> dict:
        """Son `days` günün taranmamış ya da metni değişmiş kayıtlarını tarar.
        Döner: sayılar + açılan önerilerin kimlikleri."""
        now = now or datetime.now(tl.UTC)
        stats = {"checked": 0, "filtered": 0, "asked": 0, "suggested": [], "errors": 0, "deferred": 0}
        for r, text, s, prev in self._candidates(days, now):
            stats["checked"] += 1
            if not cue(text):
                stats["filtered"] += 1
                self._mark(r["id"], s, "suzgec", prev)
                continue
            if self.llm is None:
                stats["deferred"] += 1      # motor yok: işaretleme, motor gelince taranır
                continue
            if limit is not None and stats["asked"] >= limit:
                stats["deferred"] += 1
                continue
            stats["asked"] += 1
            try:
                ids = self._detect(r, text)
            except Exception:  # noqa: BLE001 — bir kayıt başarısızsa diğerleri sürsün
                log.exception("eser önerisi: %s", r["id"])
                stats["errors"] += 1
                self._mark(r["id"], s, "hata", prev)
                continue
            stats["suggested"] += ids
            self._mark(r["id"], s, "oneri" if ids else "yok", prev)
        return stats

    def _detect(self, r, text: str) -> list[str]:
        g = _parse_json(self.llm(PROMPT.format(text=text[:MAX_TEXT], film_tur=", ".join(kol.FILM_TUR))))
        made = []
        for e in (g.get("eserler") or [])[:5]:
            if not isinstance(e, dict) or not str(e.get("baslik") or "").strip():
                continue
            guess = {"tur": "film", "baslik": e.get("baslik"), "durum": "İzlendi",
                     **{k: e[k] for k in ("yil", "puan", "yonetmen", "turler", "not") if e.get(k) not in (None, "", [])}}
            try:
                p = plan(self.store, guess)
            except ApiError:
                continue
            if p.get("action") not in ("create", "update"):
                continue                     # zaten listede, aynı: sormaya gerek yok
            fold = _fold(p["title"])
            with self.db.write() as c:
                # Aynı eser için bekleyen bir öneri varsa (başka kayıttan) ikincisi açılmaz.
                if c.execute("SELECT 1 FROM eser_oneri WHERE status='pending' AND collection=? AND title_fold=?",
                             (p["collection"], fold)).fetchone():
                    continue
                oid = str(uuid.uuid4())
                cur = c.execute(
                    "INSERT OR IGNORE INTO eser_oneri(id, entry_id, day, collection, title, title_fold, guess,"
                    " excerpt, status, created_at) VALUES (?,?,?,?,?,?,?,?, 'pending', ?)",
                    (oid, r["id"], r["day"], p["collection"], p["title"], fold,
                     json.dumps(guess, ensure_ascii=False), _excerpt(text, e.get("alinti")), now_db()))
                if cur.rowcount:
                    made.append(oid)
        return made

    # ------------------------------------------------------------ okuma

    def _row(self, oid: str):
        with self.db.read() as c:
            r = c.execute("SELECT * FROM eser_oneri WHERE id=?", (oid,)).fetchone()
        if r is None:
            raise ApiError(404, "suggestion_not_found", "öneri bulunamadı")
        return r

    def _json(self, r) -> dict:
        guess = json.loads(r["guess"])
        out = {"id": r["id"], "entry_id": r["entry_id"], "day": r["day"], "collection": r["collection"],
               "collection_label": LABEL.get(r["collection"], r["collection"]), "title": r["title"],
               "excerpt": r["excerpt"], "status": r["status"], "created_at": iso_db_out(r["created_at"]),
               "resolved_at": iso_db_out(r["resolved_at"]),
               "result": json.loads(r["result"]) if r["result"] else None}
        if r["status"] == "pending":
            # Plan her okumada yeniden: Osman bu arada eklediyse kart "güncelle"ye döner ya da düşer.
            try:
                p = plan(self.store, guess)
            except ApiError:
                p = {"action": "create", "data": {}, "note": ""}
            act = p.get("action")
            sch = kol.SCHEMAS.get(r["collection"])
            fields = {}
            if sch:
                shown = p.get("body", {}).get("data") if act == "update" else p.get("data")
                for f in sch.fields:
                    if f.key in ("izleme_listesi_tarihi", "platform_kontrolu"):
                        continue
                    v = (shown or {}).get(f.key)
                    if v not in (None, "", []):
                        fields[f.label] = kol.display(f, v)
            short = {"Puanım (10)": "Puan {}"}
            summary = " · ".join(short.get(k, "{}").format(v) for k, v in fields.items())
            out.update({"action": act, "fields": fields, "summary": summary or None, "note": p.get("note") or None,
                        "question": (ASK_ADD if act == "create" else ASK_UPDATE).get(r["collection"], "Ekleyeyim mi?")})
            if act == "update" and p.get("ref"):
                out["ref"] = p["ref"]
        return out

    def list(self, status: str = "pending") -> dict:
        with self.db.read() as c:
            rows = c.execute("SELECT * FROM eser_oneri WHERE status=? ORDER BY created_at DESC LIMIT 50",
                             (status,)).fetchall()
        items = [self._json(r) for r in rows]
        if status == "pending":
            items = [i for i in items if i.get("action") in ("create", "update")]
        return {"suggestions": items}

    # ------------------------------------------------------------ karar

    def _resolve(self, oid: str, status: str, result: dict | None) -> None:
        with self.db.write() as c:
            c.execute("UPDATE eser_oneri SET status=?, resolved_at=?, result=? WHERE id=? AND status='pending'",
                      (status, now_db(), json.dumps(result, ensure_ascii=False) if result else None, oid))

    def accept(self, oid: str) -> dict:
        r = self._row(oid)
        if r["status"] == "accepted":
            return self._json(r)            # iki kez dokunma zararsız
        if r["status"] != "pending":
            raise ApiError(409, "suggestion_resolved", "öneri yoksayılmış")
        res = apply_guess(self.store, json.loads(r["guess"]))
        self._resolve(oid, "accepted", res)
        return self._json(self._row(oid))

    def dismiss(self, oid: str) -> dict:
        r = self._row(oid)
        if r["status"] == "accepted":
            raise ApiError(409, "suggestion_resolved", "öneri zaten eklendi")
        self._resolve(oid, "dismissed", None)
        return self._json(self._row(oid))
