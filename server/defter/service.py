"""İş mantığı: depo + türetim + adaptörler. HTTP katmanı yalnız bunu çağırır."""
from __future__ import annotations

import logging
import queue
import shutil
import threading
import uuid
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from pathlib import Path

from . import timeline as tl
from .audiostore import AudioStore, UploadError
from .db import Database, now_db, ts_db, ts_from_db
from .engine import AskContext, Engine
from .transcribe import Transcriber

log = logging.getLogger("defter")


class ApiError(Exception):
    def __init__(self, status: int, code: str, message: str):
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def iso_out(dt: datetime | None) -> str | None:
    return dt.astimezone(tl.TZ).isoformat(timespec="seconds") if dt else None


def iso_db_out(s: str | None) -> str | None:
    return iso_out(ts_from_db(s)) if s else None


def norm_id(value: str) -> str:
    try:
        return str(uuid.UUID(str(value)))
    except ValueError as e:
        raise ApiError(422, "invalid_id", f"kimlik UUID değil: {value!r}") from e


def parse_day(s: str) -> date:
    try:
        return date.fromisoformat(s)
    except ValueError as e:
        raise ApiError(422, "invalid_day", f"gün YYYY-MM-DD olmalı: {s!r}") from e


@dataclass
class Deps:
    db: Database
    tmp_dir: Path
    transcriber: Transcriber
    store: AudioStore
    engine: Engine


