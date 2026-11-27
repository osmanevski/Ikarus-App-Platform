"""Döküm adaptörleri: fake (test), mlx (Mac), faster (sunucu)."""
from __future__ import annotations

import os
from pathlib import Path
from typing import Protocol

FAKE_TEXT = "Bugün güzel bir gündü, bunu not almak istedim."


class TranscriberUnavailable(RuntimeError):
    pass


class Transcriber(Protocol):
    kind: str  # transcript_kind

    def transcribe(self, audio_path: Path) -> str: ...


class FakeTranscriber:
    """Sabit metin döner. Testler ve demo için; dış çağrı yok."""
    kind = "whisper"

    def __init__(self, text: str = FAKE_TEXT):
        self.text = text

    def transcribe(self, audio_path: Path) -> str:
        if not Path(audio_path).exists():
            raise FileNotFoundError(audio_path)
        return self.text


class MlxTranscriber:
    kind = "whisper"
    model = "mlx-community/whisper-large-v3-turbo"

    def __init__(self, model: str | None = None):
        try:
            import mlx_whisper  # noqa: F401
        except ImportError as e:
            raise TranscriberUnavailable(
                "mlx-whisper kurulu değil: `uv sync --extra mlx` (yalnız Apple Silicon Mac)."
            ) from e
        if model:
            self.model = model

    def transcribe(self, audio_path: Path) -> str:
        import mlx_whisper
        out = mlx_whisper.transcribe(str(audio_path), path_or_hf_repo=self.model, language="tr")
        return (out.get("text") or "").strip()


WHISPER_PROMPT = ("Günlük notu. Konum, sunucu, Whisper, Defter, İkarus, Hermes, "
                  "Notion, Android, iPhone, Almıla.")


class FasterTranscriber:
    kind = "whisper"

    def __init__(self, model: str = "small"):
        try:
            from faster_whisper import WhisperModel
        except ImportError as e:
            raise TranscriberUnavailable(
                "faster-whisper kurulu değil: `uv sync --extra faster`."
            ) from e
        self._model = WhisperModel(model, device="cpu", compute_type="int8")

    def transcribe(self, audio_path: Path) -> str:
        # Sözcük ipucu: 19 Kas ölçümü (29 sn Türkçe), small ipuçsuz WER 0.153,
        # medium 0.136 (2x yavaş, 2.4 GB), small + ipucu 0.119. Ezmek için
        # DEFTER_WHISPER_PROMPT; boş değer ipucunu kapatır.
        prompt = os.environ.get("DEFTER_WHISPER_PROMPT", WHISPER_PROMPT) or None
        segments, _info = self._model.transcribe(str(audio_path), language="tr",
                                                 initial_prompt=prompt, vad_filter=True)
        return " ".join(s.text.strip() for s in segments).strip()


def make_transcriber(name: str) -> Transcriber:
    if name == "fake":
        return FakeTranscriber()
    if name == "mlx":
        return MlxTranscriber()
    if name == "faster":
        return FasterTranscriber()
    raise TranscriberUnavailable(f"bilinmeyen DEFTER_TRANSCRIBER: {name!r} (fake|mlx|faster)")
