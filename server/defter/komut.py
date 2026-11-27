"""Sesli/yazılı nottaki açık komutlar (Osman, 25 Kas 2026: "6 Kasım'a Ali'nin notu hatırlatıcı
ekle dedim, direkt eklesin").

Kayıtta Osman açıkça "hatırlatıcı ekle", "hatırlat", "takvime ekle" gibi bir iş söylüyorsa bu
iş kart beklemeden yapılır. Sunucu Apple Anımsatıcılar'a ve cihaz takvimine erişemez: işi
çıkarır, `komut_eylem` tablosunda bekletir; telefon uygulaması açılınca (ya da açıkken dakikada
bir) alır, EventKit'le yazar ve sonucu bildirir (`yapildi` / `hata`). Bir iş tek kez yapılır.

Akış eser önerisiyle aynı (eser_oneri.py): ucuz kelime süzgeci → tek model çağrısı → doğrulama
(eylem._clean) → tablo. Yalnız anımsatıcı ve takvim olayı; başka tür kendiliğinden yazılmaz.
"""
from __future__ import annotations

import hashlib
import json
import logging
import re
import uuid
from datetime import datetime, timedelta
from typing import Callable

from . import eylem
from . import koleksiyon as kol
from . import timeline as tl
from .db import Database, now_db
from .koleksiyon_store import _parse_json
from .service import ApiError, iso_db_out
from .vault import tr_fold

log = logging.getLogger("defter.komut")

SCHEMA = """
CREATE TABLE IF NOT EXISTS komut_eylem (
  id TEXT PRIMARY KEY, entry_id TEXT NOT NULL, day TEXT NOT NULL, anahtar TEXT NOT NULL,
  eylem TEXT NOT NULL, alinti TEXT, durum TEXT NOT NULL,
  created_at TEXT NOT NULL, resolved_at TEXT, sonuc TEXT,
  UNIQUE (entry_id, anahtar));
CREATE INDEX IF NOT EXISTS komut_eylem_durum ON komut_eylem(durum, created_at);
CREATE TABLE IF NOT EXISTS komut_tarama (
  entry_id TEXT PRIMARY KEY, sig TEXT NOT NULL, outcome TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0, at TEXT NOT NULL);
"""

# Katlanmış metinde (Türkçe harf duyarsız) açık iş sözcükleri.
CUE = re.compile(r"\b(hatirlat|animsat|takvim|ajanda|alarm)")
SETTLE = timedelta(seconds=20)
AUTO_DAYS = 2
PER_RUN = 5
MAX_ATTEMPTS = 3
MAX_TEXT = 6000
KINDS = {"reminder", "event"}
GUNLER = ["pazartesi", "salı", "çarşamba", "perşembe", "cuma", "cumartesi", "pazar"]

PROMPT = """Aşağıda Osman'ın kendi telefonuna bıraktığı bir not var (ses dökümü olabilir: adlar
yanlış duyulmuş, noktalama bozuk olabilir). Not, {zaman} (Europe/Istanbul) anında bırakıldı.

Osman bu notta AÇIKÇA bir hatırlatıcı/anımsatıcı ya da takvim etkinliği eklenmesini istiyor mu?
Yalnız emir kipindeki açık istekler sayılır ("… hatırlatıcı ekle", "… bana hatırlat",
"… takvime yaz/ekle"). Geçmişte olanı anlatma, başkasının isteği, "eklemem lazım" gibi niyet
cümleleri SAYILMAZ. Yoksa "eylemler": [].

YALNIZ tek bir JSON nesnesi döndür (açıklama, kod çiti yok):
{{"eylemler": [{{"kind": "reminder", "title": "…", "due": "YYYY-MM-DDTHH:MM", "alinti": "…"}},
              {{"kind": "event", "title": "…", "start": "YYYY-MM-DDTHH:MM", "end": "YYYY-MM-DDTHH:MM", "location": "…", "alinti": "…"}},
              {{"kind": "event", "title": "…", "start": "YYYY-MM-DD", "all_day": true, "alinti": "…"}}]}}

Kurallar:
- title kısa ve Osman'ın sözleriyle ("Ali'nin notu"). Döküm hatasını yalnız eminsen düzelt.
- Tarih notun bırakıldığı ana göre: "yarın", "cuma", "6 Kasım" gibi. Söylenen gün geçmişte
  kaldıysa bir sonraki o gün (yıl atla).
- Saat söylendiyse: hatırlatma isteği reminder (due), takvim isteği event (start).
- Saat söylenmediyse, hatırlatma da olsa takvim de olsa, o güne TÜM GÜN etkinliği yaz:
  kind "event", start yalnız tarih ("YYYY-MM-DD"), "all_day": true. Osman saatsiz işleri
  Anımsatıcılar'da değil takvimde görmek istiyor (26 Kas).
- Ne tarih ne saat söylendiyse: reminder, due yazma.
- end ve location yalnız söylendiyse.
- alinti: isteğin geçtiği kısa parça, aynen (en çok 160 karakter).

Not:
<<<
{text}
>>>"""

Llm = Callable[[str], str]


def cue(text: str) -> bool:
    return bool(CUE.search(tr_fold(kol.nfc(text or ""), loose=True)))


def _sig(text: str) -> str:
    return hashlib.sha1(kol.nfc(text).encode("utf-8")).hexdigest()


def _anahtar(a: dict) -> str:
    base = "|".join([a["kind"], tr_fold(a["title"], loose=True), a.get("due") or a.get("start") or ""])
    return hashlib.sha1(base.encode("utf-8")).hexdigest()[:16]


