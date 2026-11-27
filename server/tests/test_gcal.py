"""Sunucudan Google Takvim'e yazma: tek kimlik, çift yazma yok, geri okuma şart."""
import json
import re
import subprocess

import pytest

from defter.gcal import GoogleCalendar, event_id
from defter.service import ApiError


class FakeGws:
    def __init__(self):
        self.events: dict[str, dict] = {}
        self.calls: list[list[str]] = []

    def __call__(self, args):
        self.calls.append(args)

        def ok(d):
            return subprocess.CompletedProcess(args, 0, "Using keyring backend: file\n" + json.dumps(d), "")
        if args[:3] == ["calendar", "calendarList", "list"]:
            return ok({"items": [{"summary": "Dersler", "id": "p"}, {"summary": "Kişisel", "id": "k@g"}]})
        if args[:3] == ["calendar", "events", "insert"]:
            body = json.loads(args[args.index("--json") + 1])
            if body["id"] in self.events:
                return subprocess.CompletedProcess(args, 1, "", "error 409: The requested identifier already exists.")
            self.events[body["id"]] = {**body, "htmlLink": "https://cal/x", "status": "confirmed"}
            return ok(self.events[body["id"]])
        if args[:3] == ["calendar", "events", "get"]:
            eid = json.loads(args[args.index("--params") + 1])["eventId"]
            if eid not in self.events:
                return subprocess.CompletedProcess(args, 1, "", "404 Not Found")
            return ok(self.events[eid])
        raise AssertionError(args)


def test_event_id_is_valid_base32hex_and_stable():
    a, b = event_id("x|2026-12-06T19:30"), event_id("x|2026-12-06T19:30")
    assert a == b and re.fullmatch(r"[0-9a-v]{5,1024}", a)
    assert event_id("y") != a


def test_add_event_to_kisisel_and_verify():
    g = FakeGws()
    r = GoogleCalendar(runner=g).add_event("Ece & Mert Nikahı", "2026-12-06T19:30",
                                           location="Örnek Düğün Salonu", key="k1")
    assert r["ok"] and not r["existed"] and r["calendar"] == "Kişisel"
    ins = next(c for c in g.calls if c[:3] == ["calendar", "events", "insert"])
    assert json.loads(ins[ins.index("--params") + 1])["calendarId"] == "k@g"
    body = json.loads(ins[ins.index("--json") + 1])
    assert body["end"]["dateTime"] == "2026-12-06T20:30:00" and body["location"] == "Örnek Düğün Salonu"


def test_same_key_twice_does_not_duplicate():
    g = FakeGws()
    cal = GoogleCalendar(runner=g)
    cal.add_event("A", "2026-12-06T19:30", key="k1")
    r = cal.add_event("A", "2026-12-06T19:30", key="k1")
    assert r["existed"] and len(g.events) == 1


def test_bad_input_rejected():
    cal = GoogleCalendar(runner=FakeGws())
    with pytest.raises(ApiError):
        cal.add_event("", "2026-12-06T19:30")
    with pytest.raises(ApiError):
        cal.add_event("A", "yarın")
    with pytest.raises(ApiError):
        cal.add_event("A", "2026-12-06T19:30", calendar="Yok")
