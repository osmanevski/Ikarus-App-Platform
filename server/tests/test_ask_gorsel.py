"""21 Kas: asistan fotoğrafı görür, iç kimlik yazmaz, kaynaklar ayıklanır, etkinlikte yer."""
from pathlib import Path

from defter import asking, eylem
from defter.engine import ClaudeEngine, build_text_prompt
from defter.foto import PhotoFile
from defter.service import ApiError


def test_tidy_removes_internal_ids():
    a = 'Bugün [kayıt:00000000-0000-4000-8000-0000000000aa] 13:22: "Yarın erken kalkacağım."'
    assert asking.tidy(a) == 'Bugün 13:22: "Yarın erken kalkacağım."'


def test_trim_sources_keeps_open_page_and_mentioned():
    src = [{"kind": "day", "ref": "gun:2026-11-21", "title": "2026-11-21 günü"},
           {"kind": "note", "ref": "a", "title": "Fizik I — vize"},
           {"kind": "note", "ref": "b", "title": "Telegram'da işlenemeyen günlük notu"}]
    out = asking.trim_sources("Telegram'da işlenemeyen günlük notunda yazıyor.", src)
    assert [s["ref"] for s in out] == ["gun:2026-11-21", "b"]


def test_wants_photos_turkish():
    assert asking.wants_photos("Attığım fotoğraf bir düğün davetiyesi")
    assert asking.wants_photos("bu davetiyeyi takvime ekle")
    assert not asking.wants_photos("bugün kaç kayıt bıraktım")


class _Store:
    def __init__(self, tmp: Path):
        self.f = tmp / "a.jpg"
        self.f.write_bytes(b"\xff\xd8x")

    def for_day(self, day):
        return [{"id": "p1", "created_at": f"{day}T12:40:00", "taken_at": None, "entry_id": None}]

    def file(self, pid, small=False):
        if pid != "p1":
            raise ApiError(404, "photo_not_found", "yok")
        return PhotoFile(self.f, "image/jpeg")


def test_pick_images_by_question_and_by_id(tmp_path):
    st = _Store(tmp_path)
    assert asking.pick_images(st, ["2026-11-21"], None, "kaç kayıt var") == []
    got = asking.pick_images(st, ["2026-11-21"], None, "bu fotoğrafta ne var")
    assert len(got) == 1 and got[0][0] == st.f
    assert len(asking.pick_images(st, ["2026-11-21"], ["p1", "yok"], "x")) == 1


def test_claude_command_reads_only_temp_dir():
    cmd = ClaudeEngine(binary="claude").command("sonnet", "/tmp/ikarus-foto-x")
    assert cmd[cmd.index("--allowedTools") + 1] == "Read(/tmp/ikarus-foto-x/**)"
    assert "--add-dir" in cmd
    assert "--allowedTools" not in ClaudeEngine(binary="claude").command("sonnet")


def test_claude_ask_text_copies_images_and_cleans_up(tmp_path):
    seen = {}

    def runner(cmd, input, **kw):
        d = cmd[cmd.index("--add-dir") + 1]
        seen["dir"] = d
        seen["files"] = sorted(p.name for p in Path(d).iterdir())
        seen["prompt"] = input

        class R:
            returncode, stdout, stderr = 0, "tamam", ""
        return R()

    img = tmp_path / "x.jpg"
    img.write_bytes(b"\xff\xd8x")
    a = ClaudeEngine(binary="claude", runner=runner).ask_text("ne var", "", [], "sonnet",
                                                              images=[(img, "fotoğraf 12:40")])
    assert a.answer == "tamam" and seen["files"] == ["1.jpg"]
    assert "# Fotoğraflar" in seen["prompt"] and "fotoğraf 12:40" in seen["prompt"]
    assert not Path(seen["dir"]).exists()


def test_prompt_lists_images():
    p = build_text_prompt("soru", "bağlam", [], images=[("/t/1.jpg", "fotoğraf 12:40")])
    assert "- /t/1.jpg — fotoğraf 12:40" in p


def test_event_location_kept():
    ans = 'Ekledim\n```ikarus-eylem\n{"kind":"event","title":"Ece & Mert Nikahı","start":"2026-12-06T19:30","location":"Örnek Düğün Salonu"}\n```'
    _, acts = eylem.extract(ans)
    assert acts[0]["location"] == "Örnek Düğün Salonu"


def test_action_prompt_no_cannot():
    from datetime import datetime
    p = eylem.prompt(datetime(2026, 11, 21, 17, 0), "2026-11-21")
    assert "işi kendin yapamazsın" not in p and "davetiye" in p


class _NB:
    def home(self):
        return {"collections": [{"key": "kitaplar", "label": "Kitaplar"}, {"key": "filmler", "label": "Filmler"},
                                {"key": "siirler", "label": "Şiir Defteri"}], "links": []}


def test_mentioned_collections_by_stem():
    assert asking.mentioned_collections(_NB(), "Kitaplarımdan bana bir tane öner") == ["kitaplar"]
    assert asking.mentioned_collections(_NB(), "hangi filmi izleyeyim, filmlerime bak") == ["filmler"]
    assert asking.mentioned_collections(_NB(), "bugün neler yaptım") == []
