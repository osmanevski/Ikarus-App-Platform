"""Harcamalar (22 Kas, Osman: "nerede neye ne kadar para verdiğimi akışlara dahil edebilir miyiz").

Kaynaklar: Axess ekstreleri (saat yok) ve Akbank harcama postaları (saatli; Gmail "Akbank" etiketi).
İşyeri adı ham hâliyle gelir ("ORNEK GIDA"); `isyeri` tablosu onu bilinen ada çevirir
("Örnek Fırın"). Veri yalnız bu sunucuda; dış modele gitmez. Gün 05:00'te başlar.
"""
from __future__ import annotations

import hashlib
from datetime import date, timedelta

from pydantic import BaseModel, ConfigDict, Field

from .db import Database

SCHEMA = [
    """CREATE TABLE IF NOT EXISTS harcamalar (
      id TEXT PRIMARY KEY, day TEXT NOT NULL, tarih TEXT NOT NULL, saat TEXT, isyeri_ham TEXT NOT NULL,
      tutar REAL NOT NULL, para TEXT NOT NULL DEFAULT 'TRY', taksit INTEGER, kaynak TEXT NOT NULL)""",
    "CREATE INDEX IF NOT EXISTS harcamalar_day ON harcamalar(day)",
    """CREATE TABLE IF NOT EXISTS isyeri (
      ham TEXT PRIMARY KEY, ad TEXT NOT NULL, kategori TEXT, grup TEXT)""",
]
# İşyerinin konumu (Apple Haritalar araması, Mac'te): harcama o gün yakınındaki durağa oturur.
EKLER = ["ALTER TABLE isyeri ADD COLUMN lat REAL", "ALTER TABLE isyeri ADD COLUMN lon REAL"]


class HarcamaIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    tarih: date
    saat: str | None = Field(default=None, pattern=r"^\d{2}:\d{2}$")
    isyeri: str = Field(min_length=1, max_length=120)
    tutar: float
    para: str = Field(default="TRY", max_length=3)
    taksit: int | None = Field(default=None, ge=1, le=60)
    kaynak: str = Field(pattern=r"^(ekstre|posta)$")
    # Akbank postasının Gmail kimliği: aynı posta iki kez çekilse de tek satır.
    posta_id: str | None = Field(default=None, pattern=r"^[0-9a-f]{8,32}$")


# Akbank harcama postasında işyeri yok; yalnız kart, tutar ve saat. Ekstre gelince o satıra saat olur.
POSTA_ISYERI = "KART HARCAMASI"


class IsyeriIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    ham: str = Field(min_length=1, max_length=120)
    ad: str = Field(min_length=1, max_length=120)
    kategori: str | None = Field(default=None, max_length=80)
    grup: str | None = Field(default=None, max_length=60)
    lat: float | None = Field(default=None, ge=-90, le=90)
    lon: float | None = Field(default=None, ge=-180, le=180)


class HarcamaYukle(BaseModel):
    model_config = ConfigDict(extra="forbid")
    harcamalar: list[HarcamaIn] = Field(default_factory=list, max_length=20000)
    isyerleri: list[IsyeriIn] = Field(default_factory=list, max_length=5000)


def gun(tarih: date, saat: str | None) -> str:
    """Saatli harcama 00:00–04:59 ise önceki güne düşer; saatsiz harcama kendi tarihinde kalır."""
    if saat and int(saat[:2]) < 5:
        return (tarih - timedelta(days=1)).isoformat()
    return tarih.isoformat()


def kimlik(h: HarcamaIn, sira: int = 0) -> str:
    if h.posta_id:
        return "p-" + h.posta_id
    """Aynı işlem iki kez yüklense de tek satır: tarih + işyeri + tutar (+ saat varsa). Aynı gün aynı
    yerde aynı tutarda iki ayrı harcama (iki kahve) gerçekten ikidir: yükleme içindeki sırası ayırır."""
    raw = f"{h.tarih}|{h.isyeri.strip().upper()}|{h.tutar:.2f}|{h.saat or ''}|{h.taksit or ''}|{sira}"
    return hashlib.sha1(raw.encode()).hexdigest()[:16]


