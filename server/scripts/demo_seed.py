"""Demo gün: İstanbul'da gerçekçi bir perşembe (12 Kasım 2026).

Ev (Moda, Kadıköy) → yürüyüş → vapur → Beşiktaş'ta kafe → okul → arabayla Moda
Sahili → eve dönüş. 4 sesli kayıt (fake döküm), 1 yazılı not, CoreMotion segmentleri.
Biri 00:40'ta (13 Kasım): 05:00 kuralıyla 12 Kasım'a düşer.

    uv run python scripts/demo_seed.py            # 2026-11-12
    uv run python scripts/demo_seed.py --today    # aynı günü bugüne kaydırır
    uv run python scripts/demo_seed.py --if-empty # veri varsa dokunmaz

Kimlikler deterministik (tarih + etiket); tekrar çalıştırmak çift kayıt açmaz.
"""
from __future__ import annotations

import argparse
import math
import os
import shutil
import subprocess
import sys
import tempfile
import uuid
import wave
from datetime import date, datetime, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from defter import timeline as tl  # noqa: E402
from defter.audiostore import make_store  # noqa: E402
from defter.config import load_settings  # noqa: E402
from defter.db import Database, now_db, ts_db  # noqa: E402
from defter.engine import StubEngine  # noqa: E402
from defter.service import Defter, Deps  # noqa: E402
from defter.transcribe import FakeTranscriber  # noqa: E402

DEMO_DAY = date(2026, 11, 12)
NS = uuid.UUID("2d9a4c1e-7b3f-4e8a-a1c5-9f0e6d2b7a34")

EV = (40.9842, 29.0300)
ISKELE_K = (40.9917, 29.0227)
ISKELE_B = (41.0422, 29.0067)
KAFE = (41.0443, 29.0030)
OKUL = (41.0517, 29.0103)
KOPRU = (41.0453, 29.0346)
ALTUNIZADE = (41.0205, 29.0470)
MODA = (40.9806, 29.0246)

PLACES = [("ev", "Ev", EV), ("kafe", "Beşiktaş'taki kafe", KAFE), ("okul", "Okul", OKUL),
          ("moda", "Moda Sahili", MODA)]

VOICE = [
    ("v1", (8, 41), 18.0, ISKELE_K,
     "Vapurdayım, martılar yine simit peşinde. Bugün okulda sunum var, biraz gerginim ama hazırım."),
    ("v2", (9, 22), 24.5, KAFE,
     "Beşiktaş'ta kahve içiyorum. Ali'ye proje için dönüş yapmayı unutmamalıyım, akşam yazarım."),
    ("v3", (18, 58), 31.0, MODA,
     "Moda sahilindeyim, gün batımı çok güzel. Yorucu bir gündü ama iyi hissediyorum."),
    ("v4", (24 + 0, 40), 12.0, EV,
     "Yatmadan önce: yarın sabah erken kalkıp spora gideceğim, telefonu salona bırakıyorum."),
]
TEXT = [("t1", (13, 10), OKUL,
         "Sunum iyi geçti. Hoca veri kısmını sordu; bir dahaki sefere grafikleri sadeleştir.")]


def sid(day: date, tag: str) -> str:
    return str(uuid.uuid5(NS, f"{day.isoformat()}:{tag}"))


def at(day: date, h: int, m: int = 0) -> datetime:
    base = datetime(day.year, day.month, day.day, tzinfo=tl.TZ)
    return (base + timedelta(hours=h, minutes=m)).astimezone(tl.UTC)


def lerp(a, b, f):
    return (a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f)


def leg(day, tag, start, end, waypoints, every_min, source, speed):
    """Bir yolculuk boyunca eşit aralıklı noktalar (uçlar hariç)."""
    t0, t1 = at(day, *start), at(day, *end)
    total = (t1 - t0).total_seconds()
    seglens = [tl.haversine_m(*a, *b) for a, b in zip(waypoints, waypoints[1:])]
    dist = sum(seglens)
    pts, k = [], 1
    t = t0 + timedelta(minutes=every_min)
    while t < t1:
        f = (t - t0).total_seconds() / total * dist
        acc_d, i = 0.0, 0
        while i < len(seglens) - 1 and acc_d + seglens[i] < f:
            acc_d += seglens[i]
            i += 1
        pos = lerp(waypoints[i], waypoints[i + 1], (f - acc_d) / seglens[i] if seglens[i] else 0)
        pts.append({"id": sid(day, f"{tag}-{k}"), "ts": t, "lat": round(pos[0], 6),
                    "lon": round(pos[1], 6), "acc": 25.0, "source": source, "speed": speed})
        k += 1
        t += timedelta(minutes=every_min)
    return pts


def visit(day, tag, arr, dep, pos, dep_day=None):
    return [
        {"id": sid(day, f"{tag}-a"), "ts": at(day, *arr), "lat": pos[0], "lon": pos[1],
         "acc": 30.0, "source": "visit_arrival", "speed": None},
        {"id": sid(day, f"{tag}-d"), "ts": at(dep_day or day, *dep), "lat": pos[0], "lon": pos[1],
         "acc": 30.0, "source": "visit_departure", "speed": None},
    ]


