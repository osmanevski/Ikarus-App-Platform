"""Ö5 (21 Kas): cevap yazıldıkça akar; iş bloğu ve iç kimlik akışta görünmez, sonda temiz cevap."""
import json

from defter import asking
from defter.engine import ClaudeEngine


def test_visible_prefix_hides_action_block_and_partial_marks():
    assert asking.visible_prefix("Ekleyeyim mi?\n```ikarus-eylem\n{\"kind\"") == "Ekleyeyim mi?\n"
    assert asking.visible_prefix("Bugün sabah [kay") == "Bugün sabah "
    assert asking.visible_prefix("kod ``") == "kod "
    assert asking.visible_prefix("Tamam [not] bitti, devam ediyorum") == "Tamam [not] bitti, devam ediyorum"


class _Engine:
    models = [{"id": "sonnet"}]

    def stream_text(self, question, context, history, model, actions="", images=None, session=None):
        parts = ["Davetiyeyi ", "okudum. ", "[kayıt:abc] ", "Ekleyeyim mi?", "\n```ikarus-", "eylem\n",
                 '{"kind":"event","title":"Nikah","start":"2026-12-06T19:30"}\n```']
        for p in parts:
            yield {"type": "delta", "text": p}
        yield {"type": "result", "text": "".join(parts), "model": "sonnet", "engine": "x"}


def test_ask_stream_events(monkeypatch):
    monkeypatch.setattr(asking, "build_context", lambda *a, **k: ("bağlam", [{"kind": "day", "ref": "gun:2026-11-21", "title": "gün"}]))
    evs = list(asking.ask_stream(None, _Engine(), "davetiye", "2026-11-21", None, "sonnet", None))
    shown = "".join(e["text"] for e in evs if e["type"] == "delta")
    assert "ikarus-eylem" not in shown and "{" not in shown
    done = evs[-1]
    assert done["type"] == "done" and done["actions"][0]["title"] == "Nikah"
    assert "[kayıt" not in done["answer"] and done["answer"].startswith("Davetiyeyi okudum.")


def test_claude_stream_parses_text_deltas_only(monkeypatch):
    lines = [
        {"type": "system", "subtype": "init"},
        {"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "thinking_delta", "thinking": "x"}}},
        {"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": "Mer"}}},
        {"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": "haba"}}},
        {"type": "result", "result": "Merhaba", "session_id": "s1"},
    ]

    class P:
        def __init__(self, cmd, **kw):
            assert "stream-json" in cmd and "--include-partial-messages" in cmd
            self.stdin = type("I", (), {"write": lambda s, x: None, "close": lambda s: None})()
            self.stdout = iter(json.dumps(l) + "\n" for l in lines)
            self.stderr = None
            self.returncode = 0

        def wait(self, timeout=None):
            return 0

    monkeypatch.setattr("defter.engine.subprocess.Popen", P)
    evs = list(ClaudeEngine(binary="claude").stream_text("s", "", [], "sonnet"))
    assert [e["text"] for e in evs if e["type"] == "delta"] == ["Mer", "haba"]
    assert evs[-1]["type"] == "result" and evs[-1]["text"] == "Merhaba" and evs[-1]["session"] == "s1"
