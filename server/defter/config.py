"""Ortam değişkenlerinden ayarlar."""
from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

VERSION = "0.1.0"
SERVER_DIR = Path(__file__).resolve().parent.parent


class ConfigError(RuntimeError):
    pass


@dataclass(frozen=True)
class Settings:
    token: str
    data_dir: Path
    transcriber: str
    audio_store: str
    engine: str
    max_audio_bytes: int = 200 * 1024 * 1024
    vault: Path | None = None          # DEFTER_VAULT: vault'un salt-okunur kopyası (v1.1)
    # DEFTER_JOURNAL_IMPORT=off: geçişten sonra günlüğün kaynağı Defter; vault yalnız onun çıktısı.
    journal_import: bool = True
    # DEFTER_DERS_PDF: ders PDF'lerinin klasörü (`<Ders>/<dosya>.pdf`); vault dışında, salt-okunur.
    ders_pdf: Path | None = None
    # DEFTER_KAPAK: Notion kapak görselleri + kapaklar.json; vault dışında, salt-okunur (v1.6).
    kapak: Path | None = None
    # DEFTER_PHOTO_STORE: fotoğrafların asıl yeri (Osman, 20 Kas: "Fotolar Drive'da").
    # Verilmezse sesin deposundan türer: rclone:gdrive:OsmanOS/Ses → rclone:gdrive:OsmanOS/Foto.
    photo_store: str = ""
    # DEFTER_BILDIRIM_TOKEN: bildirim üreticilerinin dar anahtarı (yalnız /v1/bildirimler POST ve eylemler).
    bildirim_token: str = ""

    @property
    def db_path(self) -> Path:
        return self.data_dir / "defter.sqlite3"

    @property
    def tmp_dir(self) -> Path:
        return self.data_dir / "tmp"


def photo_store_from(audio_store: str, data_dir: Path) -> str:
    """Fotoğraf deposu sesinkinin kardeşi: aynı Drive, `Ses` yerine `Foto` klasörü."""
    if audio_store.startswith("rclone:"):
        remote, _, base = audio_store[len("rclone:"):].partition(":")
        parent = base.rstrip("/").rsplit("/", 1)[0] if "/" in base.strip("/") else ""
        return f"rclone:{remote}:{(parent + '/') if parent else ''}Foto"
    return f"local:{data_dir / 'drive' / 'OsmanOS' / 'Foto'}"


def load_settings(env: dict[str, str] | None = None) -> Settings:
    env = dict(os.environ if env is None else env)
    token = env.get("DEFTER_TOKEN", "").strip()
    if not token:
        raise ConfigError("DEFTER_TOKEN tanımlı değil; sunucu kimliksiz açılmaz.")
    data_dir = Path(env.get("DEFTER_DATA") or SERVER_DIR / ".data").expanduser()
    default_store = f"local:{data_dir / 'drive' / 'OsmanOS' / 'Ses'}"
    return Settings(
        token=token,
        data_dir=data_dir,
        transcriber=env.get("DEFTER_TRANSCRIBER", "fake"),
        audio_store=env.get("DEFTER_AUDIO_STORE", default_store),
        engine=env.get("DEFTER_ENGINE", "stub"),
        max_audio_bytes=int(env.get("DEFTER_MAX_AUDIO_MB", "200")) * 1024 * 1024,
        vault=Path(env["DEFTER_VAULT"]).expanduser() if env.get("DEFTER_VAULT", "").strip() else None,
        ders_pdf=Path(env["DEFTER_DERS_PDF"]).expanduser() if env.get("DEFTER_DERS_PDF", "").strip() else None,
        kapak=Path(env["DEFTER_KAPAK"]).expanduser() if env.get("DEFTER_KAPAK", "").strip() else None,
        photo_store=env.get("DEFTER_PHOTO_STORE", "").strip() or photo_store_from(
            env.get("DEFTER_AUDIO_STORE", default_store), data_dir),
        bildirim_token=env.get("DEFTER_BILDIRIM_TOKEN", "").strip(),
        journal_import=env.get("DEFTER_JOURNAL_IMPORT", "on").strip().lower() not in ("off", "0", "no", "kapali"),
    )