class Harcamalar:
    def __init__(self, db: Database):
        self.db = db
        with db.write() as c:
            for s in SCHEMA:
                c.execute(s)
            var = {r[1] for r in c.execute("PRAGMA table_info(isyeri)")}
            for s in EKLER:
                if s.split()[-2] not in var:
                    c.execute(s)
            # Saati ekstre satırına geçmiş postanın kimliği: aynı posta yeniden çekilirse eklenmez.
            if "posta" not in {r[1] for r in c.execute("PRAGMA table_info(harcamalar)")}:
                c.execute("ALTER TABLE harcamalar ADD COLUMN posta TEXT")

    def yukle(self, body: HarcamaYukle) -> dict:
        with self.db.write() as c:
            c.executemany("INSERT INTO isyeri (ham, ad, kategori, grup, lat, lon) VALUES (?,?,?,?,?,?) "
                          "ON CONFLICT(ham) DO UPDATE SET ad=excluded.ad, kategori=COALESCE(excluded.kategori, kategori), "
                          "grup=COALESCE(excluded.grup, grup), lat=COALESCE(excluded.lat, lat), lon=COALESCE(excluded.lon, lon)",
                          [(i.ham.strip().upper(), i.ad, i.kategori, i.grup, i.lat, i.lon) for i in body.isyerleri])
            n = 0
            say: dict[str, int] = {}
            for h in body.harcamalar:
                taban = kimlik(h)
                if h.posta_id and c.execute("SELECT 1 FROM harcamalar WHERE posta=?", (taban,)).fetchone():
                    continue
                sira = say.get(taban, 0); say[taban] = sira + 1
                n += c.execute(
                    "INSERT OR IGNORE INTO harcamalar (id, day, tarih, saat, isyeri_ham, tutar, para, taksit, kaynak) "
                    "VALUES (?,?,?,?,?,?,?,?,?)",
                    (kimlik(h, sira), gun(h.tarih, h.saat), h.tarih.isoformat(), h.saat, h.isyeri.strip().upper(),
                     h.tutar, h.para, h.taksit, h.kaynak)).rowcount
            eslesen = self._birlestir(c)
        return {"eklenen": n, "isyeri": len(body.isyerleri), "saat_eslesen": eslesen}

    @staticmethod
    def _birlestir(c) -> int:
        """Postanın saati, aynı tarihte aynı tutarlı saatsiz ekstre satırına geçer; posta satırı kalkar.
        Hangisi önce gelirse gelsin (posta bugün, ekstre ay sonunda) her yüklemede yeniden denenir."""
        n = 0
        postalar = c.execute("SELECT id, tarih, saat, tutar, para FROM harcamalar WHERE isyeri_ham=? AND saat IS NOT NULL "
                             "ORDER BY tarih, saat", (POSTA_ISYERI,)).fetchall()
        for p in postalar:
            e = c.execute("SELECT id FROM harcamalar WHERE kaynak='ekstre' AND saat IS NULL AND tarih=? AND para=? "
                          "AND abs(tutar - ?) < 0.005 ORDER BY id LIMIT 1", (p["tarih"], p["para"], p["tutar"])).fetchone()
            if e is None:
                continue
            c.execute("UPDATE harcamalar SET saat=?, day=?, posta=? WHERE id=?",
                      (p["saat"], gun(date.fromisoformat(p["tarih"]), p["saat"]), p["id"], e["id"]))
            c.execute("DELETE FROM harcamalar WHERE id=?", (p["id"],))
            n += 1
        return n

    def gun(self, day: str) -> list[dict]:
        with self.db.read() as c:
            rows = c.execute(
                "SELECT h.*, i.ad, i.kategori, i.grup, i.lat, i.lon FROM harcamalar h LEFT JOIN isyeri i ON i.ham = h.isyeri_ham "
                "WHERE h.day=? ORDER BY COALESCE(h.saat, '99:99'), h.tutar DESC", (day,)).fetchall()
        return [{"id": r["id"], "saat": r["saat"],
                 "ad": r["ad"] or ("Kart harcaması" if r["isyeri_ham"] == POSTA_ISYERI else r["isyeri_ham"].title()), "kategori": r["kategori"],
                 "grup": r["grup"], "lat": r["lat"], "lon": r["lon"], "tutar": r["tutar"], "para": r["para"], "taksit": r["taksit"], "kaynak": r["kaynak"]}
                for r in rows]

    def sil(self, kaynak: str | None = None) -> int:
        with self.db.write() as c:
            if kaynak:
                return c.execute("DELETE FROM harcamalar WHERE kaynak=?", (kaynak,)).rowcount
            return c.execute("DELETE FROM harcamalar").rowcount
