import json
import subprocess
from datetime import date
from pathlib import Path

import pytest

from defter.audiostore import RcloneStore, UploadError, make_store
from defter.engine import AskContext, ClaudeEngine, EngineError, build_prompt, make_engine
from defter.transcribe import TranscriberUnavailable, make_transcriber


class FakeRun:
    def __init__(self, outputs):
        self.outputs = list(outputs)
        self.calls = []

    def __call__(self, cmd, **kw):
        self.calls.append((cmd, kw))
        out = self.outputs.pop(0)
        if isinstance(out, BaseException):
            raise out
        return out


def ok(stdout="", code=0, stderr=""):
    return subprocess.CompletedProcess([], code, stdout=stdout, stderr=stderr)


def test_rclone_spec_parsing():
    s = make_store("rclone:gdrive:OsmanOS/Ses")
    assert isinstance(s, RcloneStore) and s.remote == "gdrive" and s.base == "OsmanOS/Ses"
    with pytest.raises(ValueError):
        make_store("rclone:gdrive")


def test_rclone_command_construction_and_verify(tmp_path: Path):
    f = tmp_path / "a.m4a"
    f.write_bytes(b"x" * 1234)
    eid = "0b6e1a9c-1111-4222-8333-444455556666"
    listing = [{"Name": f"{eid}.m4a", "Size": 1234, "ID": "1AbCdriveid"},
               {"Name": "other.m4a", "Size": 1}]
    run = FakeRun([ok(), ok(json.dumps(listing))])
    s = RcloneStore("gdrive", "OsmanOS/Ses", runner=run)
    stored = s.put(f, eid, date(2026, 11, 12))
    assert run.calls[0][0] == ["rclone", "copyto", str(f), f"gdrive:OsmanOS/Ses/2026/11/{eid}.m4a"]
    assert run.calls[1][0] == ["rclone", "lsjson", "--files-only", "gdrive:OsmanOS/Ses/2026/11"]
    assert stored.drive_id == "1AbCdriveid"
    assert stored.ref == f"gdrive:OsmanOS/Ses/2026/11/{eid}.m4a"
    assert s.cat_cmd(stored.ref) == ["rclone", "cat", stored.ref]


def test_rclone_size_mismatch_and_failure(tmp_path: Path):
    f = tmp_path / "a.m4a"
    f.write_bytes(b"x" * 10)
    eid = "0b6e1a9c-1111-4222-8333-444455556666"
    bad = FakeRun([ok(), ok(json.dumps([{"Name": f"{eid}.m4a", "Size": 9}]))])
    with pytest.raises(UploadError, match="boyut"):
        RcloneStore("g", "OsmanOS/Ses", runner=bad).put(f, eid, date(2026, 11, 12))
    fail = FakeRun([ok(code=1, stderr="quota")])
    with pytest.raises(UploadError, match="copyto"):
        RcloneStore("g", "OsmanOS/Ses", runner=fail).put(f, eid, date(2026, 11, 12))
    assert f.exists()  # doğrulanmadan geçici kopya silinmez (silme serviste, başarıdan sonra)


def test_failed_upload_keeps_temp_copy(client, settings):
    from conftest import H, ist, uid
    from test_api import post_voice

    class Broken:
        def put(self, *a, **k):
            raise UploadError("ağ yok")

        def open(self, ref):
            raise FileNotFoundError(ref)
    client.svc.d.store = Broken()
    eid = uid()
    post_voice(client, eid, ist(2026, 11, 12, 10))
    client.svc.wait_idle()
    e = client.get(f"/v1/entries/{eid}", headers=H).json()
    assert e["status"] == "done" and e["audio"]["state"] == "local"
    assert (settings.tmp_dir / f"{eid}.m4a").exists()
    assert client.get(f"/v1/entries/{eid}/audio", headers=H).status_code == 200


def test_claude_engine_command_and_stdin():
    run = FakeRun([ok("Kadıköy ve Beşiktaş'taydın.")])
    eng = ClaudeEngine(runner=run)
    ctx = AskContext(day="2026-11-12", stays=[{"id": "s", "start": "2026-11-12T09:00:00+03:00",
                                               "end": "2026-11-12T10:00:00+03:00", "name": "Kafe"}],
                     entries=[{"id": "e1", "time": "2026-11-12T09:30:00+03:00", "kind": "voice",
                               "text": "Kahve", "place": "Kafe"}])
    a = eng.ask("Nerelerdeydim?", ctx)
    cmd, kw = run.calls[0]
    assert cmd == ["claude", "-p", "--output-format", "text"]
    assert kw["timeout"] == 240 and "Nerelerdeydim?" in kw["input"] and "[kayıt:e1]" in kw["input"]
    assert "ANTHROPIC_API_KEY" not in kw["env"]
    assert a.engine == "claude" and a.answer.startswith("Kadıköy")
    assert {"kind": "entry", "ref": "e1", "title": "Kahve"} in a.sources


def test_claude_engine_timeout():
    run = FakeRun([subprocess.TimeoutExpired(["claude"], 120)])
    with pytest.raises(EngineError) as ei:
        ClaudeEngine(runner=run).ask("?", AskContext(day="2026-11-12"))
    assert ei.value.code == "engine_timeout"


def test_child_env_strips_api_key(monkeypatch):
    monkeypatch.setenv("ANTHROPIC_API_KEY", "sk-should-not-pass")
    assert "ANTHROPIC_API_KEY" not in ClaudeEngine.child_env()


def test_unknown_adapters_fail_clearly():
    with pytest.raises(EngineError):
        make_engine("hermes")
    with pytest.raises(TranscriberUnavailable):
        make_transcriber("nope")


def test_prompt_has_day_rule():
    assert "05:00" in build_prompt("?", AskContext(day="2026-11-12"))
