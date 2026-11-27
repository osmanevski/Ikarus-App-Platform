import uuid
from datetime import datetime, timedelta
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from defter.app import build_app
from defter.config import load_settings
from defter.timeline import TZ

TOKEN = "test-token"
H = {"Authorization": f"Bearer {TOKEN}"}


def uid() -> str:
    return str(uuid.uuid4())


def ist(y, mo, d, h, mi=0, s=0) -> datetime:
    return datetime(y, mo, d, h, mi, s, tzinfo=TZ)


@pytest.fixture
def settings(tmp_path: Path):
    return load_settings({"DEFTER_TOKEN": TOKEN, "DEFTER_DATA": str(tmp_path / "data"),
                          "DEFTER_TRANSCRIBER": "fake", "DEFTER_ENGINE": "stub",
                          "DEFTER_AUDIO_STORE": f"local:{tmp_path / 'drive'}"})


@pytest.fixture
def client(settings):
    app = build_app(settings)
    with TestClient(app) as c:
        c.svc = app.state.svc
        yield c
