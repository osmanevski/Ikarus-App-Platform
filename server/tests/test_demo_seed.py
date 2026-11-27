import importlib.util
from pathlib import Path

import pytest

from defter.transcribe import MlxTranscriber, TranscriberUnavailable

SEED = Path(__file__).resolve().parent.parent / "scripts" / "demo_seed.py"


def load_seed():
    spec = importlib.util.spec_from_file_location("demo_seed", SEED)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_demo_seed_day(settings):
    from defter.db import Database
    from defter.engine import StubEngine
    from defter.service import Defter, Deps
    from defter.audiostore import make_store
    from defter.transcribe import FakeTranscriber
    seed = load_seed()
    r1 = seed.seed(seed.DEMO_DAY, settings)
    r2 = seed.seed(seed.DEMO_DAY, settings)
    assert r1["new_entries"] == 5 and r2["new_entries"] == 0
    svc = Defter(Deps(Database(settings.db_path), settings.tmp_dir, FakeTranscriber(),
                      make_store(settings.audio_store), StubEngine()))
    d = svc.day("2026-11-12")
    stays = [x["place"]["name"] for x in d["timeline"] if x["type"] == "stay"]
    assert stays == ["Ev", "Beşiktaş'taki kafe", "Okul", "Moda Sahili", "Ev"]
    modes = [x["mode"] for x in d["timeline"] if x["type"] == "move"]
    assert modes == ["automotive", "walking", "automotive", "walking"]
    assert len(d["entries"]) == 5 and sum(e["kind"] == "voice" for e in d["entries"]) == 4
    assert all(e["audio"]["state"] == "uploaded" for e in d["entries"] if e["kind"] == "voice")
    assert d["entries"][-1]["created_at"].startswith("2026-11-13T00:40")  # 05:00 kuralı


def test_mlx_missing_gives_clear_error():
    if importlib.util.find_spec("mlx_whisper"):
        pytest.skip("mlx-whisper kurulu")
    with pytest.raises(TranscriberUnavailable, match="uv sync --extra mlx"):
        MlxTranscriber()
