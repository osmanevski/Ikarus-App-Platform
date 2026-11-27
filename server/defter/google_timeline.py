"""Google Haritalar zaman çizelgesi dışa aktarımını (telefondan, `Timeline.json`) içe alır.

Google verisi Defter'e ham veri olarak girer; çizelge onu Defter'in kendi
kaydı gibi türetir:
- `visit`        → iki nokta: `visit_arrival` (başlangıç) + `visit_departure` (bitiş)
- `timelinePath` → `google` kaynaklı noktalar (rota)
- `activity`     → hareket kaydı (CoreMotion türlerine çevrilir) + uç noktaları

Kimlikler kaynaktan türetilir (`g-…`): aynı dosya ikinci kez alınırsa hiçbir şey
çoğalmaz. Yalnız `--until` anından (varsayılan: Defter'in ilk kendi noktası)
önceki veri alınır; Defter'in kendi kaydı başladıktan sonra esas odur.

Kullanım (sunucuda, defter kullanıcısıyla):
    python -m defter.google_timeline --db /var/lib/defter/data/defter.sqlite3 \\
        --file Timeline.json [--dry]
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from datetime import datetime, timedelta
from pathlib import Path

from .db import Database as DB, now_db, ts_db, ts_from_db
from .timeline import UTC, is_fake

SOURCE_PATH = "google"
VISIT_ACC_M = 50.0
GAP_MIN_H = 3.0          # bundan uzun ve
GAP_MAX_KMH = 2.0        # bundan yavaş "yolculuk" Google'ın veri boşluğudur
# Google'ın yer türü → yer adı (named_by="google"; Osman yeniden adlandırabilir).
SEMANTIC_NAME = {"home": "Ev", "inferred home": "Ev", "work": "İş", "inferred work": "İş"}
PATH_ACC_M = 100.0

# Google etkinlik türü → CoreMotion türü (Defter'in hareket modları).
MODE = {
    "walking": "walking", "on foot": "walking", "hiking": "walking",
    "running": "running",
    "cycling": "cycling",
    "in passenger vehicle": "automotive", "in vehicle": "automotive", "driving": "automotive",
    "motorcycling": "automotive", "in taxi": "automotive",
    # Toplu taşıma Google'da ayrı (23 Kas: 412 otobüs, 86 tramvay, 95 metro, 22 tren, 6 vapur).
    # CoreMotion bunları ayırmaz; yalnız Google'dan gelir.
    "in bus": "bus", "in tram": "tram", "in subway": "subway", "in train": "train",
    "in ferry": "ferry", "flying": "flight",
}
TRANSIT = {"bus", "tram", "subway", "train", "ferry", "flight"}

_GEO = re.compile(r"(-?\d+(?:\.\d+)?)°?\s*,\s*(-?\d+(?:\.\d+)?)°?")


def geo(s: str | None) -> tuple[float, float] | None:
    """`geo:41.0,29.0` ya da `41.0°, 29.0°` → (enlem, boylam)."""
    if not s:
        return None
    m = _GEO.search(s.replace("geo:", ""))
    if not m:
        return None
    lat, lon = float(m.group(1)), float(m.group(2))
    if not (-90 <= lat <= 90 and -180 <= lon <= 180):
        return None
    return lat, lon


def ts(s: str) -> datetime:
    return datetime.fromisoformat(s.replace("Z", "+00:00")).astimezone(UTC)


def gid(*parts: str) -> str:
    return "g-" + hashlib.sha1("\x1f".join(parts).encode()).hexdigest()[:24]


def confidence(p: str | float | None) -> str:
    try:
        v = float(p)
    except (TypeError, ValueError):
        return "medium"
    return "high" if v >= 0.8 else "medium" if v >= 0.5 else "low"


def segments(data) -> list[dict]:
    if isinstance(data, list):
        return data
    if isinstance(data, dict) and isinstance(data.get("semanticSegments"), list):
        return data["semanticSegments"]
    raise ValueError("tanınmayan biçim: semanticSegments listesi bulunamadı")


def convert(data, until: datetime | None = None) -> tuple[list[dict], list[dict], dict]:
    """Döner: (noktalar, hareketler, sayım). `until` sonrası atlanır.
    Sayımın `yerler` anahtarı: Google'ın Ev/İş dediği yerler (id → kayıt)."""
    points: list[dict] = []
    acts: list[dict] = []
    n = {"visit": 0, "path": 0, "activity": 0, "bosluk": 0, "atlanan": 0, "bozuk": 0}
    places: dict[str, dict] = {}

    def keep(t: datetime) -> bool:
        return until is None or t < until

    for s in segments(data):
        try:
            start, end = ts(s["startTime"]), ts(s["endTime"])
        except (KeyError, ValueError):
            n["bozuk"] += 1
            continue
        if "visit" in s:
            c = geo(((s["visit"] or {}).get("topCandidate") or {}).get("placeLocation"))
            if c is None or end <= start:
                n["bozuk"] += 1
                continue
            if not keep(start):
                n["atlanan"] += 1
                continue
            top = (s["visit"] or {}).get("topCandidate") or {}
            name = SEMANTIC_NAME.get(str(top.get("semanticType") or "").strip().lower())
            if name and top.get("placeID"):
                places.setdefault(gid("place", top["placeID"]),
                                  {"id": gid("place", top["placeID"]), "name": name,
                                   "lat": c[0], "lon": c[1]})
            base = s["startTime"] + "|" + s["endTime"]
            points.append({"id": gid("va", base), "ts": start, "lat": c[0], "lon": c[1],
                           "acc": VISIT_ACC_M, "source": "visit_arrival"})
            if keep(end):
                points.append({"id": gid("vd", base), "ts": end, "lat": c[0], "lon": c[1],
                               "acc": VISIT_ACC_M, "source": "visit_departure"})
            n["visit"] += 1
        elif "timelinePath" in s:
            for p in s["timelinePath"] or []:
                c = geo(p.get("point"))
                try:
                    t = start + timedelta(minutes=float(p.get("durationMinutesOffsetFromStartTime") or 0))
                except ValueError:
                    c = None
                if c is None:
                    n["bozuk"] += 1
                    continue
                if not keep(t):
                    n["atlanan"] += 1
                    continue
                points.append({"id": gid("p", s["startTime"], p.get("point", ""), str(t)), "ts": t,
                               "lat": c[0], "lon": c[1], "acc": PATH_ACC_M, "source": SOURCE_PATH})
                n["path"] += 1
        elif "activity" in s:
            a = s["activity"] or {}
            if not keep(start) or end <= start:
                n["atlanan" if not keep(start) else "bozuk"] += 1
                continue
            kind = ((a.get("topCandidate") or {}).get("type") or "").strip().lower()
            mode = MODE.get(kind, "unknown")
            hours = (end - start).total_seconds() / 3600
            try:
                dist = float(a.get("distanceMeters") or 0)
            except ValueError:
                dist = 0.0
            if hours > GAP_MIN_H and dist / 1000 / hours < GAP_MAX_KMH:
                mode = "unknown"
                n["bosluk"] += 1
            acts.append({"start": start, "end": min(end, until) if until else end, "type": mode,
                         "confidence": confidence((a.get("topCandidate") or {}).get("probability"))})
            for tag, key, t in (("as", "start", start), ("ae", "end", end)):
                c = geo(a.get(key))
                if c is not None and keep(t):
                    points.append({"id": gid(tag, s["startTime"], s["endTime"]), "ts": t,
                                   "lat": c[0], "lon": c[1], "acc": PATH_ACC_M, "source": SOURCE_PATH})
            n["activity"] += 1
    n["yerler"] = places
    return points, acts, n


