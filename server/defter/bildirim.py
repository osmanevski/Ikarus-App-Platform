"""Bildirimler (21 Kas, Osman: "Telegram'dan gelenler hücre hücre belirsin").

Durum deposu, mesaj akışı değil: aynı `anahtar` aynı kartı günceller; `cozuldu` kartı kapatır;
Osman'ın eylemi (Tamam, Kullanıyorum) kaydedilir ve üretici onu çeker.
Sözleşme: docs/Bildirim-Sozlesmesi.md
"""
from __future__ import annotations

import json
from datetime import datetime
from typing import Literal

from pydantic import AwareDatetime, BaseModel, ConfigDict, Field

from .db import Database, now_db, ts_db
from .service import ApiError

SCHEMA = """
CREATE TABLE IF NOT EXISTS bildirimler (
  anahtar TEXT PRIMARY KEY, kaynak TEXT NOT NULL, tur TEXT NOT NULL, durum TEXT NOT NULL,
  seviye TEXT NOT NULL, baslik TEXT NOT NULL, yapilacak TEXT, metin TEXT, baglanti TEXT,
  eylemler TEXT, ilk TEXT NOT NULL, son TEXT NOT NULL, sayac INTEGER NOT NULL DEFAULT 1,
  cozuldu TEXT, eylem TEXT, eylem_zamani TEXT);
CREATE INDEX IF NOT EXISTS bildirimler_son ON bildirimler(son);
CREATE INDEX IF NOT EXISTS bildirimler_eylem ON bildirimler(kaynak, eylem_zamani);
"""

Tur = Literal["yapilacak", "sistem", "ozet", "tarama", "hermes"]


class Eylem(BaseModel):
    model_config = ConfigDict(extra="forbid")
    id: str = Field(pattern=r"^[a-z0-9_-]{1,32}$")
    etiket: str = Field(min_length=1, max_length=30)


class BildirimIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    anahtar: str = Field(min_length=3, max_length=120, pattern=r"^[^\s/]+$")
    kaynak: str = Field(min_length=1, max_length=60)
    tur: Tur
    durum: Literal["acik", "cozuldu", "bilgi"]
    seviye: Literal["bilgi", "uyari", "hata"] = "bilgi"
    baslik: str = Field(min_length=1, max_length=120)
    yapilacak: str | None = Field(default=None, max_length=200)
    metin: str | None = Field(default=None, max_length=4000)
    baglanti: str | None = Field(default=None, max_length=500, pattern=r"^https://")
    eylemler: list[Eylem] | None = Field(default=None, max_length=3)
    zaman: AwareDatetime | None = None


class EylemIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    eylem: str = Field(pattern=r"^[a-z0-9_-]{1,32}$")


def _eylemler(b: BildirimIn) -> list[dict] | None:
    if b.eylemler is not None:
        return [e.model_dump() for e in b.eylemler]
    if b.tur == "yapilacak" and b.durum == "acik":
        return [{"id": "tamam", "etiket": "Tamam"}]
    return None


def _row(r) -> dict:
    d = dict(r)
    d["eylemler"] = json.loads(d["eylemler"]) if d["eylemler"] else []
    return d


