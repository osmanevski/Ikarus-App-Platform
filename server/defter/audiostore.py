"""Asıl ses deposu. Asıl ses Drive'da durur; sunucudaki kopya geçicidir.

- `local:<dizin>`  geliştirme; Drive'ı taklit eder.
- `rclone:<remote>:<yol>`  `rclone copyto` ile yükler, `rclone lsjson` ile boyutu doğrular.

Dosya yolu: `<kök>/YYYY/MM/<id>.m4a` (YYYY/MM kaydın günü, 05:00 kuralıyla).
"""
from __future__ import annotations

import json
import shutil
import subprocess
from dataclasses import dataclass
from datetime import date
from pathlib import Path
from typing import Callable, Iterator, Protocol


class UploadError(RuntimeError):
    pass


@dataclass(frozen=True)
class Stored:
    drive_id: str   # Drive dosya kimliği (rclone) ya da yerel göreli yol
    ref: str        # depo içindeki tam yol; okumak için


class AudioStore(Protocol):
    def put(self, local: Path, entry_id: str, day: date) -> Stored: ...
    def open(self, ref: str) -> Path | Iterator[bytes]: ...


def rel_path(entry_id: str, day: date) -> str:
    return f"{day.year:04d}/{day.month:02d}/{entry_id}.m4a"


class LocalStore:
    def __init__(self, root: Path):
        self.root = Path(root).expanduser()

    def put(self, local: Path, entry_id: str, day: date) -> Stored:
        rel = rel_path(entry_id, day)
        dest = self.root / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp = dest.with_suffix(".part")
        shutil.copyfile(local, tmp)
        tmp.replace(dest)
        if dest.stat().st_size != Path(local).stat().st_size:
            raise UploadError("yerel depoda boyut tutmadı")
        return Stored(drive_id=rel, ref=str(dest))

    def open(self, ref: str) -> Path:
        p = Path(ref)
        if not p.exists():
            raise FileNotFoundError(ref)
        return p


Runner = Callable[[list[str]], subprocess.CompletedProcess]


def _run(cmd: list[str]) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, timeout=600)


class RcloneStore:
    def __init__(self, remote: str, base: str, runner: Runner | None = None,
                 binary: str = "rclone"):
        self.remote = remote
        self.base = base.strip("/")
        self.run = runner or _run
        self.binary = binary

    def remote_path(self, entry_id: str, day: date) -> str:
        return f"{self.remote}:{self.base}/{rel_path(entry_id, day)}"

    def copy_cmd(self, local: Path, entry_id: str, day: date) -> list[str]:
        return [self.binary, "copyto", str(local), self.remote_path(entry_id, day)]

    def lsjson_cmd(self, entry_id: str, day: date) -> list[str]:
        parent = self.remote_path(entry_id, day).rsplit("/", 1)[0]
        return [self.binary, "lsjson", "--files-only", parent]

    def cat_cmd(self, ref: str) -> list[str]:
        return [self.binary, "cat", ref]

    def put(self, local: Path, entry_id: str, day: date) -> Stored:
        size = Path(local).stat().st_size
        r = self.run(self.copy_cmd(local, entry_id, day))
        if r.returncode != 0:
            raise UploadError(f"rclone copyto başarısız: {(r.stderr or '').strip()[:300]}")
        v = self.run(self.lsjson_cmd(entry_id, day))
        if v.returncode != 0:
            raise UploadError(f"rclone lsjson başarısız: {(v.stderr or '').strip()[:300]}")
        try:
            listing = json.loads(v.stdout or "[]")
        except json.JSONDecodeError as e:
            raise UploadError("rclone lsjson çıktısı okunamadı") from e
        name = f"{entry_id}.m4a"
        item = next((x for x in listing if x.get("Name") == name), None)
        if item is None:
            raise UploadError("yüklenen dosya Drive'da görünmüyor")
        if int(item.get("Size", -1)) != size:
            raise UploadError(f"boyut tutmadı: yerel {size}, Drive {item.get('Size')}")
        ref = self.remote_path(entry_id, day)
        return Stored(drive_id=item.get("ID") or ref, ref=ref)

    def open(self, ref: str) -> Iterator[bytes]:
        proc = subprocess.Popen(self.cat_cmd(ref), stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL)

        def gen() -> Iterator[bytes]:
            try:
                assert proc.stdout is not None
                while chunk := proc.stdout.read(64 * 1024):
                    yield chunk
            finally:
                proc.kill()
                proc.wait()
        return gen()


def make_store(spec: str, runner: Runner | None = None) -> AudioStore:
    if spec.startswith("local:"):
        return LocalStore(Path(spec[len("local:"):]))
    if spec.startswith("rclone:"):
        rest = spec[len("rclone:"):]
        if ":" not in rest:
            raise ValueError("DEFTER_AUDIO_STORE biçimi: rclone:<remote>:<yol>")
        remote, base = rest.split(":", 1)
        if not remote or not base:
            raise ValueError("DEFTER_AUDIO_STORE biçimi: rclone:<remote>:<yol>")
        return RcloneStore(remote, base, runner=runner)
    raise ValueError(f"bilinmeyen DEFTER_AUDIO_STORE: {spec!r} (local:<dizin> | rclone:<remote>:<yol>)")