def first_own_point(db: DB) -> datetime | None:
    with db.read() as c:
        # Fotoğraf noktaları geçmişe uzanır (kitaplık taraması, 2022'den): kendi kaydın başlangıcı sayılmaz.
        r = c.execute("SELECT min(ts) AS t FROM points WHERE id NOT LIKE 'g-%' AND source <> 'photo'").fetchone()
    return ts_from_db(r["t"]) if r and r["t"] else None


def write(db: DB, points: list[dict], acts: list[dict], places: dict | None = None) -> dict:
    """Google'ın Ev/İş yeri, 150 m içinde zaten bir yer varsa eklenmez (Osman'ın adı ezilmez)."""
    from .timeline import STAY_RADIUS_M, haversine_m
    added = named = 0
    now = now_db()
    with db.write() as c:
        existing = [(r["lat"], r["lon"]) for r in c.execute("SELECT lat, lon FROM places")]
        for pl in (places or {}).values():
            if any(haversine_m(pl["lat"], pl["lon"], la, lo) <= STAY_RADIUS_M for la, lo in existing):
                continue
            cur = c.execute("INSERT OR IGNORE INTO places(id, name, named_by, lat, lon, created_at)"
                            " VALUES (?,?,?,?,?,?)", (pl["id"], pl["name"], "google", pl["lat"], pl["lon"], now))
            if cur.rowcount:
                existing.append((pl["lat"], pl["lon"]))
                named += 1
        for p in points:
            if is_fake(p["lat"], p["lon"]):
                continue
            cur = c.execute(
                "INSERT OR IGNORE INTO points(id, ts, lat, lon, acc, source, speed, received_at)"
                " VALUES (?,?,?,?,?,?,?,?)",
                (p["id"], ts_db(p["ts"]), p["lat"], p["lon"], p["acc"], p["source"], None, now))
            added += cur.rowcount
        for a in acts:
            c.execute('INSERT OR IGNORE INTO activities(start, type, "end", confidence) VALUES (?,?,?,?)',
                      (ts_db(a["start"]), a["type"], ts_db(a["end"]), a["confidence"]))
        # Türetilmiş durak önbelleği içe alınan aralıkta geçersiz; gün açılınca yeniden kurulur.
        if points:
            lo = ts_db(min(p["ts"] for p in points) - timedelta(days=1))
            hi = ts_db(max(p["ts"] for p in points) + timedelta(days=1))
            c.execute('DELETE FROM stays_cache WHERE start BETWEEN ? AND ?', (lo, hi))
    return {"yeni_nokta": added, "hareket": len(acts), "adli_yer": named}