class Defter:
    def __init__(self, deps: Deps):
        self.d = deps
        self.db = deps.db
        self.d.tmp_dir.mkdir(parents=True, exist_ok=True)
        self._q: queue.Queue[str | None] = queue.Queue()
        self._thread: threading.Thread | None = None
        # `place_days`: konum verisi olup durağı çıkmayan günler (yeniden türetilmesin).
        self._no_stays: set[date] = set()

    # ------------------------------------------------------------ arka plan

    def start_worker(self) -> None:
        if self._thread and self._thread.is_alive():
            return
        self._thread = threading.Thread(target=self._loop, name="defter-worker", daemon=True)
        self._thread.start()
        # Yarım kalmış işleri yeniden kuyruğa al (sunucu yeniden başladıysa).
        with self.db.read() as c:
            rows = c.execute(
                "SELECT id FROM entries WHERE kind='voice' AND "
                "(status IN ('queued','transcribing') OR audio_state='local') "
                "ORDER BY created_at").fetchall()
        for r in rows:
            self._q.put(r["id"])

    def stop_worker(self) -> None:
        if self._thread and self._thread.is_alive():
            self._q.put(None)
            self._thread.join(timeout=10)

    def wait_idle(self, timeout: float = 10.0) -> None:
        done = threading.Event()
        threading.Thread(target=lambda: (self._q.join(), done.set()), daemon=True).start()
        if not done.wait(timeout):
            raise TimeoutError("kuyruk boşalmadı")

    def _loop(self) -> None:
        while True:
            job = self._q.get()
            try:
                if job is None:
                    return
                self.process_voice(job)
            except Exception:  # işçi ölmesin
                log.exception("ses işi çöktü: %s", job)
            finally:
                self._q.task_done()

    def process_voice(self, entry_id: str, transcriber: Transcriber | None = None) -> None:
        """Döküm, sonra Drive'a yükleme. Yükleme dökümden bağımsızdır: döküm
        başarısız olsa da asıl ses Drive'a gider."""
        transcriber = transcriber or self.d.transcriber
        with self.db.read() as c:
            row = c.execute("SELECT * FROM entries WHERE id=?", (entry_id,)).fetchone()
        if row is None or row["kind"] != "voice":
            return
        tmp = Path(row["tmp_path"]) if row["tmp_path"] else None

        if row["status"] in ("queued", "transcribing"):
            self._set(entry_id, status="transcribing")
            try:
                if tmp is None or not tmp.exists():
                    raise FileNotFoundError("geçici ses dosyası yok")
                text = transcriber.transcribe(tmp)
                self._set(entry_id, status="done", transcript=text,
                          transcript_kind=transcriber.kind, error=None)
            except Exception as e:
                self._set(entry_id, status="failed", error=f"döküm başarısız: {e}")

        if row["audio_state"] == "local" and tmp is not None and tmp.exists():
            try:
                stored = self.d.store.put(tmp, entry_id, date.fromisoformat(row["day"]))
            except (UploadError, OSError) as e:
                self._set(entry_id, audio_error=str(e))
                return
            # Yükleme doğrulandı: önce durum, sonra geçici kopya silinir.
            self._set(entry_id, audio_state="uploaded", drive_id=stored.drive_id,
                      audio_ref=stored.ref, tmp_path=None, audio_error=None)
            tmp.unlink(missing_ok=True)

    def _set(self, entry_id: str, **fields) -> None:
        cols = ", ".join(f"{k}=?" for k in fields) + ", updated_at=?"
        with self.db.write() as c:
            c.execute(f"UPDATE entries SET {cols} WHERE id=?",
                      (*fields.values(), now_db(), entry_id))

    # ------------------------------------------------------------ konum

    def add_points(self, points: list[dict]) -> dict:
        accepted = dup = 0
        now = now_db()
        with self.db.write() as c:
            for p in points:
                if tl.is_fake(p["lat"], p["lon"]):
                    accepted += 1          # istemci yeniden göndermesin; kayda geçmez
                    continue
                cur = c.execute(
                    "INSERT OR IGNORE INTO points(id, ts, lat, lon, acc, source, speed, received_at)"
                    " VALUES (?,?,?,?,?,?,?,?)",
                    (norm_id(p["id"]), ts_db(p["ts"]), p["lat"], p["lon"], p.get("acc"),
                     p["source"], p.get("speed"), now))
                if cur.rowcount:
                    accepted += 1
                else:
                    dup += 1
        return {"accepted": accepted, "duplicates": dup}

    def add_activities(self, segments: list[dict]) -> dict:
        with self.db.write() as c:
            for s in segments:
                c.execute(
                    'INSERT INTO activities(start, type, "end", confidence) VALUES (?,?,?,?)'
                    ' ON CONFLICT(start, type) DO UPDATE SET "end"=excluded."end",'
                    ' confidence=excluded.confidence',
                    (ts_db(s["start"]), s["type"], ts_db(s["end"]), s["confidence"]))
        return {"accepted": len(segments)}

    # ------------------------------------------------------------ kayıtlar

    def create_entry(self, meta: dict, audio_tmp: Path | None,
                     enqueue: bool = True) -> tuple[dict, bool]:
        """Döner: (Entry, yeni_mi). Aynı kimlik tekrar gelirse mevcut kayıt döner."""
        eid = norm_id(meta["id"])
        with self.db.read() as c:
            if c.execute("SELECT 1 FROM entries WHERE id=?", (eid,)).fetchone():
                if audio_tmp:
                    audio_tmp.unlink(missing_ok=True)
                return self.get_entry(eid), False
        created = meta["created_at"]
        kind = meta["kind"]
        if kind == "voice" and audio_tmp is None:
            raise ApiError(422, "audio_required", "sesli kayıtta `audio` dosyası zorunlu")
        if kind == "text" and not (meta.get("text") or "").strip():
            raise ApiError(422, "text_required", "yazılı kayıtta `text` boş olamaz")
        final_tmp = None
        if kind == "voice":
            final_tmp = self.d.tmp_dir / f"{eid}.m4a"
            shutil.move(str(audio_tmp), final_tmp)
        now = now_db()
        try:
            with self.db.write() as c:
                c.execute(
                    "INSERT INTO entries(id, day, created_at, kind, text, transcript, transcript_kind,"
                    " status, error, duration_s, lat, lon, acc, audio_state, drive_id, audio_ref,"
                    " tmp_path, received_at, updated_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (eid, tl.day_of(created).isoformat(), ts_db(created), kind,
                     meta.get("text") if kind == "text" else None, None, None,
                     "queued" if kind == "voice" else "done", None, meta.get("duration_s"),
                     *((None, None, None) if tl.is_fake(meta.get("lat"), meta.get("lon"))
                       else (meta.get("lat"), meta.get("lon"), meta.get("acc"))),
                     "local" if kind == "voice" else "missing", None, None,
                     str(final_tmp) if final_tmp else None, now, now))
        except Exception:
            if final_tmp:
                final_tmp.unlink(missing_ok=True)
            raise
        if kind == "voice" and enqueue:
            self._q.put(eid)
        return self.get_entry(eid), True

    def _entry_row(self, eid: str):
        with self.db.read() as c:
            row = c.execute("SELECT * FROM entries WHERE id=?", (eid,)).fetchone()
        if row is None:
            raise ApiError(404, "entry_not_found", "kayıt bulunamadı")
        return row

    def _entry_json(self, row, stay_id: str | None) -> dict:
        loc = None
        if row["lat"] is not None and row["lon"] is not None:
            loc = {"lat": row["lat"], "lon": row["lon"], "acc": row["acc"]}
        return {
            "id": row["id"], "day": row["day"], "created_at": iso_db_out(row["created_at"]),
            "kind": row["kind"], "text": row["text"],
            "transcript": row["transcript"], "transcript_kind": row["transcript_kind"],
            "status": row["status"], "error": row["error"], "duration_s": row["duration_s"],
            "audio": {"state": row["audio_state"], "drive_id": row["drive_id"]},
            "location": loc, "stay_id": stay_id,
        }

    def get_entry(self, eid: str) -> dict:
        eid = norm_id(eid)
        row = self._entry_row(eid)
        t = self.timeline(date.fromisoformat(row["day"]))
        stay = next((s.id for s in t.stays if eid in s.entry_ids), None)
        return self._entry_json(row, stay)

    def patch_entry(self, eid: str, body: dict) -> dict:
        eid = norm_id(eid)
        row = self._entry_row(eid)
        if "text" in body:
            if row["kind"] != "text":
                raise ApiError(409, "not_text_entry", "`text` yalnız yazılı kayıtta düzenlenir")
            if not (body["text"] or "").strip():
                raise ApiError(422, "text_required", "`text` boş olamaz")
            self._set(eid, text=body["text"])
        if "transcript" in body:
            if row["kind"] != "voice":
                raise ApiError(409, "not_voice_entry", "döküm yalnız sesli kayıtta düzeltilir")
            self._set(eid, transcript=body["transcript"], transcript_kind="whisper+duzeltildi")
        if "text" not in body and "transcript" not in body:
            raise ApiError(422, "nothing_to_update", "`text` ya da `transcript` gerekli")
        return self.get_entry(eid)

    def audio_source(self, eid: str):
        """Döner: ("path", Path) | ("stream", iterator)."""
        row = self._entry_row(norm_id(eid))
        if row["kind"] != "voice":
            raise ApiError(404, "audio_not_found", "bu kaydın sesi yok")
        if row["audio_state"] == "local" and row["tmp_path"] and Path(row["tmp_path"]).exists():
            return "path", Path(row["tmp_path"])
        if row["audio_state"] == "uploaded" and row["audio_ref"]:
            try:
                src = self.d.store.open(row["audio_ref"])
            except FileNotFoundError as e:
                raise ApiError(404, "audio_not_found", "asıl ses depoda bulunamadı") from e
            return ("path", src) if isinstance(src, Path) else ("stream", src)
        raise ApiError(404, "audio_not_found", "asıl ses yok")

    # ------------------------------------------------------------ türetim

    def _load(self, day: date):
        d0, d1 = tl.day_bounds(day)
        lo, hi = ts_db(d0 - tl.WINDOW_MARGIN), ts_db(d1 + tl.WINDOW_MARGIN)
        with self.db.read() as c:
            pts = [tl.Point(id=r["id"], ts=ts_from_db(r["ts"]), lat=r["lat"], lon=r["lon"],
                            acc=r["acc"], source=r["source"], speed=r["speed"])
                   for r in c.execute("SELECT * FROM points WHERE ts BETWEEN ? AND ? ORDER BY ts",
                                      (lo, hi))]
            acts = [tl.Activity(start=ts_from_db(r["start"]), end=ts_from_db(r["end"]),
                                type=r["type"], confidence=r["confidence"])
                    for r in c.execute('SELECT * FROM activities WHERE "end" >= ? AND start <= ?',
                                       (lo, hi))]
            places = [tl.Place(id=r["id"], name=r["name"], named_by=r["named_by"],
                               lat=r["lat"], lon=r["lon"])
                      for r in c.execute("SELECT * FROM places ORDER BY created_at, id")]
            corr = [tl.Correction(stay_id=r["stay_id"], place_id=r["place_id"],
                                  start=ts_from_db(r["start"]), end=ts_from_db(r["end"]))
                    for r in c.execute("SELECT * FROM stay_corrections")]
            entries = [tl.EntryRef(id=r["id"], created_at=ts_from_db(r["created_at"]))
                       for r in c.execute("SELECT id, created_at FROM entries WHERE day=? AND deleted_at IS NULL",
                                          (day.isoformat(),))]
        return pts, acts, places, corr, entries

    def timeline(self, day: date, now: datetime | None = None) -> tl.DayTimeline:
        now = now or datetime.now(tl.UTC)
        pts, acts, places, corr, entries = self._load(day)
        t = tl.derive_day(day, pts, acts, places, corr, entries, now=now)
        if t.new_places or t.stays:
            with self.db.write() as c:
                for p in t.new_places:
                    c.execute("INSERT OR IGNORE INTO places(id, name, named_by, lat, lon, created_at)"
                              " VALUES (?,?,?,?,?,?)", (p.id, p.name, p.named_by, p.lat, p.lon, now_db()))
                for s in t.stays:
                    c.execute('INSERT OR REPLACE INTO stays_cache(id, day, start, "end", lat, lon, place_id)'
                              " VALUES (?,?,?,?,?,?,?)",
                              (s.id, tl.day_of(s.start).isoformat(), ts_db(s.start), ts_db(s.end),
                               s.lat, s.lon, s.place_id))
        return t

    @staticmethod
    def place_json(p: tl.Place | None) -> dict | None:
        if p is None:
            return None
        return {"id": p.id, "name": p.name, "named_by": p.named_by, "lat": p.lat, "lon": p.lon}

    def _stay_json(self, s: tl.Stay, t: tl.DayTimeline, shots: list | None = None) -> dict:
        # Durakta çekilen fotoğraf sayısı: durak süresinde, durağın 150 m yakınında çekilenler.
        n = sum(1 for ts, lat, lon in shots or ()
                if s.start <= ts <= s.end and tl.haversine_m(s.lat, s.lon, lat, lon) <= tl.STAY_RADIUS_M)
        return {"type": "stay", "id": s.id, "start": iso_out(s.start), "end": iso_out(s.end),
                "place": self.place_json(t.places.get(s.place_id or "")),
                "entry_ids": list(s.entry_ids), "photos": n}

    def _photo_shots(self, day: date) -> list[tuple[datetime, float, float]]:
        d0, d1 = tl.day_bounds(day)
        with self.db.read() as c:
            return [(ts_from_db(r["ts"]), r["lat"], r["lon"]) for r in c.execute(
                "SELECT ts, lat, lon FROM points WHERE source='photo' AND ts >= ? AND ts < ?",
                (ts_db(d0), ts_db(d1))) if not tl.is_fake(r["lat"], r["lon"])]

    def day(self, day_s: str, now: datetime | None = None) -> dict:
        day = parse_day(day_s)
        t = self.timeline(day, now)
        with self.db.read() as c:
            rows = c.execute("SELECT * FROM entries WHERE day=? AND deleted_at IS NULL ORDER BY created_at, id",
                             (day.isoformat(),)).fetchall()
        stay_of = {eid: s.id for s in t.stays for eid in s.entry_ids}
        shots = self._photo_shots(day)
        items = []
        for it in t.items():
            if isinstance(it, tl.Stay):
                items.append(self._stay_json(it, t, shots))
            else:
                items.append({"type": "move", "id": it.id, "start": iso_out(it.start),
                              "end": iso_out(it.end), "mode": it.mode,
                              "distance_m": int(it.distance_m),
                              "path": [[round(a, 6), round(b, 6)] for a, b in it.path],
                              "entry_ids": list(it.entry_ids)})
        grid = []
        for g in t.grid:
            p = t.places.get(g.place_id or "")
            grid.append({"slot": iso_out(g.start), "place_id": g.place_id,
                         "label": p.name if p else None, "moving": g.moving})
        return {"day": day.isoformat(),
                "entries": [self._entry_json(r, stay_of.get(r["id"])) for r in rows],
                "timeline": items, "grid": grid,
                "fields": {"ozet": None, "kisiler": [], "yerler": tl.day_place_names(t),
                           "etiketler": []}}

    def days(self, from_s: str | None, to_s: str | None, now: datetime | None = None) -> dict:
        now = now or datetime.now(tl.UTC)
        to_d = parse_day(to_s) if to_s else tl.day_of(now)
        from_d = parse_day(from_s) if from_s else to_d - timedelta(days=30)
        if from_d > to_d:
            raise ApiError(422, "invalid_range", "`from` `to`'dan sonra olamaz")
        lo, _ = tl.day_bounds(from_d)
        _, hi = tl.day_bounds(to_d)
        with self.db.read() as c:
            entry_rows = c.execute(
                "SELECT * FROM entries WHERE day BETWEEN ? AND ? AND deleted_at IS NULL ORDER BY created_at, id",
                (from_d.isoformat(), to_d.isoformat())).fetchall()
            pt_ts = [ts_from_db(r["ts"]) for r in c.execute(
                "SELECT ts FROM points WHERE ts >= ? AND ts < ?", (ts_db(lo), ts_db(hi)))]
        days: set[date] = {date.fromisoformat(r["day"]) for r in entry_rows}
        days |= {tl.day_of(ts) for ts in pt_ts}
        out = []
        for d in sorted(days, reverse=True):
            rows = [r for r in entry_rows if r["day"] == d.isoformat()]
            first = next((((r["text"] or r["transcript"] or "").strip().splitlines() or [""])[0]
                          for r in rows if (r["text"] or r["transcript"] or "").strip()), None)
            out.append({"day": d.isoformat(), "entry_count": len(rows),
                        "voice_count": sum(1 for r in rows if r["kind"] == "voice"),
                        "first_line": first[:160] if first else None,
                        "places": tl.day_place_names(self.timeline(d, now))})
        return {"days": out}

    # ------------------------------------------------------------ takvim

    def location_days(self, from_s: str, to_s: str) -> dict:
        """Konum verisi olan günler (Osman'ın günü 05:00'te biter; sahte konum sayılmaz)."""
        f, t = parse_day(from_s), parse_day(to_s)
        if t < f:
            raise ApiError(422, "bad_range", "`to`, `from`dan önce olamaz")
        if (t - f).days > 400:
            raise ApiError(422, "range_too_long", "en çok 400 gün")
        lo, hi = ts_db(tl.day_bounds(f)[0]), ts_db(tl.day_bounds(t)[1])
        with self.db.read() as c:
            rows = c.execute("SELECT ts, lat, lon FROM points WHERE ts >= ? AND ts < ?", (lo, hi)).fetchall()
        days = {tl.day_of(ts_from_db(r["ts"])).isoformat() for r in rows if not tl.is_fake(r["lat"], r["lon"])}
        return {"days": sorted(days)}

    # ------------------------------------------------------------ yerler

    def places(self) -> dict:
        with self.db.read() as c:
            rows = c.execute("SELECT * FROM places ORDER BY (name IS NULL), name, created_at").fetchall()
        return {"places": [{"id": r["id"], "name": r["name"], "named_by": r["named_by"],
                            "lat": r["lat"], "lon": r["lon"]} for r in rows]}

    def place_days(self, now: datetime | None = None) -> dict:
        """Her yerin geçtiği günler (yeniden eskiye): bütün günlerin haritası için.

        Kaynak durak önbelleği; konum verisi olup önbellekte durağı olmayan gün bir kez türetilir
        (önbelleği doldurur). Durağı çıkmayan gün bu süreçte hatırlanır, yeniden türetilmez.
        Bugün ve dün her istekte yenilenir (gün sürerken duraklar değişir)."""
        now = now or datetime.now(tl.UTC)
        today = tl.day_of(now)
        with self.db.read() as c:
            hours = [r[0] for r in c.execute("SELECT DISTINCT substr(ts, 1, 13) FROM points")]
            cached = {r[0] for r in c.execute("SELECT DISTINCT day FROM stays_cache")}
        point_days = {tl.day_of(datetime.fromisoformat(h + ":00:00+00:00")) for h in hours}
        fresh = {today, today - timedelta(days=1)}
        for d in sorted(point_days):
            if d in fresh or (d.isoformat() not in cached and d not in self._no_stays):
                if not self.timeline(d, now).stays and d not in fresh:
                    self._no_stays.add(d)
        with self.db.read() as c:
            rows = c.execute("SELECT DISTINCT place_id, day FROM stays_cache"
                             " WHERE place_id IS NOT NULL ORDER BY day DESC").fetchall()
            places = c.execute("SELECT * FROM places").fetchall()
        days: dict[str, list[str]] = {}
        for r in rows:
            days.setdefault(r["place_id"], []).append(r["day"])
        out = [{"id": p["id"], "name": p["name"], "named_by": p["named_by"],
                "lat": p["lat"], "lon": p["lon"], "days": days[p["id"]]}
               for p in places if p["id"] in days]
        out.sort(key=lambda p: p["days"][0], reverse=True)
        return {"places": out}

    def patch_place(self, pid: str, body: dict) -> dict:
        pid = norm_id(pid)
        name = (body.get("name") or "").strip()
        if not name:
            raise ApiError(422, "name_required", "`name` boş olamaz")
        by = "map" if body.get("named_by") == "map" else "osman"
        with self.db.write() as c:
            if by == "map":
                # Harita adı hiçbir adı ezmez: yalnız hâlâ adsız yere yazılır.
                c.execute("UPDATE places SET name=?, named_by='map' WHERE id=? AND name IS NULL", (name, pid))
            else:
                c.execute("UPDATE places SET name=?, named_by='osman' WHERE id=?", (name, pid))
            if c.execute("SELECT 1 FROM places WHERE id=?", (pid,)).fetchone() is None:
                raise ApiError(404, "place_not_found", "yer bulunamadı")
            r = c.execute("SELECT * FROM places WHERE id=?", (pid,)).fetchone()
        return {"id": r["id"], "name": r["name"], "named_by": r["named_by"],
                "lat": r["lat"], "lon": r["lon"]}

    def patch_stay(self, sid: str, body: dict) -> dict:
        sid = norm_id(sid)
        with self.db.read() as c:
            s = c.execute("SELECT * FROM stays_cache WHERE id=?", (sid,)).fetchone()
        if s is None:
            raise ApiError(404, "stay_not_found", "durak bulunamadı (önce günü açın)")
        if body.get("place_id"):
            place_id = norm_id(body["place_id"])
            with self.db.read() as c:
                if not c.execute("SELECT 1 FROM places WHERE id=?", (place_id,)).fetchone():
                    raise ApiError(404, "place_not_found", "yer bulunamadı")
        elif (body.get("name") or "").strip():
            place_id = tl.stable_id("place", "correction", sid, body["name"].strip())
            with self.db.write() as c:
                c.execute("INSERT OR IGNORE INTO places(id, name, named_by, lat, lon, created_at)"
                          " VALUES (?,?,?,?,?,?)",
                          (place_id, body["name"].strip(), "osman", round(s["lat"], 6),
                           round(s["lon"], 6), now_db()))
        else:
            raise ApiError(422, "place_or_name_required", "`place_id` ya da `name` gerekli")
        with self.db.write() as c:
            c.execute('INSERT OR REPLACE INTO stay_corrections(stay_id, place_id, start, "end", created_at)'
                      " VALUES (?,?,?,?,?)", (sid, place_id, s["start"], s["end"], now_db()))
        t = self.timeline(date.fromisoformat(s["day"]))
        st = next((x for x in t.stays if x.id == sid), None)
        if st is None:
            raise ApiError(404, "stay_not_found", "durak yeniden türetmede bulunamadı")
        return self._stay_json(st, t, self._photo_shots(date.fromisoformat(s["day"])))

    # ------------------------------------------------------------ sor

    def ask(self, question: str, day_s: str | None) -> dict:
        if not (question or "").strip():
            raise ApiError(422, "question_required", "`question` boş olamaz")
        day = parse_day(day_s) if day_s else tl.day_of(datetime.now(tl.UTC))
        d = self.day(day.isoformat())
        place_of = {it["id"]: (it["place"] or {}).get("name") for it in d["timeline"] if it["type"] == "stay"}
        ctx = AskContext(
            day=d["day"],
            stays=[{"id": it["id"], "start": it["start"], "end": it["end"],
                    "name": (it["place"] or {}).get("name")}
                   for it in d["timeline"] if it["type"] == "stay"],
            moves=[{"id": it["id"], "start": it["start"], "end": it["end"], "mode": it["mode"],
                    "distance_m": it["distance_m"]} for it in d["timeline"] if it["type"] == "move"],
            entries=[{"id": e["id"], "time": e["created_at"], "kind": e["kind"],
                      "text": e["text"] or e["transcript"], "place": place_of.get(e["stay_id"])}
                     for e in d["entries"]])
        a = self.d.engine.ask(question, ctx)
        return {"answer": a.answer, "sources": a.sources, "engine": a.engine}
