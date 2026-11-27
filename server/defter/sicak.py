"""Ö6 (21 Kas): sohbet başına açık `claude -p` süreci. İlk soruda tam istem (talimat + bağlam + soru)
gider; sonraki sorularda yalnız soru (bağlam değiştiyse yenisi). Süreç açık kaldığı için açılış
maliyeti yok, uzun bağlam önbellekte kalır: ölçüm 21 Kas, ilk kelime 1,56 sn → 0,54 sn.

Sınırlar: 15 dk boş kalan süreç kapanır, en çok 4 süreç (en eskisi kapanır), tur süresi sınırlı,
süreç ölürse soru sıfırdan (soğuk) sorulur. Fotoğraflar sürecin kendi geçici klasörüne kopyalanır;
model yalnız orayı okuyabilir.
"""
from __future__ import annotations

import hashlib
import json
import shutil
import subprocess
import tempfile
import threading
import time
from pathlib import Path

IDLE_S = 15 * 60
MAX_SESSIONS = 4


class WarmSession:
    def __init__(self, cmd: list[str], env: dict, tmp: str, model: str):
        self.tmp = tmp
        self.model = model
        self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.DEVNULL, text=True, bufsize=1, env=env)
        self.lock = threading.Lock()
        self.used = time.monotonic()
        self.ctx_sig: str | None = None
        self.turns = 0
        self.images = 0

    def alive(self) -> bool:
        return self.proc.poll() is None

    def close(self) -> None:
        try:
            if self.proc.stdin:
                self.proc.stdin.close()
            self.proc.terminate()
            self.proc.wait(timeout=5)
        except Exception:
            try:
                self.proc.kill()
            except Exception:
                pass
        shutil.rmtree(self.tmp, ignore_errors=True)

    def turn(self, text: str, timeout: float):
        """Bir soru: delta'lar, sonda result olayı. Süre aşılırsa ya da süreç düşerse RuntimeError."""
        self.used = time.monotonic()
        self.proc.stdin.write(json.dumps({"type": "user", "message": {"role": "user", "content": text}},
                                         ensure_ascii=False) + "\n")
        self.proc.stdin.flush()
        deadline = time.monotonic() + timeout
        for line in self.proc.stdout:
            if time.monotonic() > deadline:
                raise TimeoutError("tur süresi aşıldı")
            try:
                e = json.loads(line)
            except ValueError:
                continue
            from .engine import tool_status
            st = tool_status(e)
            if st:
                yield st
            if e.get("type") == "stream_event":
                ev = e.get("event") or {}
                d = ev.get("delta") or {}
                if ev.get("type") == "content_block_delta" and d.get("type") == "text_delta" and d.get("text"):
                    yield {"type": "delta", "text": d["text"]}
            elif e.get("type") == "result":
                self.turns += 1
                self.used = time.monotonic()
                if e.get("is_error"):
                    raise RuntimeError(str(e.get("result") or "motor hata verdi")[:300])
                yield {"type": "result", "text": (e.get("result") or "").strip(), "session": e.get("session_id")}
                return
        raise RuntimeError("süreç kapandı")


class WarmPool:
    def __init__(self):
        self.sessions: dict[str, WarmSession] = {}
        self.lock = threading.Lock()

    def reap(self) -> None:
        now = time.monotonic()
        with self.lock:
            for k, s in list(self.sessions.items()):
                if not s.alive() or (now - s.used > IDLE_S and not s.lock.locked()):
                    s.close()
                    del self.sessions[k]

    def get(self, key: str, model: str, make) -> tuple[WarmSession, bool]:
        """(oturum, yeni mi). Model değiştiyse ya da süreç öldüyse yenisi açılır."""
        self.reap()
        with self.lock:
            s = self.sessions.get(key)
            if s and (s.model != model or not s.alive()):
                s.close()
                del self.sessions[key]
                s = None
            if s:
                return s, False
            while len(self.sessions) >= MAX_SESSIONS:
                old = min(self.sessions, key=lambda k: self.sessions[k].used)
                self.sessions.pop(old).close()
            tmp = tempfile.mkdtemp(prefix="ikarus-sohbet-")
            s = make(tmp)
            self.sessions[key] = s
            return s, True

    def drop(self, key: str) -> None:
        with self.lock:
            s = self.sessions.pop(key, None)
        if s:
            s.close()


def ctx_signature(context: str) -> str:
    return hashlib.sha1((context or "").encode()).hexdigest()


def copy_images(tmp: str, images, start: int) -> list[tuple[str, str]]:
    out = []
    for i, (src, label) in enumerate(images or [], start + 1):
        dst = Path(tmp) / f"{i}{Path(src).suffix.lower() or '.jpg'}"
        shutil.copyfile(src, dst)
        out.append((str(dst), label))
    return out
