"""Ders PDF'leri: sunucudaki bir klasörden, salt-okunur (sözleşme v1.5).

Düzen: `<kök>/<Ders>/<dosya>.pdf` (Mac'teki `$DERS_PDF_KAYNAK/<Ders>/*-Telefon.pdf`
kopyası; `server/scripts/ders-pdf-esitle` gönderir). PDF'ler vault'a ve GitHub'a girmez.

İstemciden gelen hiçbir değer dosya yoluna dönüşmez: her PDF'in kimliği
`sha1(ders + "/" + dosya)[:16]`, indirme ucu kimliği bu modülün taradığı dizinde arar.
Kök dışına çıkan (sembolik bağ, `..`) ya da gizli girdi atlanır.

macOS dosya adlarını NFD yazar; rsync baytları korur. Ad karşılaştırması ve kimlik
NFC + Türkçe katlanmış ad üzerinden yapılır, böylece iki yazım aynı derse düşer.
"""
from __future__ import annotations

import hashlib
import os
import re
import unicodedata
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path

from .vault import tr_fold

ID_RE = re.compile(r"^[0-9a-f]{16}$")
SUFFIX = "-Telefon"


def _nfc(s: str) -> str:
    return unicodedata.normalize("NFC", s)


def fold(s: str) -> str:
    """Ders adı eşleme anahtarı: NFC, Türkçe katlanmış, i/ı ayrımsız."""
    return tr_fold(_nfc(s), loose=True).strip()


def pdf_title(filename: str) -> str:
    """`Kontrol-Vize-Calisma-Kagidi-Telefon.pdf` → `Kontrol Vize Calisma Kagidi`."""
    stem = _nfc(filename)[: -len(".pdf")]
    if stem.endswith(SUFFIX):
        stem = stem[: -len(SUFFIX)]
    return re.sub(r"[-_]+", " ", stem).strip() or stem


@dataclass(frozen=True)
class CoursePdf:
    id: str
    course: str          # klasör adı (NFC)
    file: str            # dosya adı (NFC)
    title: str
    size: int
    modified: str        # ISO 8601, UTC
    path: Path

    def json(self) -> dict:
        return {"id": self.id, "title": self.title, "file": self.file,
                "size": self.size, "modified": self.modified}


class CoursePdfs:
    def __init__(self, root: Path | str | None):
        # Klasör sonradan (ilk eşitlemede) oluşabilir: varlığı her taramada denetlenir.
        self.root: Path | None = Path(root).expanduser().resolve() if root else None

    def _inside(self, p: Path) -> bool:
        try:
            p.resolve().relative_to(self.root)  # type: ignore[arg-type]
        except (ValueError, OSError):
            return False
        return True

    def scan(self) -> list[CoursePdf]:
        """Tüm PDF'ler (ders, başlık sırasıyla). Klasör yoksa []."""
        if self.root is None or not self.root.is_dir():
            return []
        out: list[CoursePdf] = []
        try:
            courses = list(os.scandir(self.root))
        except OSError:
            return []
        for d in courses:
            if d.name.startswith(".") or not d.is_dir(follow_symlinks=False):
                continue
            course = _nfc(d.name)
            try:
                files = list(os.scandir(d.path))
            except OSError:
                continue
            for f in files:
                name = _nfc(f.name)
                if name.startswith(".") or not name.lower().endswith(".pdf"):
                    continue
                if not f.is_file(follow_symlinks=False) or not self._inside(Path(f.path)):
                    continue
                st = f.stat(follow_symlinks=False)
                pid = hashlib.sha1(f"{fold(course)}/{name}".encode()).hexdigest()[:16]
                mod = datetime.fromtimestamp(st.st_mtime, timezone.utc).replace(microsecond=0)
                out.append(CoursePdf(id=pid, course=course, file=name, title=pdf_title(name),
                                     size=st.st_size, modified=mod.isoformat(), path=Path(f.path)))
        out.sort(key=lambda p: (fold(p.course), fold(p.title)))
        return out

    def for_course(self, course: str) -> list[CoursePdf]:
        k = fold(course)
        return [p for p in self.scan() if fold(p.course) == k]

    def get(self, pid: str) -> CoursePdf | None:
        if not ID_RE.match(pid or ""):
            return None
        return next((p for p in self.scan() if p.id == pid), None)