def eylemler(raw: dict) -> list[dict]:
    """Model çıktısından doğrulanmış anımsatıcı/olay listesi (en çok 5)."""
    out = []
    for x in (raw.get("eylemler") or [])[:5]:
        if not isinstance(x, dict) or x.get("kind") not in KINDS:
            continue
        a = eylem._clean(x)
        if a is None:
            continue
        ok = True
        if a.get("all_day"):
            # Tüm gün: yalnız tarih; saat geldiyse atılır, bitiş tutulmaz.
            a.pop("end", None)
            try:
                datetime.strptime(a["start"][:10], "%Y-%m-%d")
                a["start"] = a["start"][:10]
            except ValueError:
                ok = False
        for k in ("due", "start", "end"):
            if k in a and not (k == "start" and a.get("all_day")):
                try:
                    datetime.strptime(a[k][:16], "%Y-%m-%dT%H:%M")
                    a[k] = a[k][:16]
                except ValueError:
                    ok = False
        if ok:
            a["alinti"] = str(x.get("alinti") or "").strip()[:200]
            out.append(a)
    return out


class Komut:
    def __init__(self, db: Database, llm: Llm | None):
        self.db = db
        self.llm = llm
        c = db.connect()
        try:
            c.executescript(SCHEMA)
        finally:
            c.close()

    def _candidates(self, days: int, now: datetime) -> list:
        since = (tl.day_of(now) - timedelta(days=max(0, days - 1))).isoformat()
        with self.db.read() as c:
            rows = c.execute(
                "SELECT id, day, kind, text, transcript, status, created_at, updated_at FROM entries "
                "WHERE day >= ? AND deleted_at IS NULL ORDER BY created_at", (since,)).fetchall()
            seen = {r["entry_id"]: dict(r) for r in c.execute("SELECT * FROM komut_tarama")}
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
            c.execute("INSERT OR REPLACE INTO komut_tarama(entry_id, sig, outcome, attempts, at) VALUES (?,?,?,?,?)",
                      (eid, sig, outcome, attempts, now_db()))

    def scan(self, days: int = AUTO_DAYS, limit: int | None = PER_RUN, now: datetime | None = None) -> dict:
        now = now or datetime.now(tl.UTC)
        stats = {"checked": 0, "filtered": 0, "asked": 0, "made": [], "errors": 0, "deferred": 0}
        for r, text, s, prev in self._candidates(days, now):
            stats["checked"] += 1
            if not cue(text):
                stats["filtered"] += 1
                self._mark(r["id"], s, "suzgec", prev)
                continue
            if self.llm is None or (limit is not None and stats["asked"] >= limit):
                stats["deferred"] += 1
                continue
            stats["asked"] += 1
            try:
                made = self._detect(r, text)
            except Exception:  # noqa: BLE001
                log.exception("komut: %s", r["id"])
                stats["errors"] += 1
                self._mark(r["id"], s, "hata", prev)
                continue
            stats["made"] += made
            self._mark(r["id"], s, "eylem" if made else "yok", prev)
        return stats

    def _detect(self, r, text: str) -> list[str]:
        at = datetime.fromisoformat(r["created_at"])
        at = (at if at.tzinfo else at.replace(tzinfo=tl.UTC)).astimezone(tl.TZ)
        gun = GUNLER[at.weekday()]
        raw = _parse_json(self.llm(PROMPT.format(zaman=f"{at:%Y-%m-%d %H:%M}, {gun}", text=text[:MAX_TEXT])))
        made = []
        for a in eylemler(raw):
            alinti = a.pop("alinti", "")
            oid = str(uuid.uuid4())
            with self.db.write() as c:
                cur = c.execute(
                    "INSERT OR IGNORE INTO komut_eylem(id, entry_id, day, anahtar, eylem, alinti, durum, created_at)"
                    " VALUES (?,?,?,?,?,?, 'bekliyor', ?)",
                    (oid, r["id"], r["day"], _anahtar(a), json.dumps(a, ensure_ascii=False), alinti, now_db()))
                if cur.rowcount:
                    made.append(oid)
        return made

    # ------------------------------------------------------------ cihaz

    def _json(self, r) -> dict:
        return {"id": r["id"], "entry_id": r["entry_id"], "day": r["day"], "action": json.loads(r["eylem"]),
                "excerpt": r["alinti"] or None, "status": r["durum"], "created_at": iso_db_out(r["created_at"]),
                "resolved_at": iso_db_out(r["resolved_at"]), "result": r["sonuc"]}

    def list(self, durum: str = "bekliyor") -> dict:
        with self.db.read() as c:
            rows = c.execute("SELECT * FROM komut_eylem WHERE durum=? ORDER BY created_at LIMIT 50",
                             (durum,)).fetchall()
        return {"commands": [self._json(r) for r in rows]}

    def sonuc(self, oid: str, durum: str, metin: str | None) -> dict:
        if durum not in ("yapildi", "hata"):
            raise ApiError(422, "bad_status", "durum yapildi ya da hata olmalı")
        with self.db.write() as c:
            r = c.execute("SELECT * FROM komut_eylem WHERE id=?", (oid,)).fetchone()
            if r is None:
                raise ApiError(404, "command_not_found", "komut bulunamadı")
            if r["durum"] == "bekliyor":
                c.execute("UPDATE komut_eylem SET durum=?, resolved_at=?, sonuc=? WHERE id=?",
                          (durum, now_db(), (metin or "")[:500], oid))
            r = c.execute("SELECT * FROM komut_eylem WHERE id=?", (oid,)).fetchone()
        return self._json(r)
