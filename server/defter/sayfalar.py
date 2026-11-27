"""Defter sayfaları ve sayfalar arası bağlantı (Notion'un sayfası, Obsidian'ın [[bağlantısı]]).

Sayfa = `🧠 500-Knowledge/Koleksiyonlar/Sayfalar/<başlık>.md`, kayıt biçimi koleksiyonlarla
aynı (`koleksiyon.py`), yazma yolu da aynı: Defter düzenlemeyi `collection_edits`
kuyruğuna (anahtar `sayfalar`) yazar, `defter-koleksiyon-yayin` dosyaya uygular. Yeni
yazar yolu, yeni yayın betiği ve yeni git-sync kuralı gerekmez: `Koleksiyonlar/**`
zaten Defter'in ortak yoludur.

Bağlantı: gövdedeki `[[Başlık]]` / `[[yol/Başlık|etiket]]` not çıktısında
`[etiket](ikarus://not/<ref>?k=<koleksiyon>)` olur (uygulama listeyi doğru koleksiyonda açar); çözülemeyen bağlantı düz metin kalır. Geri
bağlantılar aynı dizinden çıkar.
"""
from __future__ import annotations

import hashlib
import threading

from .vault import _WIKI, Note, Vault, split_emoji, tr_fold

LINK_SCHEME = "ikarus://not/"


def body_hash(body: str | None) -> str:
    """Çakışma denetimi: istemci düzenlemeye başladığı gövdenin özetini geri yollar."""
    return hashlib.sha1((body or "").strip("\n").encode("utf-8")).hexdigest()[:16]


def _fold(s: str) -> str:
    return " ".join(tr_fold(s or "", loose=True).split())


def _target(raw: str) -> str:
    t = raw.strip().rsplit("/", 1)[-1]
    return t[:-3] if t.lower().endswith(".md") else t


class Links:
    def __init__(self, vault: Vault):
        self.vault = vault
        self._lock = threading.Lock()
        self._cache: tuple[int, dict, dict] | None = None

    def _index(self) -> tuple[dict[str, Note], dict[str, list[Note]]]:
        refs = self.vault._ref_map()
        with self._lock:
            if self._cache and self._cache[0] == id(refs):
                return self._cache[1], self._cache[2]
        by_title: dict[str, Note] = {}
        for n in refs.values():
            for t in (n.title, split_emoji(n.title)[1]):
                k = _fold(t)
                # Aynı başlık: Defter sayfası ve yazar notu aynadan önce gelir.
                if k and (k not in by_title or (by_title[k].origin is None and n.origin is not None)):
                    by_title[k] = n
        back: dict[str, list[Note]] = {}
        for n in refs.values():
            seen: set[str] = set()
            for m in _WIKI.finditer(n.body_md or ""):
                hit = by_title.get(_fold(_target(m.group(1))))
                if hit is not None and hit.ref != n.ref and hit.ref not in seen:
                    seen.add(hit.ref)
                    back.setdefault(hit.ref, []).append(n)
        with self._lock:
            self._cache = (id(refs), by_title, back)
        return by_title, back

    def resolve(self, target: str) -> Note | None:
        return self._index()[0].get(_fold(_target(target)))

    def link_md(self, body: str) -> str:
        by_title = self._index()[0]

        def rep(m):
            label = (m.group(2) or _target(m.group(1))).strip()
            hit = by_title.get(_fold(_target(m.group(1))))
            if hit is None:
                return label
            return f"[{label.replace(']', '')}]({LINK_SCHEME}{hit.ref}?k={hit.collection})"
        return _WIKI.sub(rep, body or "")

    def backlinks(self, ref: str) -> list[dict]:
        out = self._index()[1].get(ref, [])
        return [{"ref": n.ref, "title": n.title, "collection": n.collection} for n in out]
