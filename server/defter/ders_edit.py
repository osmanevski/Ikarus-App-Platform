"""Ders notlarını yerinde düzenleme (Osman, 20 Kas: "Evet, onlar da").

İki tür ders notu var, ikisi de vault'ta `🏰 300-Projects/Okul-EEM/` altında:

- **Not dosyası** (`ders:` frontmatter'lı .md): düzenlenen yalnız gövdedir. Frontmatter ve ilk
  `# Başlık` satırı olduğu gibi kalır (başlık, ders eşlemesi, etiketler bozulmaz).
- **Ders sayfası** (`Ders-Notlari.md` hub'ının bir `## Ders` bölümü): düzenlenen yalnız o
  bölümün gövdesidir; başlık satırı ve öteki bölümler dokunulmaz. Uygulamanın eklediği
  "### Bu dersin notları" listesi dosyada yoktur, düzenlenen gövdeye de girmez.

Düzenleyiciye verilen gövde dosyanın **ham** hâlidir (HTML yorumları, boş satırlar korunur);
okuma görünümü yine `vault_md` ile temizlenmiş hâli gösterir.
"""
from __future__ import annotations

import re

DERS_DIR = "🏰 300-Projects/Okul-EEM"
DERS_HUB = f"{DERS_DIR}/Ders-Notlari.md"

_FENCE = re.compile(r"^(```|~~~).*?^\1", re.M | re.S)
_SECTION = re.compile(r"^## (.+)$", re.M)


def _split_frontmatter(text: str) -> tuple[str, str]:
    """(frontmatter blokunun ham metni — kapanış satırı dahil, gövde)."""
    if not text.startswith("---\n"):
        return "", text
    end = text.find("\n---", 3)
    if end < 0:
        return "", text
    close = text.find("\n", end + 4)
    cut = len(text) if close < 0 else close + 1
    return text[:cut], text[cut:]


def _split_h1(body: str) -> tuple[str, str]:
    """(baştaki boş satırlar + `# Başlık` satırı, kalan). H1 yoksa ilk kısım boş."""
    lines = body.splitlines(keepends=True)
    for i, ln in enumerate(lines):
        if ln.strip():
            if ln.startswith("# "):
                return "".join(lines[: i + 1]), "".join(lines[i + 1:])
            return "", body
    return "", body


def note_body(text: str) -> str:
    """Not dosyasının düzenlenecek gövdesi (frontmatter ve H1 hariç, ham)."""
    _, rest = _split_frontmatter(text)
    _, body = _split_h1(rest)
    return body.strip("\n")


def replace_note_body(text: str, new_body: str) -> str:
    """Frontmatter ve H1 korunur, gövde değişir."""
    front, rest = _split_frontmatter(text)
    h1, _ = _split_h1(rest)
    head = front + h1
    body = new_body.strip("\n")
    if head and not head.endswith("\n"):
        head += "\n"
    return head + ("\n" if h1 else "") + body + "\n"


def _sections(text: str) -> list[tuple[str, int, int, int]]:
    """Hub'daki bölümler: (başlık, başlık satırının başı, gövde başı, gövde sonu).
    Çitli kod içindeki `##` sayılmaz."""
    fences = [(m.start(), m.end()) for m in _FENCE.finditer(text)]
    heads = [m for m in _SECTION.finditer(text) if not any(a <= m.start() < b for a, b in fences)]
    out = []
    for i, m in enumerate(heads):
        end = heads[i + 1].start() if i + 1 < len(heads) else len(text)
        out.append((m.group(1).strip(), m.start(), m.end(), end))
    return out


def hub_sections(text: str) -> dict[str, str]:
    """Başlık → bölümün ham gövdesi."""
    return {t: text[b:e].strip("\n") for t, _, b, e in _sections(text)}


def replace_hub_section(text: str, title: str, new_body: str) -> str:
    """Yalnız `## title` bölümünün gövdesi değişir; bölüm yoksa ValueError."""
    for t, _, b, e in _sections(text):
        if t == title:
            tail = "\n\n" if e < len(text) else "\n"
            return text[:b] + "\n\n" + new_body.strip("\n") + tail + text[e:].lstrip("\n")
    raise ValueError(f"bölüm yok: {title!r}")


def safe_rel(path: str) -> bool:
    """Yalnız Okul-EEM altındaki .md dosyaları; `..`, mutlak yol ve gizli klasör yok."""
    if not path or path.startswith("/") or not path.endswith(".md"):
        return False
    parts = path.split("/")
    if any(p in ("", ".", "..") or p.startswith(".") for p in parts):
        return False
    return path.startswith(DERS_DIR + "/")


def rid_for(path: str, section: str | None) -> str:
    return f"{path}#{section or ''}"
