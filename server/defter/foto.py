"""Fotoğraflar: güne ya da bir kayıt kartına eklenen görseller (v1.8).

Asıl dosya Drive'da durur (Osman, 20 Kas: "Fotolar Drive'da"), sesle aynı yol:
`<depo>/YYYY/MM/<id>.<uzantı>`, üretimde `gdrive:OsmanOS/Foto`. Sunucuda kalanlar:

- **Önizleme** (`<data>/foto-onizleme/<id>.jpg`): istemcinin gönderdiği küçük JPEG; gün
  açılınca ızgara bunu gösterir, Drive'a gidilmez.
- **Gelen kutusu** (`<data>/foto/...`): Drive'a yüklenip boyutu doğrulanana kadar asıl dosya.
  Doğrulanınca silinir; yükleme başarısızsa kalır ve yeniden denenir (fotoğraf kaybolmaz).
- **Önbellek** (`<data>/foto-onbellek/`): tam boy açılınca Drive'dan inen kopya; boyutu sınırlı,
  en eski kullanılan önce düşer.

Depo `local:<dizin>` (geliştirme, test) ya da `rclone:<remote>:<yol>` olabilir; yükleme
`rclone copyto`, doğrulama `rclone lsjson` (boyut), indirme `rclone copyto` ile.
Silme geri alınabilir: satır `deleted_at` alır, dosya Drive'da kalır.
"""
from __future__ import annotations

import json
import logging
import os
import shutil
import subprocess
import threading
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

from .db import Database, now_db
from .service import ApiError, parse_day

log = logging.getLogger("defter.foto")

SCHEMA = """
CREATE TABLE IF NOT EXISTS photos (
  id TEXT PRIMARY KEY, day TEXT NOT NULL, entry_id TEXT, media_type TEXT NOT NULL,
  bytes INTEGER NOT NULL, width INTEGER, height INTEGER, taken_at TEXT,
  path TEXT NOT NULL, created_at TEXT NOT NULL, deleted_at TEXT,
  thumb TEXT, drive_state TEXT NOT NULL DEFAULT 'local', drive_id TEXT, drive_ref TEXT, drive_error TEXT);
CREATE INDEX IF NOT EXISTS photos_day ON photos(day, created_at);
"""
# v1.8 ilk sürümünden (yalnız disk) kalan tabloya eklenecek sütunlar.
MIGRATE = [("thumb", "TEXT"), ("drive_state", "TEXT NOT NULL DEFAULT 'local'"), ("drive_id", "TEXT"),
           ("drive_ref", "TEXT"), ("drive_error", "TEXT")]

MAX_BYTES = 25 * 1024 * 1024
MAX_THUMB_BYTES = 2 * 1024 * 1024
CACHE_LIMIT = 512 * 1024 * 1024
EXT = {"image/jpeg": "jpg", "image/png": "png", "image/heic": "heic", "image/webp": "webp"}


