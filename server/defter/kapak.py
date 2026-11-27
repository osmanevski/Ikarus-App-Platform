"""Notion kapak görselleri: sunucudaki bir klasörden, salt-okunur (sözleşme v1.6).

Düzen: `<kök>/kapaklar.json` + görseller, hepsi kökte:

    {"home": "ana-sayfa.jpg", "kitaplar": "kitaplar.jpg", "arastirmalar/Moda 1951": "moda.jpg"}

Anahtar `home` (Notlar ana sayfası), bir koleksiyon anahtarı ya da
`<koleksiyon>/<sayfa başlığı>` (başlık simgesiz de yazılabilir; Türkçe katlanarak eşlenir).
Görseller Notion'dan Mac'te alınır ve `server/scripts/kapak-esitle` ile gönderilir;
vault'a ve GitHub'a girmez.

İstemciden gelen hiçbir değer dosya yoluna dönüşmez: kapağın kimliği
`sha1(dosya adı + boyut + mtime)[:16]`, dosya değişince kimlik de değişir (istemci önbelleği
kimliğe bağlıdır). Kök dışına çıkan, gizli, sembolik bağ ya da izinli uzantıda olmayan
dosya atlanır.
"""
from __future__ import annotations

import hashlib
import json
import os
import threading
from dataclasses import dataclass
from pathlib import Path

from .vault import split_emoji, tr_fold

MANIFEST = "kapaklar.json"
MEDIA = {".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png", ".webp": "image/webp"}
MAX_BYTES = 8 * 1024 * 1024


@dataclass(frozen=True)
class Cover:
    id: str
    path: Path
    media_type: str


def _key(k: str) -> str:
    """`ders/🎛️ Kontrol Sistemleri` ile `ders/Kontrol Sistemleri` aynı anahtara düşer."""
    col, sep, title = k.partition("/")
    if not sep:
        return tr_fold(col.strip(), loose=True)
    return tr_fold(col.strip(), loose=True) + "/" + tr_fold(split_emoji(title.strip())[1], loose=True)


class Covers:
    def __init__(self, root: Path | str | None):
        self.root: Path | None = Path(root).expanduser().resolve() if root else None
        self._lock = threading.Lock()
        self._cache: tuple[tuple, dict[str, Cover], dict[str, Cover]] | None = None

    def _load(self) -> tuple[dict[str, Cover], dict[str, Cover]]:
        """Döner: (anahtar → kapak, kimlik → kapak). Klasör ya da manifest yoksa boş."""
        if self.root is None:
            return {}, {}
        mpath = self.root / MANIFEST
        try:
            st = mpath.stat()
            entries = sorted(os.scandir(self.root), key=lambda e: e.name)
            sig = (st.st_mtime_ns, st.st_size, tuple(
                (e.name, e.stat(follow_symlinks=False).st_mtime_ns) for e in entries))
        except OSError:
            return {}, {}
        with self._lock:
            if self._cache and self._cache[0] == sig:
                return self._cache[1], self._cache[2]
        try:
            raw = json.loads(mpath.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            raw = {}
        by_key: dict[str, Cover] = {}
        by_id: dict[str, Cover] = {}
        for k, name in (raw.items() if isinstance(raw, dict) else []):
            if k.startswith("_") or not isinstance(name, str):
                continue
            cover = self._file(name)
            if cover is not None:
                by_key[_key(k)] = cover
                by_id[cover.id] = cover
        with self._lock:
            self._cache = (sig, by_key, by_id)
        return by_key, by_id

    def _file(self, name: str) -> Cover | None:
        if not name or "/" in name or "\\" in name or name.startswith("."):
            return None
        media = MEDIA.get(Path(name).suffix.lower())
        if media is None:
            return None
        p = self.root / name  # type: ignore[operator]
        try:
            if p.is_symlink() or not p.is_file():
                return None
            p.resolve().relative_to(self.root)  # type: ignore[arg-type]
            st = p.stat()
        except (OSError, ValueError):
            return None
        if st.st_size == 0 or st.st_size > MAX_BYTES:
            return None
        cid = hashlib.sha1(f"{name}\0{st.st_size}\0{st.st_mtime_ns}".encode()).hexdigest()[:16]
        return Cover(id=cid, path=p, media_type=media)

    def for_key(self, key: str) -> str | None:
        """`home`, koleksiyon anahtarı ya da `<koleksiyon>/<başlık>` → kapak kimliği."""
        c = self._load()[0].get(_key(key))
        return c.id if c else None

    def for_page(self, collection: str, title: str) -> str | None:
        return self.for_key(f"{collection}/{title}")

    def get(self, cid: str) -> Cover | None:
        if not (isinstance(cid, str) and len(cid) == 16 and all(ch in "0123456789abcdef" for ch in cid)):
            return None
        return self._load()[1].get(cid)