def build_points(day: date) -> list[dict]:
    prev, nxt = day - timedelta(days=1), day + timedelta(days=1)
    pts = []
    pts += visit(prev, "ev-gece", (22, 50), (8, 20), EV, dep_day=day)
    pts += leg(day, "yuru1", (8, 20), (8, 32), [EV, ISKELE_K], 3, "record", 1.4)
    pts += leg(day, "vapur", (8, 35), (8, 58), [ISKELE_K, (41.0150, 29.0120), ISKELE_B], 5,
               "significant", 6.0)
    pts += leg(day, "yuru2", (8, 58), (9, 5), [ISKELE_B, KAFE], 3, "record", 1.3)
    pts += visit(day, "kafe", (9, 5), (10, 10), KAFE)
    pts += leg(day, "yuru3", (10, 10), (10, 25), [KAFE, OKUL], 3, "record", 1.4)
    pts += visit(day, "okul", (10, 25), (17, 40), OKUL)
    pts += leg(day, "araba", (17, 40), (18, 40), [OKUL, KOPRU, ALTUNIZADE, (40.9930, 29.0370), MODA],
               5, "significant", 9.0)
    # Moda Sahili: ziyaret çifti yok, yalnız kayıt noktaları (kümeleme yolu).
    for i, m in enumerate(range(45, 91, 5)):
        pts.append({"id": sid(day, f"moda-{i}"), "ts": at(day, 18, m),
                    "lat": MODA[0] + 0.0002 * (i % 3), "lon": MODA[1] - 0.0002 * (i % 2),
                    "acc": 15.0, "source": "record", "speed": 0.2})
    pts += leg(day, "yuru4", (19, 30), (19, 45), [MODA, EV], 3, "record", 1.3)
    pts += visit(day, "ev", (19, 45), (8, 5), EV, dep_day=nxt)
    return pts


def build_activities(day: date) -> list[dict]:
    prev, nxt = day - timedelta(days=1), day + timedelta(days=1)

    def seg(s, e, typ, conf="high", sd=day, ed=day):
        return {"start": at(sd, *s), "end": at(ed, *e), "type": typ, "confidence": conf}
    return [
        seg((22, 50), (8, 20), "stationary", sd=prev),
        seg((8, 20), (8, 33), "walking"),
        seg((8, 33), (8, 58), "automotive"),   # vapur: CoreMotion araç der
        seg((8, 58), (9, 5), "walking"),
        seg((9, 5), (10, 10), "stationary"),
        seg((10, 10), (10, 25), "walking"),
        seg((10, 25), (17, 40), "stationary"),
        seg((17, 40), (18, 40), "automotive"),
        seg((18, 40), (19, 30), "stationary", "medium"),
        seg((19, 30), (19, 45), "walking"),
        seg((19, 45), (8, 5), "stationary", ed=nxt),
    ]


def make_audio(path: Path, seconds: float) -> None:
    """Kısa, sessize yakın gerçek bir m4a (afconvert varsa); yoksa wav baytları."""
    wav = path.with_suffix(".wav")
    rate = 16000
    with wave.open(str(wav), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        n = int(rate * min(seconds, 5))
        w.writeframes(b"".join(int(300 * math.sin(2 * math.pi * 220 * i / rate)).to_bytes(2, "little", signed=True)
                               for i in range(n)))
    if shutil.which("afconvert"):
        subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", str(wav), str(path)],
                       check=True, capture_output=True)
        wav.unlink()
    else:
        wav.replace(path)


def seed(day: date, settings) -> dict:
    db = Database(settings.db_path)
    svc = Defter(Deps(db=db, tmp_dir=settings.tmp_dir, transcriber=FakeTranscriber(),
                      store=make_store(settings.audio_store), engine=StubEngine()))
    with db.write() as c:
        for tag, name, (lat, lon) in PLACES:
            c.execute("INSERT OR IGNORE INTO places(id, name, named_by, lat, lon, created_at)"
                      " VALUES (?,?,?,?,?,?)", (sid(DEMO_DAY, f"place-{tag}"), name, "osman", lat, lon, now_db()))
    pts = svc.add_points(build_points(day))
    acts = svc.add_activities(build_activities(day))
    created = 0
    with tempfile.TemporaryDirectory() as td:
        for tag, (h, m), dur, pos, text in VOICE:
            audio = Path(td) / f"{tag}.m4a"
            make_audio(audio, dur)
            meta = {"id": sid(day, tag), "created_at": at(day, h, m), "kind": "voice", "text": None,
                    "lat": pos[0], "lon": pos[1], "acc": 12.0, "duration_s": dur}
            _e, new = svc.create_entry(meta, audio, enqueue=False)
            if new:
                created += 1
                svc.process_voice(meta["id"], FakeTranscriber(text))  # eşzamanlı
        for tag, (h, m), pos, text in TEXT:
            meta = {"id": sid(day, tag), "created_at": at(day, h, m), "kind": "text", "text": text,
                    "lat": pos[0], "lon": pos[1], "acc": 15.0, "duration_s": None}
            created += svc.create_entry(meta, None)[1]
    svc.timeline(day)
    return {"day": day.isoformat(), "points": pts, "activities": acts, "new_entries": created}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--today", action="store_true", help="demo günü bugüne kaydır (05:00 kuralıyla)")
    ap.add_argument("--if-empty", action="store_true", help="veritabanında kayıt varsa hiçbir şey yapma")
    args = ap.parse_args()
    os.environ.setdefault("DEFTER_TOKEN", "dev-token")
    settings = load_settings()
    if args.if_empty and settings.db_path.exists():
        db = Database(settings.db_path)
        with db.read() as c:
            if c.execute("SELECT COUNT(*) FROM entries").fetchone()[0]:
                print("demo: veri var, seed atlandı")
                return 0
    day = tl.day_of(datetime.now(tl.UTC)) if args.today else DEMO_DAY
    print("demo:", seed(day, settings), "→", settings.data_dir)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
