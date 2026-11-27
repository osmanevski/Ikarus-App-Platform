"""Mesajlardan günlük ↔ zaman çizelgesi eşlemesi (22 Kas, Osman: "mevzu çizelge-akış eşlemesi").

Mesajlardan yazılmış günlük maddelerinin kaynak mesaj saati, olay saati ve türü. Gün metnine
dokunmaz; uygulama maddeyi Akış'ta olay saatinin durağı altında gösterir. Toplu içe aktarılır
(Gemini işaretleme turu), tek seferde geri alınır (gün başına sil + yaz).
"""
from __future__ import annotations

import json
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field

from .db import Database

SCHEMA = """
CREATE TABLE IF NOT EXISTS mesaj_eslesme (
  day TEXT NOT NULL, madde INTEGER NOT NULL, metin TEXT NOT NULL, kaynak TEXT NOT NULL,
  tur TEXT NOT NULL, olay_saati TEXT, sohbet TEXT, PRIMARY KEY (day, madde))
"""


class MaddeIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    day: str = Field(pattern=r"^\d{4}-\d{2}-\d{2}$")
    madde: int = Field(ge=0, le=60)
    metin: str = Field(min_length=1, max_length=1000)
    kaynak: list[str] = Field(default_factory=list, max_length=5)
    tur: Literal["anlik", "sonradan", "genel"]
    olay_saati: str | None = Field(default=None, pattern=r"^\d{2}:\d{2}$")
    sohbet: str | None = Field(default=None, max_length=80)


class EslesmeIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    maddeler: list[MaddeIn] = Field(max_length=5000)


class MesajEslesme:
    def __init__(self, db: Database):
        self.db = db
        with db.write() as c:
            c.execute(SCHEMA)

    def yaz(self, body: EslesmeIn) -> dict:
        days = sorted({m.day for m in body.maddeler})
        with self.db.write() as c:
            for d in days:   # gün bütün olarak yenilenir: tekrar içe aktarma çoğaltmaz
                c.execute("DELETE FROM mesaj_eslesme WHERE day=?", (d,))
            c.executemany(
                "INSERT INTO mesaj_eslesme (day, madde, metin, kaynak, tur, olay_saati, sohbet) VALUES (?,?,?,?,?,?,?)",
                [(m.day, m.madde, m.metin, json.dumps(m.kaynak), m.tur, m.olay_saati, m.sohbet) for m in body.maddeler])
        return {"gun": len(days), "madde": len(body.maddeler)}

    def gun(self, day: str) -> list[dict]:
        with self.db.read() as c:
            rows = c.execute("SELECT * FROM mesaj_eslesme WHERE day=? ORDER BY madde", (day,)).fetchall()
        return [{"madde": r["madde"], "metin": r["metin"], "kaynak": json.loads(r["kaynak"]), "tur": r["tur"],
                 "olay_saati": r["olay_saati"], "sohbet": r["sohbet"]} for r in rows]

    def sil(self, days: list[str] | None = None) -> int:
        with self.db.write() as c:
            if days:
                return sum(c.execute("DELETE FROM mesaj_eslesme WHERE day=?", (d,)).rowcount for d in days)
            return c.execute("DELETE FROM mesaj_eslesme").rowcount
