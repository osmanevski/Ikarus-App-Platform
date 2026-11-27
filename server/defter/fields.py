"""Günün türetilmiş alanları: Özet, Kişiler, Yerler, Etiketler (Osman, 19 Kas 2026).

Önceden AGY her gece Notion'da dolduruyordu; günlük Defter'e geçince bu iş buraya geldi.
Kurallar AGY sözleşmesiyle aynı:
- Gövde Osman'ındır, dokunulmaz. Alanlar yalnız gövde + kayıt kartları + günün duraklarından çıkar.
- Özet tek cümle, metinde geçmeyen hiçbir şey içermez.
- Kişi/yer/etiket önce mevcut sözlükten seçilir (aynı kişi iki yazımla çoğalmasın).

Ne zaman: bir günün metni değişip 15 dakika durulduktan sonra (yazarken her tuşta model
çağrılmaz). Değişmemiş gün yeniden doldurulmaz (`fields_sig`). Tur başına en çok 6 gün.
"""
from __future__ import annotations

import hashlib
import json
import logging
import re
from datetime import datetime, timedelta
from typing import Callable

from . import timeline as tl
from .db import Database, now_db
from .service import ApiError, parse_day

log = logging.getLogger("defter.fields")

SETTLE = timedelta(minutes=15)
PER_RUN = 6
VOCAB = {"kisiler": 400, "yerler": 300, "etiketler": 150}
MAX_TEXT = 40_000

Llm = Callable[[str], str]


def _ensure_columns(db: Database) -> None:
    c = db.connect()
    try:
        cols = {r["name"] for r in c.execute("PRAGMA table_info(journal_days)")}
        for name in ("fields_sig", "fields_at"):
            if name not in cols:
                c.execute(f"ALTER TABLE journal_days ADD COLUMN {name} TEXT")
        c.commit()
    finally:
        c.close()


