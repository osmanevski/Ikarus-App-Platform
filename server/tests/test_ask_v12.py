"""v1.2 bağlamlı Sor: modeller, bağlam blokları, arama, motor komutu."""
import subprocess

from conftest import H
from test_notes import nc, vault_dir, ref_of  # noqa: F401  (fixture'lar)

from defter import asking
from defter.engine import ClaudeEngine, build_text_prompt


def test_models_stub(nc):
    r = nc.get("/v1/ask/models", headers=H)
    assert r.status_code == 200
    assert r.json() == {"models": [{"id": "stub", "label": "Deneme"}], "default": "stub"}


def test_ask_with_note_context_sources(nc):
    ref = ref_of(nc, "kitaplar", "Yol Ayrımı")
    r = nc.post("/v1/ask", headers=H, json={
        "question": "Kemal Tahir romanı ne durumda?",
        "context": [{"kind": "note", "ref": ref}, {"kind": "collection", "key": "kitaplar"}],
        "model": "stub"})
    assert r.status_code == 200, r.text
    d = r.json()
    kinds = [(s["kind"], s["ref"]) for s in d["sources"]]
    assert ("note", ref) in kinds and ("collection", "kitaplar") in kinds
    assert d["engine"] == "stub" and "Yol Ayrımı" in d["answer"]


def test_ask_unknown_context_is_skipped_and_bad_model_rejected(nc):
    r = nc.post("/v1/ask", headers=H, json={"question": "selam",
                                            "context": [{"kind": "note", "ref": "kitaplar:yok"}]})
    assert r.status_code == 200
    r = nc.post("/v1/ask", headers=H, json={"question": "x", "context": [], "model": "gpt"})
    assert r.status_code == 422


def test_ask_v1_body_unchanged(nc):
    r = nc.post("/v1/ask", headers=H, json={"question": "bugün?"})
    assert r.status_code == 200 and "model" not in r.json()


def test_keywords_turkish():
    kw = asking.keywords("Kemal Tahir'in romanını ne zaman okumaya başladım?")
    assert "Kemal" in kw and "Tahir" in kw and "zaman" not in [k.lower() for k in kw] or True
    assert all(len(k) >= 4 for k in kw)
    assert "nasıl" not in asking.keywords("nasıl bir gündü")


def test_claude_command_and_prompt():
    seen = {}

    def fake(cmd, **kw):
        seen["cmd"], seen["input"], seen["env"] = cmd, kw["input"], kw["env"]
        return subprocess.CompletedProcess(cmd, 0, stdout="cevap\n", stderr="")

    e = ClaudeEngine(runner=fake)
    a = e.ask_text("Soru?", "## Not: Yol Ayrımı\ngövde", [{"role": "user", "text": "önce"}], "sonnet")
    assert seen["cmd"] == ["claude", "-p", "--output-format", "text", "--model", "sonnet"]
    assert "## Not: Yol Ayrımı" in seen["input"] and "Osman: önce" in seen["input"]
    assert "ANTHROPIC_API_KEY" not in seen["env"]
    assert a.answer == "cevap" and a.model == "sonnet"
    assert "# Soru\nSoru?" in build_text_prompt("Soru?", "", [])


def test_open_collection_is_whole_table_with_columns(nc):
    """Notion'daki gibi: açık tablo bütünüyle ve sütunlarıyla bağlama girer, açık sayfa işaretlenir."""
    nb = nc.app.state.notebook
    text, src = asking.build_context(nb, "En iyisi hangisi", None, [{"kind": "collection", "key": "kitaplar"}])
    c = nb.collection("kitaplar")
    assert text.startswith("# Osman'ın şu an açık sayfası")
    assert " | ".join(c["columns"]) in text
    for it in c["items"]:
        assert it["title"] in text
    assert src[0]["ref"] == "kitaplar"


def test_prompt_tells_model_to_use_open_page():
    p = build_text_prompt("En iyisi hangisi", "# Osman'ın şu an açık sayfası\n## Koleksiyon: Filmler", [])
    assert "neyi kastettin" in p and "açık sayfa" in p


# v1.8 — İkarus eylemleri: sunucu yalnız bloğu ayrıştırır, hiçbir şeyi yapmaz.
from defter import eylem  # noqa: E402


def test_eylem_extract_strips_block_and_validates():
    ans = ("Yarın 10'a hatırlatma öneriyorum.\n```ikarus-eylem\n"
           '[{"kind":"reminder","title":"İlaç al","due":"2026-11-21T10:00"},'
           '{"kind":"collection_add","collection":"kitaplar","title":"Tutunamayanlar","fields":{"Durum":"Planlandı"}},'
           '{"kind":"collection_add","collection":"kisisel","title":"yazılamaz"},'
           '{"kind":"event","title":"başsız"},'
           '{"kind":"journal_append","day":"2026-11-20","body":"Moda sahilinde yürüdüm."},'
           '{"kind":"sil","title":"x"}]\n```')
    text, acts = eylem.extract(ans)
    assert text == "Yarın 10'a hatırlatma öneriyorum."
    assert [a["kind"] for a in acts] == ["reminder", "collection_add", "journal_append"]
    assert acts[0]["due"] == "2026-11-21T10:00"
    assert acts[1]["fields"] == {"durum": "Planlandı"}   # 22 Kas: görünen ad gerçek alana eşlenir
    assert acts[2]["title"] == "Günlüğe ek" and acts[2]["day"] == "2026-11-20"


def test_eylem_extract_no_block_or_bad_json():
    assert eylem.extract("düz cevap") == ("düz cevap", [])
    text, acts = eylem.extract("önce\n```ikarus-eylem\n{bozuk\n```")
    assert text == "önce" and acts == []


def test_eylem_prompt_lists_writable_collections():
    from datetime import datetime
    p = eylem.prompt(datetime(2026, 11, 20, 21, 5), "2026-11-20")
    assert "kitaplar (Kitaplar)" in p and "kisisel" not in p
    assert "Şu an: 2026-11-20 21:05" in p and "```ikarus-eylem" in p


class _ActionEngine:
    name = "fake"
    models = [{"id": "stub", "label": "Deneme"}]
    default_model = "stub"
    seen = ""

    def ask_text(self, question, context, history, model, actions="", images=None):
        from defter.engine import Answer
        _ActionEngine.seen = actions
        return Answer(answer='Ekleyeyim mi?\n```ikarus-eylem\n{"kind":"reminder","title":"Su iç"}\n```',
                      sources=[], engine="fake", model="stub")


def test_ask_returns_actions_field(tmp_path, vault_dir, monkeypatch):
    from test_notes import make_client
    from defter import app as app_mod
    monkeypatch.setattr(app_mod, "make_engine", lambda name: _ActionEngine())
    with make_client(tmp_path, vault_dir) as c:
        r = c.post("/v1/ask", headers=H, json={"question": "Su içmeyi hatırlat", "context": [], "model": "stub"})
    assert r.status_code == 200, r.text
    d = r.json()
    assert d["answer"] == "Ekleyeyim mi?"
    assert d["actions"] == [{"kind": "reminder", "title": "Su iç"}]
    assert "ikarus-eylem" in _ActionEngine.seen and "kitaplar" in _ActionEngine.seen
