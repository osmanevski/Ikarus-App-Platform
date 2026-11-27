"""İstatistik paneli (Osman, 23 Kas 2026: "istatistik panelini yapıştır"; örnek Time Atlas panosu).

Her günün özeti (duraklar: yer + süre, yolculuklar: tür + mesafe, fotoğraf sayısı) bir kez
türetilip `gun_ozet`te saklanır. Günün imzası o güne düşen konum noktalarının sayısı, son geliş
zamanı ve durak düzeltmeleridir; imza değişmeyen gün yeniden türetilmez. Panel bu özetlerden ve
harcamalardan yıl ya da bütün zaman için toplanır. Yer adları her istekte güncel tablodan okunur.
"""
from __future__ import annotations

import json
from collections import Counter, defaultdict
from datetime import date, datetime, timedelta

from . import timeline as tl
from .db import ts_db

SCHEMA = """CREATE TABLE IF NOT EXISTS gun_ozet (
  day TEXT PRIMARY KEY, imza TEXT NOT NULL, veri TEXT NOT NULL, updated_at TEXT NOT NULL)"""

# Gün sınırı 05:00 İstanbul. Konum noktası günlere SQL'de bölünür (Türkiye 2016'dan beri UTC+3;
# öncesindeki yaz saati bir saatlik kaymadır, imza için yeter).
_GUN_SQL = "date(datetime(ts, '+3 hours', '-5 hours'))"
EV_ADLARI = {"ev"}


