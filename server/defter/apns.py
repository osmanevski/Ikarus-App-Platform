"""Sessiz bildirim (Osman, 26 Kas 2026: "Sessiz bildirim okey").

Sesli/yazılı nottaki "hatırlatıcı ekle" işi sunucuda hazırlanınca telefon uygulaması kapalı da
olsa uyandırılır: APNs'e görünmez bir bildirim (`content-available: 1`) gider, iOS uygulamayı
birkaç saniye arka planda çalıştırır, uygulama bekleyen işleri EventKit'le yazar.

Bağımlılık eklenmez: JWT (ES256) `openssl` ile imzalanır, HTTP/2 isteğini `curl` atar. Anahtar ve
JWT komut satırına yazılmaz (curl ayarları stdin'den).

Ortam (`/etc/defter/apns.env`):
  DEFTER_APNS_KEY     .p8 dosyasının yolu (yalnız defter kullanıcısı okur)
  DEFTER_APNS_KEY_ID  Apple'daki anahtar kimliği (10 karakter)
  DEFTER_APNS_TEAM    Apple takım kimliği (10 karakter)
  DEFTER_APNS_TOPIC   uygulama kimliği (öntanımlı com.osmanevski.defter)
Anahtar yoksa gönderici kapalıdır; telefon işleri yine açılışta alır.
"""
from __future__ import annotations

import base64
import json
import logging
import os
import re
import subprocess
import threading
import time
from pathlib import Path

from .db import Database, now_db

log = logging.getLogger("defter.apns")

SCHEMA = """
CREATE TABLE IF NOT EXISTS push_cihaz (
  token TEXT PRIMARY KEY, ortam TEXT NOT NULL, updated_at TEXT NOT NULL);
"""

HOSTS = {"sandbox": "https://api.sandbox.push.apple.com", "production": "https://api.push.apple.com"}
TOKEN_RE = re.compile(r"^[0-9a-f]{64,200}$")
JWT_TTL = 40 * 60          # Apple: 20–60 dk arası yenilenmeli
GONE = {"BadDeviceToken", "Unregistered", "DeviceTokenNotForTopic"}


def _b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def der_to_raw(der: bytes, size: int = 32) -> bytes:
    """openssl'in DER (SEQUENCE{INTEGER r, INTEGER s}) imzasını JWS'in r||s biçimine çevirir."""
    if len(der) < 8 or der[0] != 0x30:
        raise ValueError("DER imza değil")
    i = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    parts = []
    for _ in range(2):
        if der[i] != 0x02:
            raise ValueError("DER tamsayı değil")
        n = der[i + 1]
        v = der[i + 2:i + 2 + n].lstrip(b"\x00")
        if len(v) > size:
            raise ValueError("DER tamsayı uzun")
        parts.append(v.rjust(size, b"\x00"))
        i += 2 + n
    return parts[0] + parts[1]


class Apns:
    def __init__(self, db: Database, env: dict[str, str] | None = None, runner=subprocess.run):
        env = dict(os.environ if env is None else env)
        self.db = db
        self.key = Path(env["DEFTER_APNS_KEY"]).expanduser() if env.get("DEFTER_APNS_KEY", "").strip() else None
        self.key_id = env.get("DEFTER_APNS_KEY_ID", "").strip()
        self.team = env.get("DEFTER_APNS_TEAM", "").strip()
        self.topic = env.get("DEFTER_APNS_TOPIC", "com.osmanevski.defter").strip()
        self.run = runner
        self._jwt: tuple[str, float] | None = None
        self._lock = threading.Lock()
        c = db.connect()
        try:
            c.executescript(SCHEMA)
        finally:
            c.close()

    @property
    def enabled(self) -> bool:
        return bool(self.key and self.key_id and self.team and self.key.exists())

    # ------------------------------------------------------------ cihazlar

    def register(self, token: str, ortam: str) -> dict:
        token = token.strip().lower()
        if not TOKEN_RE.match(token) or ortam not in HOSTS:
            raise ValueError("geçersiz cihaz anahtarı")
        with self.db.write() as c:
            c.execute("INSERT OR REPLACE INTO push_cihaz(token, ortam, updated_at) VALUES (?,?,?)",
                      (token, ortam, now_db()))
        return {"ok": True, "enabled": self.enabled}

    def devices(self) -> list[tuple[str, str]]:
        with self.db.read() as c:
            return [(r["token"], r["ortam"]) for r in c.execute("SELECT token, ortam FROM push_cihaz")]

    def _forget(self, token: str) -> None:
        with self.db.write() as c:
            c.execute("DELETE FROM push_cihaz WHERE token = ?", (token,))

    # ------------------------------------------------------------ gönderim

    def _token(self) -> str:
        with self._lock:
            if self._jwt and time.time() - self._jwt[1] < JWT_TTL:
                return self._jwt[0]
            now = int(time.time())
            head = _b64(json.dumps({"alg": "ES256", "kid": self.key_id}, separators=(",", ":")).encode())
            body = _b64(json.dumps({"iss": self.team, "iat": now}, separators=(",", ":")).encode())
            signing = f"{head}.{body}".encode()
            r = self.run(["openssl", "dgst", "-sha256", "-sign", str(self.key)],
                         input=signing, capture_output=True, timeout=10)
            if r.returncode != 0:
                raise RuntimeError("openssl imzalayamadı")
            jwt = f"{head}.{body}.{_b64(der_to_raw(r.stdout))}"
            self._jwt = (jwt, now)
            return jwt

    def _send(self, token: str, ortam: str) -> tuple[int, str]:
        cfg = "\n".join([
            f'url = "{HOSTS[ortam]}/3/device/{token}"',
            "http2", "silent", "show-error", 'request = "POST"', "max-time = 15",
            f'header = "authorization: bearer {self._token()}"',
            'header = "apns-push-type: background"',
            'header = "apns-priority: 5"',
            f'header = "apns-topic: {self.topic}"',
            'data = "{\\"aps\\":{\\"content-available\\":1}}"',
            'write-out = "\\n%{http_code}"',
        ])
        r = self.run(["curl", "-K", "-"], input=cfg.encode(), capture_output=True, timeout=20)
        out = r.stdout.decode(errors="replace").rsplit("\n", 1)
        code = int(out[-1]) if out[-1].strip().isdigit() else 0
        reason = ""
        if len(out) > 1 and out[0].strip():
            try:
                reason = json.loads(out[0]).get("reason", "")
            except ValueError:
                reason = out[0][:100]
        return code, reason

    def wake(self) -> dict:
        """Kayıtlı bütün cihazlara sessiz bildirim; ölü anahtarları siler."""
        stats = {"sent": 0, "failed": 0, "forgotten": 0}
        if not self.enabled:
            return stats
        for token, ortam in self.devices():
            try:
                code, reason = self._send(token, ortam)
            except Exception:  # noqa: BLE001
                log.exception("apns gönderimi")
                stats["failed"] += 1
                continue
            if code == 200:
                stats["sent"] += 1
            elif reason in GONE or code == 410:
                self._forget(token)
                stats["forgotten"] += 1
            else:
                log.warning("apns %s: %s", code, reason)
                stats["failed"] += 1
        return stats
