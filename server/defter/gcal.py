"""Google Takvim'e sunucudan yazma (21 Kas, Osman). Cihazdaki "Ekle" EventKit'le yazar (anında,
Apple senkronuyla Google'a gider); bu yol cihazın olmadığı işler içindir (Hermes, Telegram, gece
işleri). Kural: bir iş tek yoldan yazılır.

- `gws` CLI'ı, Defter kullanıcısının kendi kopyası (`~/.config/gws`, dosya anahtarlığı).
- Varsayılan takvim "Kişisel" (genel işler, 10 Eyl 2026).
- Çift yazma yok: etkinlik kimliği işin anahtarından türer; aynı anahtarla ikinci ekleme
  Google'da 409 verir, var olan etkinlik döner.
- Başarı yalnız Google'dan geri okununca (26 Ağu dersi: "ekledim" deyip yazmamak).
"""
from __future__ import annotations

import base64
import hashlib
import json
import os
import subprocess
from datetime import datetime, timedelta
from typing import Callable

from .service import ApiError

GWS_BIN = os.environ.get("DEFTER_GWS_BIN", "/usr/local/bin/gws")
DEFAULT_CALENDAR = "Kişisel"
TZ = "Europe/Istanbul"

Runner = Callable[[list[str]], subprocess.CompletedProcess]


def event_id(key: str) -> str:
    """Google'ın kabul ettiği kimlik (base32hex: 0-9a-v, 5–1024): işin anahtarından, sabit."""
    digest = hashlib.sha1(("ikarus:" + key).encode()).digest()
    return "ik" + base64.b32hexencode(digest).decode().lower().rstrip("=")


def _default_runner(args: list[str]) -> subprocess.CompletedProcess:
    env = os.environ.copy()
    env["GOOGLE_WORKSPACE_CLI_KEYRING_BACKEND"] = "file"
    return subprocess.run([GWS_BIN, *args], text=True, capture_output=True, timeout=45, check=False, env=env)


class GoogleCalendar:
    def __init__(self, runner: Runner | None = None):
        self.run = runner or _default_runner
        self._ids: dict[str, str] = {}

    def _call(self, args: list[str]) -> dict:
        r = self.run(args)
        out = (r.stdout or "").strip()
        if r.returncode != 0:
            detail = ((r.stderr or "") + "\n" + out).strip().splitlines()
            msg = detail[-1][:300] if detail else "Google Takvim işlemi başarısız"
            raise ApiError(409 if ("409" in msg or "already exists" in msg.lower()) else 502,
                           "gcal_conflict" if ("409" in msg or "already exists" in msg.lower()) else "gcal_failed", msg)
        start = out.find("{")
        return json.loads(out[start:]) if start >= 0 else {}

    def calendar_id(self, name: str) -> str:
        if name in self._ids:
            return self._ids[name]
        d = self._call(["calendar", "calendarList", "list", "--params", json.dumps({"minAccessRole": "writer"})])
        for c in d.get("items", []):
            self._ids[c.get("summary", "")] = c["id"]
        if name not in self._ids:
            raise ApiError(404, "gcal_calendar_not_found", f"yazılabilir takvim yok: {name}")
        return self._ids[name]

    def get(self, cal: str, eid: str) -> dict:
        return self._call(["calendar", "events", "get", "--params", json.dumps({"calendarId": cal, "eventId": eid})])

    def add_event(self, title: str, start: str, end: str | None = None, location: str | None = None,
                  key: str | None = None, calendar: str | None = None, notes: str | None = None) -> dict:
        title = (title or "").strip()
        if not title:
            raise ApiError(422, "title_required", "başlık gerekli")
        try:
            s = datetime.fromisoformat(start)
        except (TypeError, ValueError):
            raise ApiError(422, "start_invalid", "`start` YYYY-MM-DDTHH:MM olmalı") from None
        e = datetime.fromisoformat(end) if end else s + timedelta(hours=1)
        if e <= s:
            e = s + timedelta(hours=1)
        cal = self.calendar_id(calendar or DEFAULT_CALENDAR)
        eid = event_id(key or f"{title}|{s.isoformat()}")
        body = {"id": eid, "summary": title[:500],
                "start": {"dateTime": s.strftime("%Y-%m-%dT%H:%M:%S"), "timeZone": TZ},
                "end": {"dateTime": e.strftime("%Y-%m-%dT%H:%M:%S"), "timeZone": TZ},
                "description": (notes or "İkarus")[:4000]}
        if location:
            body["location"] = location.strip()[:4000]
        existed = False
        try:
            self._call(["calendar", "events", "insert",
                        "--params", json.dumps({"calendarId": cal, "sendUpdates": "none"}),
                        "--json", json.dumps(body, ensure_ascii=False)])
        except ApiError as err:
            if err.code != "gcal_conflict":
                raise
            existed = True
        got = self.get(cal, eid)   # başarı yalnız geri okununca
        if got.get("id") != eid or got.get("status") == "cancelled":
            raise ApiError(502, "gcal_not_verified", "etkinlik yazıldı görünmüyor (geri okuma tutmadı)")
        return {"ok": True, "existed": existed, "event_id": eid, "calendar": calendar or DEFAULT_CALENDAR,
                "link": got.get("htmlLink"), "title": got.get("summary"),
                "start": (got.get("start") or {}).get("dateTime")}