class Istatistik:
    def __init__(self, svc):
        self.svc = svc
        with svc.db.write() as c:
            c.execute(SCHEMA)

    # ------------------------------------------------------------ gün özetleri

    def _imzalar(self) -> dict[str, str]:
        with self.svc.db.read() as c:
            pts = {r[0]: f"{r[1]}:{r[2]}" for r in c.execute(
                f"SELECT {_GUN_SQL} d, COUNT(*), MAX(received_at) FROM points GROUP BY d")}
            duz = c.execute("SELECT COUNT(*), MAX(created_at) FROM stay_corrections").fetchone()
        ek = f"|{duz[0]}:{duz[1]}|{tl.TURETIM_SURUMU}"
        return {d: s + ek for d, s in pts.items() if d}

    def _ozet(self, gun: date) -> dict:
        t = self.svc.timeline(gun)
        d0, d1 = tl.day_bounds(gun)
        duraklar = []
        for s in t.stays:
            a, b = max(s.start, d0), min(s.end, d1)
            if b > a and s.place_id:
                duraklar.append([s.place_id, int((b - a).total_seconds())])
        yollar = [[m.mode, int(m.distance_m)] for m in t.moves if d0 <= m.start < d1]
        with self.svc.db.read() as c:
            foto = sum(1 for r in c.execute("SELECT lat, lon FROM points WHERE source='photo' AND ts >= ? AND ts < ?",
                                            (ts_db(d0), ts_db(d1))) if not tl.is_fake(r[0], r[1]))
        return {"duraklar": duraklar, "yollar": yollar, "foto": foto}

    def tazele(self, now: datetime | None = None) -> int:
        """İmzası değişmiş günleri yeniden özetler; dönen: yenilenen gün sayısı.
        Bugün ve dün her seferinde yenilenir (gün sürüyor)."""
        now = now or datetime.now(tl.UTC)
        bugun = tl.day_of(now)
        imzalar = self._imzalar()
        with self.svc.db.read() as c:
            eski = {r[0]: r[1] for r in c.execute("SELECT day, imza FROM gun_ozet")}
        yenile = [d for d, s in imzalar.items()
                  if eski.get(d) != s or date.fromisoformat(d) >= bugun - timedelta(days=1)]
        for d in sorted(yenile):
            gun = date.fromisoformat(d)
            if gun > bugun:
                continue
            veri = json.dumps(self._ozet(gun), separators=(",", ":"))
            with self.svc.db.write() as c:
                c.execute("INSERT OR REPLACE INTO gun_ozet(day, imza, veri, updated_at) VALUES (?,?,?,?)",
                          (d, imzalar[d], veri, ts_db(now)))
        return len(yenile)

    # ------------------------------------------------------------ panel

    def panel(self, yil: str | None = None, now: datetime | None = None) -> dict:
        self.tazele(now)
        with self.svc.db.read() as c:
            ozetler = {r[0]: json.loads(r[1]) for r in c.execute("SELECT day, veri FROM gun_ozet ORDER BY day")}
            adlar = {r[0]: r[1] for r in c.execute("SELECT id, name FROM places")}
            harc = c.execute("SELECT day, tutar FROM harcamalar WHERE para='TRY' AND tutar > 0").fetchall()

        yillar = sorted({d[:4] for d in ozetler}, reverse=True)
        icinde = (lambda d: d.startswith(yil)) if yil else (lambda d: True)

        # İlk kez gidilen yer: bütün geçmişte ilk göründüğü gün.
        ilk_gun: dict[str, str] = {}
        for d, o in ozetler.items():
            for pid, _ in o["duraklar"]:
                ilk_gun.setdefault(pid, d)

        km = Counter()
        ucus = gun = foto = 0
        yer_saniye = Counter()
        yer_gunler: dict[str, set] = defaultdict(set)
        ev_saniye = 0
        aylik: dict[str, Counter] = defaultdict(Counter)
        for d, o in ozetler.items():
            if not icinde(d):
                continue
            ay = d[:7]
            if o["duraklar"] or o["yollar"]:
                gun += 1
                aylik[ay]["gun"] += 1
            foto += o["foto"]
            aylik[ay]["foto"] += o["foto"]
            for mode, m in o["yollar"]:
                tur = {"walking": "yuruyus", "running": "yuruyus", "cycling": "bisiklet",
                       "automotive": "arac", "flight": "ucak", "bus": "otobus", "tram": "tramvay",
                       "subway": "metro", "train": "tren", "ferry": "vapur"}.get(mode, "diger")
                km[tur] += m
                aylik[ay][tur] += m
                if tur in ("otobus", "tramvay", "metro", "tren", "vapur"):
                    aylik[ay]["toplu"] += m
                if mode == "flight":
                    ucus += 1
            for pid, sn in o["duraklar"]:
                ad = (adlar.get(pid) or "").strip()
                if ad.casefold() in EV_ADLARI:
                    ev_saniye += sn
                    continue
                yer_saniye[pid] += sn
                yer_gunler[pid].add(d)
        for pid, d in ilk_gun.items():
            if icinde(d):
                aylik[d[:7]]["yeni_yer"] += 1

        harcama = sum(t for d, t in harc if icinde(d))
        harcama_adet = sum(1 for d, _ in harc if icinde(d))
        for d, t in harc:
            if icinde(d):
                aylik[d[:7]]["harcama"] += t

        # Aynı adı taşıyan ayrı yer kayıtları (komşu iki durak noktası) listede tek satır olur.
        ad_saniye, ad_gunler = Counter(), defaultdict(set)
        for pid, sn in yer_saniye.items():
            ad = (adlar.get(pid) or "").strip() or f"Adsız yer ·{pid[:4]}"
            ad_saniye[ad] += sn
            ad_gunler[ad] |= yer_gunler[pid]
        en_cok = [{"ad": ad, "saat": round(sn / 3600, 1), "gun": len(ad_gunler[ad])}
                  for ad, sn in ad_saniye.most_common(10)]
        toplam_yer = len({pid for d, o in ozetler.items() if icinde(d) for pid, _ in o["duraklar"]})
        yeni_yer = sum(1 for d in ilk_gun.values() if icinde(d))

        return {
            "yil": yil, "yillar": yillar,
            "ozet": {"gun": gun, "yer": toplam_yer, "yeni_yer": yeni_yer,
                     "km": round(sum(km.values()) / 1000), "ucus": ucus, "foto": foto,
                     "ev_saat": round(ev_saniye / 3600), "harcama": round(harcama, 2),
                     "harcama_adet": harcama_adet},
            "km_tur": {k: round(v / 1000, 1) for k, v in km.items() if v},
            "en_cok": en_cok,
            "aylik": [{"ay": ay, "gun": c["gun"], "foto": c["foto"], "yeni_yer": c["yeni_yer"],
                       "harcama": round(c["harcama"], 2),
                       "km_yuruyus": round(c["yuruyus"] / 1000, 1), "km_arac": round(c["arac"] / 1000, 1),
                       "km_ucak": round(c["ucak"] / 1000, 1), "km_toplu": round(c["toplu"] / 1000, 1)}
                      for ay, c in sorted(aylik.items())],
        }
