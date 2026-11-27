"""Ö6: sohbet başına açık süreç; ilk soruda tam istem, sonra yalnız soru, bağlam değişirse yenisi."""
import pytest

from defter import engine as eng, sicak


class FakeSession:
    made = []

    def __init__(self, cmd, env, tmp, model):
        self.cmd, self.tmp, self.model = cmd, tmp, model
        self.lock = __import__("threading").Lock()
        self.used, self.ctx_sig, self.turns, self.images = __import__('time').monotonic(), None, 0, 0
        self.sent = []
        self.fail = False
        FakeSession.made.append(self)

    def alive(self):
        return True

    def close(self):
        pass

    def turn(self, text, timeout):
        if self.fail:
            raise RuntimeError("süreç kapandı")
        self.sent.append(text)
        self.turns += 1
        yield {"type": "delta", "text": "Ta"}
        yield {"type": "result", "text": "Tamam", "session": "s"}


@pytest.fixture
def e(monkeypatch):
    FakeSession.made = []
    monkeypatch.setattr(sicak, "WarmSession", FakeSession)
    return eng.ClaudeEngine(binary="claude", warm=True)


def test_first_full_then_only_question(e):
    list(e.stream_text("ilk soru", "BAĞLAM-A", [], "sonnet", "İŞ", session="c1"))
    list(e.stream_text("ikinci soru", "BAĞLAM-A", [], "sonnet", "İŞ", session="c1"))
    s = FakeSession.made[0]
    assert len(FakeSession.made) == 1
    assert "BAĞLAM-A" in s.sent[0] and "İŞ" in s.sent[0] and "ilk soru" in s.sent[0]
    assert "BAĞLAM-A" not in s.sent[1] and s.sent[1].endswith("ikinci soru")
    assert "--input-format" in s.cmd and any(a.startswith("Read(") for a in s.cmd)


def test_context_change_is_resent(e):
    list(e.stream_text("a", "BAĞLAM-A", [], "sonnet", session="c1"))
    list(e.stream_text("b", "BAĞLAM-B", [], "sonnet", session="c1"))
    assert "BAĞLAM-B" in FakeSession.made[0].sent[1] and "güncellendi" in FakeSession.made[0].sent[1]


def test_model_change_opens_new_session(e):
    list(e.stream_text("a", "X", [], "sonnet", session="c1"))
    list(e.stream_text("b", "X", [], "opus", session="c1"))
    assert [s.model for s in FakeSession.made] == ["sonnet", "opus"]


def test_dead_session_falls_back_to_cold(e, monkeypatch):
    list(e.stream_text("a", "X", [], "sonnet", session="c1"))
    FakeSession.made[0].fail = True
    monkeypatch.setattr(e, "_stream_cold", lambda *a, **k: iter([{"type": "result", "text": "soğuk"}]))
    out = list(e.stream_text("b", "X", [], "sonnet", session="c1"))
    assert out[-1]["text"] == "soğuk" and "c1" not in e.warm.sessions


def test_no_conversation_uses_cold(e, monkeypatch):
    monkeypatch.setattr(e, "_stream_cold", lambda *a, **k: iter([{"type": "result", "text": "soğuk"}]))
    assert list(e.stream_text("a", "X", [], "sonnet"))[-1]["text"] == "soğuk" and not FakeSession.made


def test_pool_caps_sessions(e):
    for i in range(sicak.MAX_SESSIONS + 2):
        list(e.stream_text("a", "X", [], "sonnet", session=f"c{i}"))
    assert len(e.warm.sessions) == sicak.MAX_SESSIONS


def test_hermes_tool_wiring(monkeypatch, tmp_path):
    monkeypatch.delenv("DEFTER_HERMES_KEY", raising=False)
    assert eng.hermes_flags(str(tmp_path), "c") == []
    monkeypatch.setenv("DEFTER_HERMES_KEY", "k")
    f = eng.hermes_flags(str(tmp_path), "c1")
    cfg = __import__("json").loads((tmp_path / "mcp.json").read_text())
    assert f[:1] == ["--mcp-config"] and "--strict-mcp-config" in f
    assert cfg["mcpServers"]["hermes"]["env"]["DEFTER_HERMES_SESSION"] == "ikarus-app-c1"
    cmd = eng.ClaudeEngine(binary="claude").warm_command("sonnet", str(tmp_path), "c1")
    tools = cmd[cmd.index("--allowedTools") + 1: cmd.index("--allowedTools") + 3]
    assert tools[1] == eng.HERMES_TOOL and cmd.count("--allowedTools") == 1


def test_tool_status_event():
    e = {"type": "stream_event", "event": {"type": "content_block_start",
                                           "content_block": {"type": "tool_use", "name": "mcp__hermes__hermes"}}}
    assert eng.tool_status(e)["type"] == "status"


def test_hermes_mcp_protocol(monkeypatch):
    from defter import hermes_mcp as h
    assert h.handle({"id": 1, "method": "tools/list"})["result"]["tools"][0]["name"] == "hermes"
    assert h.handle({"method": "notifications/initialized"}) is None
    monkeypatch.setattr(h, "call_hermes", lambda t: "çalıyor: X")
    r = h.handle({"id": 2, "method": "tools/call", "params": {"name": "hermes", "arguments": {"gorev": "ne çalıyor"}}})
    assert r["result"]["content"][0]["text"] == "çalıyor: X"
