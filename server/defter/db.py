"""SQLite deposu (stdlib, WAL). İçeride zamanlar UTC, sabit genişlikli ISO metin."""
from __future__ import annotations

import sqlite3
import threading
from contextlib import contextmanager
from datetime import datetime
from pathlib import Path
from typing import Iterator

from .timeline import UTC

SCHEMA = """
CREATE TABLE IF NOT EXISTS points (
  id TEXT PRIMARY KEY, ts TEXT NOT NULL, lat REAL NOT NULL, lon REAL NOT NULL,
  acc REAL, source TEXT NOT NULL, speed REAL, received_at TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS points_ts ON points(ts);

CREATE TABLE IF NOT EXISTS activities (
  start TEXT NOT NULL, type TEXT NOT NULL, "end" TEXT NOT NULL,
  confidence TEXT NOT NULL, PRIMARY KEY (start, type));

CREATE TABLE IF NOT EXISTS entries (
  id TEXT PRIMARY KEY, day TEXT NOT NULL, created_at TEXT NOT NULL,
  kind TEXT NOT NULL, text TEXT, transcript TEXT, transcript_kind TEXT,
  status TEXT NOT NULL, error TEXT, duration_s REAL,
  lat REAL, lon REAL, acc REAL,
  audio_state TEXT NOT NULL, drive_id TEXT, audio_ref TEXT, tmp_path TEXT,
  audio_error TEXT, received_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT);
CREATE INDEX IF NOT EXISTS entries_day ON entries(day, created_at);

CREATE TABLE IF NOT EXISTS places (
  id TEXT PRIMARY KEY, name TEXT, named_by TEXT, lat REAL NOT NULL, lon REAL NOT NULL,
  created_at TEXT NOT NULL);

CREATE TABLE IF NOT EXISTS stay_corrections (
  stay_id TEXT PRIMARY KEY, place_id TEXT NOT NULL, start TEXT NOT NULL,
  "end" TEXT NOT NULL, created_at TEXT NOT NULL);

-- Türetilmiş önbellek; silinebilir, ham noktalardan yeniden kurulur.
CREATE TABLE IF NOT EXISTS stays_cache (
  id TEXT PRIMARY KEY, day TEXT NOT NULL, start TEXT NOT NULL, "end" TEXT NOT NULL,
  lat REAL NOT NULL, lon REAL NOT NULL, place_id TEXT);
"""


def ts_db(dt: datetime) -> str:
    return dt.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%S.%f+00:00")


def ts_from_db(s: str) -> datetime:
    return datetime.fromisoformat(s)


def now_db() -> str:
    return ts_db(datetime.now(UTC))


class Database:
    def __init__(self, path: Path):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._write_lock = threading.Lock()
        with self.connect() as c:
            c.execute("PRAGMA journal_mode=WAL")
            c.executescript(SCHEMA)
            # v1.3: kayıt kartı silme (geri alınabilir). Eski veritabanına sütun eklenir.
            if "deleted_at" not in {r["name"] for r in c.execute("PRAGMA table_info(entries)")}:
                c.execute("ALTER TABLE entries ADD COLUMN deleted_at TEXT")

    def connect(self) -> sqlite3.Connection:
        c = sqlite3.connect(self.path, timeout=30, check_same_thread=False)
        c.row_factory = sqlite3.Row
        c.execute("PRAGMA busy_timeout=30000")
        c.execute("PRAGMA foreign_keys=ON")
        return c

    @contextmanager
    def read(self) -> Iterator[sqlite3.Connection]:
        c = self.connect()
        try:
            yield c
        finally:
            c.close()

    @contextmanager
    def write(self) -> Iterator[sqlite3.Connection]:
        with self._write_lock:
            c = self.connect()
            try:
                c.execute("BEGIN IMMEDIATE")
                yield c
                c.execute("COMMIT")
            except BaseException:
                c.execute("ROLLBACK")
                raise
            finally:
                c.close()