class FieldFiller:
    def __init__(self, db: Database, svc, llm: Llm | None):
        self.db = db
        self.svc = svc          # durak adları için (service.Defter)
        self.llm = llm
        _ensure_columns(db)

    # ------------------------------------------------------------ gün metni

    def _material(self, day: str) -> tuple[str, list[str], str | None]:
        """(model metni, durak adları, son değişiklik zamanı)."""
        with self.db.read() as c:
            r = c.execute("SELECT body_md, updated_at FROM journal_days WHERE day=? AND deleted_at IS NULL",
                          (day,)).fetchone()
            es = c.execute("SELECT created_at, kind, text, transcript, updated_at FROM entries "
                           "WHERE day=? AND deleted_at IS NULL ORDER BY created_at", (day,)).fetchall()
        parts, stamps = [], []
        if r and r["body_md"].strip():
            parts.append("## Osman'ın yazdığı\n" + r["body_md"].strip())
            stamps.append(r["updated_at"])
        lines = []
        for e in es:
            t = (e["text"] or e["transcript"] or "").strip()
            if t:
                hm = datetime.fromisoformat(e["created_at"]).astimezone(tl.TZ).strftime("%H:%M")
                lines.append(f"- {hm} ({'ses' if e['kind'] == 'voice' else 'not'}): {t}")
            stamps.append(e["updated_at"])
        if lines:
            parts.append("## Gün içindeki kayıtlar\n" + "\n".join(lines))
        places: list[str] = []
        try:
            places = [n for n in tl.day_place_names(self.svc.timeline(parse_day(day)))]
        except Exception:  # noqa: BLE001 — çizelge yoksa alanlar yine dolar
            places = []
        text = "\n\n".join(parts)[:MAX_TEXT]
        return text, places, max(stamps) if stamps else None

    @staticmethod
    def sig(text: str, places: list[str]) -> str:
        return hashlib.sha1(json.dumps([text, places], ensure_ascii=False).encode()).hexdigest()

    def vocabulary(self) -> dict[str, list[str]]:
        counts: dict[str, dict[str, int]] = {k: {} for k in VOCAB}
        with self.db.read() as c:
            for r in c.execute("SELECT kisiler, yerler, etiketler FROM journal_days WHERE deleted_at IS NULL"):
                for k in VOCAB:
                    for v in json.loads(r[k] or "[]"):
                        counts[k][v] = counts[k].get(v, 0) + 1
        return {k: [v for v, _ in sorted(counts[k].items(), key=lambda kv: -kv[1])][:VOCAB[k]] for k in VOCAB}

    # ------------------------------------------------------------ model

    @staticmethod
    def prompt(day: str, text: str, places: list[str], vocab: dict[str, list[str]]) -> str:
        return "\n".join([
            "Osman'ın bir günlük sayfasının türetilmiş alanlarını çıkar. Yalnız aşağıdaki metne dayan;",
            "metinde geçmeyen hiçbir şeyi ekleme, yorumlama, tahmin etme.",
            "",
            "Kurallar:",
            "- ozet: Türkçe TEK cümle, üçüncü tekil kişiyle (\"…gitti\", \"…konuştu\"). Metin yoksa boş.",
            "- kisiler: metinde adı geçen kişiler (Osman'ın kendisi hariç). Aynı kişi aşağıdaki mevcut",
            "  listede varsa o yazımı aynen kullan.",
            "- yerler: metinde geçen yerler ve günün durakları. Mevcut listedeki yazımı tercih et.",
            "- etiketler: günün konuları, 1–4 kısa etiket, küçük harf; mümkünse mevcut etiketlerden.",
            "- Yalnız şu biçimde JSON döndür, başka hiçbir şey yazma:",
            '  {"ozet": "...", "kisiler": [], "yerler": [], "etiketler": []}',
            "",
            f"# Gün: {day}",
            "Günün durakları (konumdan): " + (", ".join(places) if places else "yok"),
            "",
            text or "(metin yok)",
            "",
            "# Mevcut sözlük (tercih et, zorunlu değil)",
            "Kişiler: " + ", ".join(vocab["kisiler"]),
            "Yerler: " + ", ".join(vocab["yerler"]),
            "Etiketler: " + ", ".join(vocab["etiketler"]),
        ])

    @staticmethod
    def parse(out: str) -> dict:
        m = re.search(r"\{.*\}", out or "", re.S)
        if not m:
            raise ValueError("JSON yok")
        d = json.loads(m.group(0))

        def clean(xs) -> list[str]:
            seen, res = set(), []
            for x in xs if isinstance(xs, list) else []:
                s = str(x).strip()
                if s and s.casefold() not in seen and s.casefold() != "osman":
                    seen.add(s.casefold())
                    res.append(s[:60])
            return res[:20]

        ozet = str(d.get("ozet") or "").strip().replace("\n", " ")[:400]
        return {"ozet": ozet, "kisiler": clean(d.get("kisiler")), "yerler": clean(d.get("yerler")),
                "etiketler": [e.lower() for e in clean(d.get("etiketler"))][:6]}

    # ------------------------------------------------------------ doldurma

    def fill(self, day_s: str) -> dict:
        day = parse_day(day_s).isoformat()
        if self.llm is None:
            raise ApiError(503, "no_engine", "alan doldurmak için model motoru yok")
        text, places, _ = self._material(day)
        s = self.sig(text, places)
        if not text.strip():
            fields = {"ozet": "", "kisiler": [], "yerler": places, "etiketler": []}
        else:
            fields = self.parse(self.llm(self.prompt(day, text, places, self.vocabulary())))
            for p in places:   # durak adları her zaman yerlerde
                if p.casefold() not in {y.casefold() for y in fields["yerler"]}:
                    fields["yerler"].append(p)
        now = now_db()
        with self.db.write() as c:
            if c.execute("SELECT 1 FROM journal_days WHERE day=?", (day,)).fetchone() is None:
                c.execute("INSERT INTO journal_days(day, body_md, origin, version, edited, created_at, updated_at)"
                          " VALUES (?, '', 'defter', 1, 0, ?, ?)", (day, now, now))
            c.execute("UPDATE journal_days SET ozet=?, kisiler=?, yerler=?, etiketler=?, fields_sig=?, fields_at=?"
                      " WHERE day=?",
                      (fields["ozet"], *[json.dumps(fields[k], ensure_ascii=False) for k in ("kisiler", "yerler", "etiketler")],
                       s, now, day))
        return {"day": day, **fields}

    def pending(self, now: datetime | None = None) -> list[str]:
        """Doldurulması gereken günler: Defter'de değişmiş (yazı ya da kart), son değişiklik
        durulmuş, imzası alanların imzasından farklı."""
        now = now or datetime.now(tl.UTC)
        with self.db.read() as c:
            days = {r["day"] for r in c.execute(
                "SELECT day FROM journal_days WHERE edited=1 AND deleted_at IS NULL")}
            days |= {r["day"] for r in c.execute("SELECT DISTINCT day FROM entries WHERE deleted_at IS NULL")}
            sigs = {r["day"]: r["fields_sig"] for r in c.execute("SELECT day, fields_sig FROM journal_days")}
        out = []
        for day in sorted(days, reverse=True):
            text, places, last = self._material(day)
            if not text.strip() and not places:
                continue
            if last and datetime.fromisoformat(last) > now - SETTLE:
                continue
            if sigs.get(day) != self.sig(text, places):
                out.append(day)
        return out

    def run_once(self, now: datetime | None = None) -> list[str]:
        done = []
        if self.llm is None:
            return done
        for day in self.pending(now)[:PER_RUN]:
            try:
                self.fill(day)
                done.append(day)
            except Exception:  # noqa: BLE001 — bir gün başarısızsa diğerleri sürsün
                log.exception("alan doldurma: %s", day)
        return done