def retype(db: DB, acts: list[dict], dry: bool = False) -> dict:
    """Eski içe almada toplu taşıma 'automotive' yazılmıştı: aynı başlangıçlı kaydın türü
    düzeltilir. Yeni satır eklenmez; Defter'in kendi kaydına dokunulmaz."""
    from collections import Counter
    n = Counter()
    with db.write() as c:
        for a in acts:
            if a["type"] not in TRANSIT:
                continue
            row = c.execute("SELECT 1 FROM activities WHERE start=? AND type='automotive'",
                            (ts_db(a["start"]),)).fetchone()
            if row is None:
                n["bulunamadi"] += 1
                continue
            n[a["type"]] += 1
            if not dry:
                c.execute("UPDATE activities SET type=? WHERE start=? AND type='automotive'",
                          (a["type"], ts_db(a["start"])))
    return dict(n)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--db", required=True, type=Path)
    ap.add_argument("--file", required=True, type=Path)
    ap.add_argument("--until", help="ISO an; bu andan sonraki veri alınmaz (varsayılan: Defter'in ilk kendi noktası)")
    ap.add_argument("--dry", action="store_true", help="yazmadan say")
    ap.add_argument("--tur-duzelt", action="store_true",
                    help="yalnız daha önce 'automotive' diye alınmış toplu taşıma kayıtlarının türünü düzelt")
    args = ap.parse_args(argv)

    db = DB(args.db)
    until = ts(args.until) if args.until else first_own_point(db)
    data = json.loads(args.file.read_text(encoding="utf-8"))
    points, acts, n = convert(data, until)
    if args.tur_duzelt:
        print(json.dumps(retype(db, acts, dry=args.dry), ensure_ascii=False))
        return 0
    places = n.pop("yerler")
    n["ev_is_yeri"] = len(places)
    days = sorted({p["ts"].date().isoformat() for p in points})
    print(json.dumps({"sinir": until.isoformat() if until else None, **n, "nokta": len(points),
                      "ilk_gun": days[0] if days else None, "son_gun": days[-1] if days else None,
                      "gun": len(days)}, ensure_ascii=False))
    if args.dry:
        return 0
    print(json.dumps(write(db, points, acts, places), ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