def sniff(head: bytes) -> str | None:
    """Dosyanın gerçek türü (uzantıya ve istemcinin söylediğine güvenilmez)."""
    if head[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if head[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if head[:4] == b"RIFF" and head[8:12] == b"WEBP":
        return "image/webp"
    if head[4:8] == b"ftyp" and head[8:12] in (b"heic", b"heix", b"mif1", b"msf1", b"hevc"):
        return "image/heic"
    return None


def _valid_id(pid: str) -> bool:
    return 8 <= len(pid) <= 64 and all(ch.isalnum() or ch == "-" for ch in pid)


class DriveError(RuntimeError):
    pass


# ---- Drive deposu (sesinkiyle aynı yöntem, uzantı fotoğrafın) ----

Runner = Callable[[list[str]], subprocess.CompletedProcess]


def _run(cmd: list[str]) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, timeout=600)


class LocalDrive:
    """Geliştirme ve test: Drive'ı bir klasörle taklit eder."""

    def __init__(self, root: Path):
        self.root = Path(root).expanduser()

    def put(self, local: Path, rel: str) -> tuple[str, str]:
        dest = self.root / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        part = dest.with_name(dest.name + ".part")
        shutil.copyfile(local, part)
        part.replace(dest)
        if dest.stat().st_size != Path(local).stat().st_size:
            raise DriveError("yerel depoda boyut tutmadı")
        return rel, str(dest)

    def fetch(self, ref: str, dest: Path) -> None:
        src = Path(ref)
        if not src.is_file():
            raise DriveError("fotoğraf depoda yok")
        shutil.copyfile(src, dest)


class RcloneDrive:
    def __init__(self, remote: str, base: str, runner: Runner | None = None, binary: str = "rclone"):
        self.remote = remote
        self.base = base.strip("/")
        self.run = runner or _run
        self.binary = binary

    def path(self, rel: str) -> str:
        return f"{self.remote}:{self.base}/{rel}"

    def put(self, local: Path, rel: str) -> tuple[str, str]:
        size = Path(local).stat().st_size
        ref = self.path(rel)
        r = self.run([self.binary, "copyto", str(local), ref])
        if r.returncode != 0:
            raise DriveError(f"rclone copyto başarısız: {(r.stderr or '').strip()[:300]}")
        parent, name = ref.rsplit("/", 1)
        v = self.run([self.binary, "lsjson", "--files-only", parent])
        if v.returncode != 0:
            raise DriveError(f"rclone lsjson başarısız: {(v.stderr or '').strip()[:300]}")
        try:
            item = next((x for x in json.loads(v.stdout or "[]") if x.get("Name") == name), None)
        except json.JSONDecodeError as e:
            raise DriveError("rclone lsjson çıktısı okunamadı") from e
        if item is None:
            raise DriveError("yüklenen fotoğraf Drive'da görünmüyor")
        if int(item.get("Size", -1)) != size:
            raise DriveError(f"boyut tutmadı: yerel {size}, Drive {item.get('Size')}")
        return item.get("ID") or ref, ref

    def fetch(self, ref: str, dest: Path) -> None:
        r = self.run([self.binary, "copyto", ref, str(dest)])
        if r.returncode != 0 or not dest.is_file():
            raise DriveError(f"rclone indirme başarısız: {(r.stderr or '').strip()[:300]}")


def make_drive(spec: str, runner: Runner | None = None):
    if not spec:
        return None
    if spec.startswith("local:"):
        return LocalDrive(Path(spec[len("local:"):]))
    if spec.startswith("rclone:"):
        remote, _, base = spec[len("rclone:"):].partition(":")
        if not remote or not base:
            raise ValueError("DEFTER_PHOTO_STORE biçimi: rclone:<remote>:<yol>")
        return RcloneDrive(remote, base, runner=runner)
    raise ValueError(f"bilinmeyen DEFTER_PHOTO_STORE: {spec!r} (local:<dizin> | rclone:<remote>:<yol>)")


@dataclass(frozen=True)
class PhotoFile:
    path: Path
    media_type: str


class PhotoStore:
    def __init__(self, db: Database, root: Path, drive=None, thumbs: Path | None = None,
                 cache: Path | None = None, cache_limit: int = CACHE_LIMIT):
        self.db = db
        self.root = Path(root)                       # gelen kutusu (Drive'a gidene kadar)
        self.drive = drive                           # None: dosyalar sunucuda kalır
        self.thumbs = Path(thumbs) if thumbs else self.root.parent / "foto-onizleme"
        self.cache = Path(cache) if cache else self.root.parent / "foto-onbellek"
        self.cache_limit = cache_limit
        self._lock = threading.Lock()
        self._worker: threading.Thread | None = None
        self._again = False
        c = db.connect()
        try:
            c.executescript(SCHEMA)
            have = {r[1] for r in c.execute("PRAGMA table_info(photos)")}
            for col, typ in MIGRATE:
                if col not in have:
                    c.execute(f"ALTER TABLE photos ADD COLUMN {col} {typ}")
            c.commit()
        finally:
            c.close()

    @staticmethod
    def _json(r) -> dict:
        return {"id": r["id"], "day": r["day"], "entry_id": r["entry_id"], "media_type": r["media_type"],
                "bytes": r["bytes"], "width": r["width"], "height": r["height"],
                "taken_at": r["taken_at"], "created_at": r["created_at"]}

    def add(self, meta: dict, tmp: Path, thumb_tmp: Path | None = None) -> tuple[dict, bool]:
        """(fotoğraf, yeni mi). Aynı `id` ile tekrar gönderim mevcut kaydı döner."""
        pid = str(meta.get("id") or "")
        try:
            if not _valid_id(pid):
                raise ApiError(422, "invalid_id", "`id` 8–64 karakter, harf/rakam/tire olmalı")
            day = parse_day(str(meta.get("day") or "")).isoformat()
            entry_id = meta.get("entry_id") or None
            with self.db.read() as c:
                old = c.execute("SELECT * FROM photos WHERE id=?", (pid,)).fetchone()
                if entry_id is not None:
                    e = c.execute("SELECT day FROM entries WHERE id=? AND deleted_at IS NULL", (entry_id,)).fetchone()
                    if e is None:
                        raise ApiError(404, "entry_not_found", "fotoğrafın ekleneceği kayıt yok")
                    day = e["day"]   # kartın günü esastır
            if old is not None:
                return self._json(old), False
            size = tmp.stat().st_size
            with tmp.open("rb") as f:
                media = sniff(f.read(16))
            if media is None:
                raise ApiError(415, "unsupported_image", "yalnız JPEG, PNG, HEIC ya da WebP")
            rel = f"{day[:4]}/{day[5:7]}/{pid}.{EXT[media]}"
            dest = self.root / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            os.replace(tmp, dest)
            thumb = self._keep_thumb(pid, thumb_tmp)
        finally:
            tmp.unlink(missing_ok=True)
            if thumb_tmp is not None:
                thumb_tmp.unlink(missing_ok=True)

        def dim(k):
            v = meta.get(k)
            return int(v) if isinstance(v, (int, float)) and 0 < v < 100_000 else None

        state = "local" if self.drive is not None else "server"
        row = (pid, day, entry_id, media, size, dim("width"), dim("height"),
               meta.get("taken_at") or None, rel, now_db(), thumb, state)
        with self.db.write() as c:
            c.execute("INSERT INTO photos(id, day, entry_id, media_type, bytes, width, height, taken_at,"
                      " path, created_at, thumb, drive_state) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)", row)
            r = c.execute("SELECT * FROM photos WHERE id=?", (pid,)).fetchone()
        self.kick()
        return self._json(r), True

    def _keep_thumb(self, pid: str, thumb_tmp: Path | None) -> str | None:
        """İstemcinin önizlemesi: yalnız makul boyutta JPEG kabul edilir; yoksa önizleme yok."""
        if thumb_tmp is None or not thumb_tmp.is_file():
            return None
        if thumb_tmp.stat().st_size > MAX_THUMB_BYTES:
            return None
        with thumb_tmp.open("rb") as f:
            if sniff(f.read(16)) != "image/jpeg":
                return None
        self.thumbs.mkdir(parents=True, exist_ok=True)
        os.replace(thumb_tmp, self.thumbs / f"{pid}.jpg")
        return f"{pid}.jpg"

    # ---- Drive'a yükleme (arka planda; başarısız olan sonra yeniden denenir) ----

    def kick(self) -> None:
        """Bekleyen yüklemeleri arka planda başlatır; çalışıyorsa bir tur daha ister."""
        if self.drive is None:
            return
        with self._lock:
            if self._worker is not None and self._worker.is_alive():
                self._again = True
                return
            self._worker = threading.Thread(target=self._loop, name="defter-foto-drive", daemon=True)
            self._worker.start()

    def _loop(self) -> None:
        while True:
            self.upload_pending()
            with self._lock:
                if not self._again:
                    return
                self._again = False

    def upload_pending(self) -> int:
        """Gelen kutusundaki fotoğrafları Drive'a yükler; yüklenen sayısını döner."""
        if self.drive is None:
            return 0
        with self.db.read() as c:
            rows = c.execute("SELECT id, path FROM photos WHERE drive_state IN ('local','failed')"
                             " ORDER BY created_at").fetchall()
        done = 0
        for r in rows:
            local = self.root / r["path"]
            if not local.is_file():
                with self.db.write() as c:
                    c.execute("UPDATE photos SET drive_state='failed', drive_error=? WHERE id=?",
                              ("gelen kutusunda dosya yok", r["id"]))
                continue
            try:
                drive_id, ref = self.drive.put(local, r["path"])
            except (DriveError, OSError, subprocess.SubprocessError) as e:
                log.warning("fotoğraf Drive'a yüklenemedi %s: %s", r["id"], e)
                with self.db.write() as c:
                    c.execute("UPDATE photos SET drive_state='failed', drive_error=? WHERE id=?",
                              (str(e)[:300], r["id"]))
                continue
            with self.db.write() as c:
                c.execute("UPDATE photos SET drive_state='uploaded', drive_id=?, drive_ref=?, drive_error=NULL"
                          " WHERE id=?", (drive_id, ref, r["id"]))
            # Drive'da boyutu doğrulandı: gelen kutusundaki kopya önbelleğe geçer, yeni eklenen
            # fotoğraf tam boy açılınca Drive'a gidilmez (ilk indirme ~6 sn ölçüldü, 20 Kas).
            try:
                self.cache.mkdir(parents=True, exist_ok=True)
                os.replace(local, self.cache / local.name)
                self._prune_cache(keep=self.cache / local.name)
            except OSError:
                local.unlink(missing_ok=True)
            done += 1
        return done

    # ---- okuma ----

    def for_day(self, day: str) -> list[dict]:
        with self.db.read() as c:
            rows = c.execute("SELECT * FROM photos WHERE day=? AND deleted_at IS NULL"
                             " ORDER BY COALESCE(taken_at, created_at), id", (day,)).fetchall()
        return [self._json(r) for r in rows]

    def file(self, pid: str, small: bool = False) -> PhotoFile:
        """`small`: önizleme (varsa). Tam boy: gelen kutusu, yoksa önbellek, yoksa Drive'dan indirilir."""
        with self.db.read() as c:
            r = c.execute("SELECT * FROM photos WHERE id=? AND deleted_at IS NULL", (pid,)).fetchone()
        if r is None:
            raise ApiError(404, "photo_not_found", "fotoğraf bulunamadı")
        if small and r["thumb"]:
            t = self.thumbs / r["thumb"]
            if t.is_file():
                return PhotoFile(t, "image/jpeg")
        local = (self.root / r["path"]).resolve()
        if self.root.resolve() in local.parents and local.is_file():
            return PhotoFile(local, r["media_type"])
        if self.drive is None or r["drive_state"] != "uploaded" or not r["drive_ref"]:
            raise ApiError(404, "photo_not_found", "fotoğraf dosyası yok")
        cached = self.cache / Path(r["path"]).name
        if not cached.is_file():
            self.cache.mkdir(parents=True, exist_ok=True)
            part = cached.with_name(cached.name + ".part")
            try:
                self.drive.fetch(r["drive_ref"], part)
                part.replace(cached)
            except (DriveError, OSError, subprocess.SubprocessError) as e:
                part.unlink(missing_ok=True)
                raise ApiError(502, "photo_drive_unavailable", f"fotoğraf Drive'dan alınamadı: {str(e)[:200]}") from e
            self._prune_cache(keep=cached)
        else:
            os.utime(cached)   # son kullanım
        return PhotoFile(cached, r["media_type"])

    def _prune_cache(self, keep: Path) -> None:
        files = [p for p in self.cache.glob("*") if p.is_file() and not p.name.endswith(".part")]
        total = sum(p.stat().st_size for p in files)
        for p in sorted(files, key=lambda p: p.stat().st_mtime):
            if total <= self.cache_limit:
                break
            if p == keep:
                continue
            total -= p.stat().st_size
            p.unlink(missing_ok=True)

    def delete(self, pid: str) -> dict:
        with self.db.write() as c:
            n = c.execute("UPDATE photos SET deleted_at=? WHERE id=? AND deleted_at IS NULL",
                          (now_db(), pid)).rowcount
        if not n:
            raise ApiError(404, "photo_not_found", "fotoğraf bulunamadı")
        return {"id": pid, "deleted": True}

    def restore(self, pid: str) -> dict:
        with self.db.write() as c:
            n = c.execute("UPDATE photos SET deleted_at=NULL WHERE id=?", (pid,)).rowcount
            r = c.execute("SELECT * FROM photos WHERE id=?", (pid,)).fetchone()
        if not n or r is None:
            raise ApiError(404, "photo_not_found", "fotoğraf bulunamadı")
        return self._json(r)

    def count(self) -> int:
        with self.db.read() as c:
            return c.execute("SELECT COUNT(*) FROM photos WHERE deleted_at IS NULL").fetchone()[0]