class Bildirimler:
    def __init__(self, db: Database):
        self.db = db
        with db.write() as c:   # executescript işlemi kendisi bitirir; tek tek çalıştır
            for stmt in SCHEMA.split(";"):
                if stmt.strip():
                    c.execute(stmt)

    def gonder(self, b: BildirimIn) -> dict:
        t = ts_db(b.zaman) if b.zaman else now_db()
        with self.db.write() as c:
            old = c.execute("SELECT * FROM bildirimler WHERE anahtar=?", (b.anahtar,)).fetchone()
            ey = json.dumps(_eylemler(b), ensure_ascii=False) if _eylemler(b) else None
            if old is None:
                # Açılışı hiç gelmemiş bir "düzeldi" de kaydedilir, kapalı doğar.
                c.execute(
                    "INSERT INTO bildirimler (anahtar,kaynak,tur,durum,seviye,baslik,yapilacak,metin,baglanti,"
                    "eylemler,ilk,son,sayac,cozuldu) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,1,?)",
                    (b.anahtar, b.kaynak, b.tur, b.durum, b.seviye, b.baslik, b.yapilacak, b.metin,
                     b.baglanti, ey, t, t, t if b.durum == "cozuldu" else None))
            elif b.durum == "cozuldu":
                # Açık kart kapanır; başlık ve metin açılıştaki kalır, çözülme zamanı yazılır.
                c.execute("UPDATE bildirimler SET durum='cozuldu', cozuldu=COALESCE(cozuldu, ?), son=? "
                          "WHERE anahtar=?", (t, t, b.anahtar))
            elif old["eylem"] is not None and old["durum"] == "cozuldu":
                # Osman kapattı: üretici aynı olayı yeniden gönderse de kart dirilmez (eylemi
                # henüz çekmemiş olabilir). Yeniden açmak için yeni anahtar gerekir.
                c.execute("UPDATE bildirimler SET son=?, sayac=sayac+1 WHERE anahtar=?", (t, b.anahtar))
            else:
                # Aynı olay yeniden: kart güncellenir, çoğalmaz. Kapanmış bir sorun yeniden
                # açılırsa yeni bir dönem başlar.
                reopened = old["durum"] == "cozuldu" and b.durum == "acik"
                c.execute(
                    "UPDATE bildirimler SET kaynak=?, tur=?, durum=?, seviye=?, baslik=?, yapilacak=?, metin=?, "
                    "baglanti=?, eylemler=?, son=?, sayac=sayac+1, cozuldu=NULL, ilk=CASE WHEN ? THEN ? ELSE ilk END "
                    "WHERE anahtar=?",
                    (b.kaynak, b.tur, b.durum, b.seviye, b.baslik, b.yapilacak, b.metin, b.baglanti, ey, t,
                     reopened, t, b.anahtar))
            r = c.execute("SELECT * FROM bildirimler WHERE anahtar=?", (b.anahtar,)).fetchone()
        return _row(r)

    def liste(self, gun: int = 30, limit: int = 300) -> dict:
        """Açıklar her zaman; çözülen ve bilgi kayıtları son `gun` gün."""
        with self.db.read() as c:
            acik = [_row(r) for r in c.execute(
                "SELECT * FROM bildirimler WHERE durum='acik' ORDER BY CASE seviye WHEN 'hata' THEN 0 "
                "WHEN 'uyari' THEN 1 ELSE 2 END, son DESC")]
            diger = [_row(r) for r in c.execute(
                "SELECT * FROM bildirimler WHERE durum!='acik' AND son >= strftime('%Y-%m-%dT%H:%M:%S', 'now', ?) "
                "ORDER BY son DESC LIMIT ?", (f"-{int(gun)} days", int(limit)))]
        return {"acik": acik, "digerleri": diger}

    def eylem(self, anahtar: str, eylem: str) -> dict:
        t = now_db()
        with self.db.write() as c:
            r = c.execute("SELECT * FROM bildirimler WHERE anahtar=?", (anahtar,)).fetchone()
            if r is None:
                raise ApiError(404, "not_found", "bildirim yok")
            izinli = {e["id"] for e in (json.loads(r["eylemler"]) if r["eylemler"] else [])} | {"tamam"}
            if eylem not in izinli:
                raise ApiError(422, "invalid_request", f"bu kartta '{eylem}' eylemi yok")
            c.execute("UPDATE bildirimler SET eylem=?, eylem_zamani=?, durum='cozuldu', "
                      "cozuldu=COALESCE(cozuldu, ?) WHERE anahtar=?", (eylem, t, t, anahtar))
            r = c.execute("SELECT * FROM bildirimler WHERE anahtar=?", (anahtar,)).fetchone()
        return _row(r)

    def eylemler(self, kaynak: str, sonra: datetime | None) -> list[dict]:
        with self.db.read() as c:
            rows = c.execute(
                "SELECT anahtar, eylem, eylem_zamani FROM bildirimler WHERE kaynak=? AND eylem IS NOT NULL "
                "AND eylem_zamani > ? ORDER BY eylem_zamani", (kaynak, ts_db(sonra) if sonra else ""))
            return [{"anahtar": r["anahtar"], "eylem": r["eylem"], "zaman": r["eylem_zamani"]} for r in rows]
