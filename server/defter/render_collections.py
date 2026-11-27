"""Koleksiyon yayıncısı: kuyruğu vault dosyalarına uygular; Notion bundle'ından tek seferlik göç.

    python -m defter.render_collections apply  --db DB --root <worktree>/🧠 500-Knowledge/Koleksiyonlar --out applied.json
    python -m defter.render_collections mark   --db DB --applied applied.json --commit SHA
    python -m defter.render_collections import --bundle notion-export.json --root <…>/Koleksiyonlar

`apply` veritabanını salt-okunur açar (root çalıştırır). `mark` Defter
kullanıcısıyla çalışır (veritabanının sahibi o). Hiçbiri git'e dokunmaz; o iş
`defter-koleksiyon-yayin` betiğinin.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sqlite3
import sys
from datetime import date
from pathlib import Path

from . import koleksiyon as kol
from .vault import notion_to_md, plain


def _today() -> str:
    return date.today().isoformat()


def _index(sch: kol.Schema, folder: Path) -> dict[str, tuple[Path, kol.Record]]:
    out = {}
    if not folder.is_dir():
        return out
    for p in sorted(folder.glob("*.md")):
        rec = kol.record_from_file(sch, p.read_text(encoding="utf-8"), p.stem)
        out[rec.id] = (p, rec)
    return out


def _free_path(folder: Path, rec: kol.Record, taken_by_other) -> Path:
    stem = kol.file_stem(rec.title)
    cands = [stem]
    yil = rec.data.get("yil")
    if yil:
        cands.append(f"{stem} ({yil})")
    cands += [f"{stem} ({n})" for n in range(2, 50)]
    for c in cands:
        p = folder / f"{c}.md"
        if not taken_by_other(p):
            return p
    return folder / f"{stem} {rec.id[:8]}.md"


def write_record(sch: kol.Schema, folder: Path, idx: dict, rec: kol.Record, old: Path | None) -> Path:
    folder.mkdir(parents=True, exist_ok=True)
    owners = {p.resolve(): rid for rid, (p, _) in idx.items()}

    def taken_by_other(p: Path) -> bool:
        return p.exists() and owners.get(p.resolve()) != rec.id

    want_stem = kol.file_stem(rec.title)
    if old is not None and (old.stem == want_stem or old.stem.startswith(want_stem + " (")):
        path = old
    else:
        path = _free_path(folder, rec, taken_by_other)
    text = kol.record_text(sch, rec, _today())
    if old is not None and old.exists():
        # İçerik değişmediyse dosyaya dokunma (modified tarihi de oynamasın).
        prev = kol.record_from_file(sch, old.read_text(encoding="utf-8"), old.stem)
        if (prev.title, prev.data, prev.body.strip()) == (rec.title, rec.data, rec.body.strip()) and path == old:
            return old
    tmp = path.with_name("." + path.name + ".tmp")
    tmp.write_text(text, encoding="utf-8")
    os.replace(tmp, path)
    if old is not None and old != path and old.exists():
        old.unlink()
    idx[rec.id] = (path, rec)
    return path


DERS_KEY = "ders-not"


def _apply_ders(vault_root: Path, payload: dict) -> str | None:
    """Ders notu düzenlemesini dosyaya uygular; hata metni ya da None."""
    from . import ders_edit
    rel = str(payload.get("path") or "")
    if not ders_edit.safe_rel(rel):
        return "izinsiz yol"
    f = vault_root / rel
    if not f.is_file() or f.is_symlink():
        return "dosya vault'ta yok"
    text = f.read_text(encoding="utf-8")
    body = str(payload.get("body_md") or "")
    try:
        new = (ders_edit.replace_hub_section(text, payload["section"], body) if payload.get("section")
               else ders_edit.replace_note_body(text, body))
    except ValueError as e:
        return str(e)
    if new != text:
        f.write_text(new, encoding="utf-8")
    return None


def apply(db: Path, root: Path, out: Path, vault_root: Path | None = None) -> int:
    con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
    con.row_factory = sqlite3.Row
    rows = con.execute("SELECT * FROM collection_edits WHERE published_at IS NULL ORDER BY seq").fetchall()
    con.close()
    applied, skipped = [], []
    idxs: dict[str, dict] = {}
    for r in rows:
        if r["key"] == DERS_KEY:
            # Ders notu: yalnız vault kökü verilmişse (Okul-EEM çekilmiş) uygulanır; yoksa bekler.
            if vault_root is None:
                continue
            err = _apply_ders(vault_root, json.loads(r["payload"]))
            if err:
                skipped.append({"seq": r["seq"], "error": err})
            else:
                applied.append(r["seq"])
            continue
        sch = kol.SCHEMAS.get(r["key"])
        if sch is None:
            skipped.append({"seq": r["seq"], "error": "bilinmeyen koleksiyon"})
            continue
        folder = root / sch.folder
        idx = idxs.setdefault(sch.key, _index(sch, folder))
        payload = json.loads(r["payload"])
        old_path, cur = idx.get(r["rid"], (None, None))
        cur_rec = None
        if cur is not None:
            cur_rec = kol.Record(key=cur.key, id=cur.id, title=cur.title, data=cur.data, body=cur.body,
                                 meta=cur.meta)
        new = kol.apply_edit(sch, cur_rec, r["op"], payload)
        if r["op"] == "delete":
            if old_path is not None and old_path.exists():
                old_path.unlink()
            idx.pop(r["rid"], None)
        elif new is None:
            skipped.append({"seq": r["seq"], "error": "kayıt vault'ta yok"})
            continue
        else:
            write_record(sch, folder, idx, new, old_path)
        applied.append(r["seq"])
    out.write_text(json.dumps({"applied": applied, "skipped": skipped}), encoding="utf-8")
    print(f"uygulandı {len(applied)}, atlandı {len(skipped)}")
    return 0


def mark(db: Path, applied_file: Path, commit: str) -> int:
    info = json.loads(applied_file.read_text(encoding="utf-8"))
    seqs = info.get("applied", []) + [s["seq"] for s in info.get("skipped", [])]
    if not seqs:
        return 0
    from .db import now_db
    con = sqlite3.connect(db, timeout=30)
    with con:
        con.executemany("UPDATE collection_edits SET published_at=?, commit_sha=? WHERE seq=?",
                        [(now_db(), commit, s) for s in info.get("applied", [])])
        con.executemany("UPDATE collection_edits SET published_at=?, error=? WHERE seq=?",
                        [(now_db(), s["error"], s["seq"]) for s in info.get("skipped", [])])
    con.close()
    print(f"işaretlendi {len(seqs)}")
    return 0


# ---------------------------------------------------------------- Notion göçü

def _list(v) -> list[str]:
    if v in (None, ""):
        return []
    if isinstance(v, list):
        return [str(x).strip() for x in v if str(x).strip()]
    s = str(v).strip()
    if s.startswith("["):
        try:
            return [str(x).strip() for x in json.loads(s) if str(x).strip()]
        except ValueError:
            pass
    return [p.strip() for p in s.split(",") if p.strip()]


def _page_id(url: str | None) -> str | None:
    if not url:
        return None
    h = url.rstrip("/").split("/")[-1].split("?")[0].split("-")[-1]
    if len(h) != 32:
        return None
    return f"{h[:8]}-{h[8:12]}-{h[12:16]}-{h[16:20]}-{h[20:]}"


_PREAMBLE = re.compile(r'^Here is the result of "[^"]*" for the [^\n]*\n', re.M)
_PROPS = re.compile(r"<properties>.*?</properties>", re.S)
_PROPS_JSON = re.compile(r'^\s*\{".*\}\s*$', re.M)
_WRAP = re.compile(r"</?(page|ancestor-path|content|database)\b[^>]*>")
_SIGNED = re.compile(r"(https://[^\s)\"']+?)\?(?:[^\s)\"']*X-Amz-[^\s)\"']*)")


def notion_body(raw: str) -> str:
    """Notion fetch yükü → Markdown (aynanın `tidy` adımı + Defter dönüştürücüsü)."""
    if not raw:
        return ""
    a, b = raw.find("<content>"), raw.rfind("</content>")
    if a != -1 and b != -1:
        raw = raw[a + len("<content>"):b]
    raw = _PREAMBLE.sub("", raw)
    raw = _PROPS.sub("", raw)
    raw = _PROPS_JSON.sub("", raw)
    raw = _WRAP.sub("", raw)
    raw = raw.replace("<empty-block/>", "")
    raw = _SIGNED.sub(r"\1", raw)
    return notion_to_md(raw)


def from_bundle_row(key: str, row: dict) -> kol.Record:
    g = row.get
    if key == "filmler":
        title = g("Film")
        data = {"yil": g("Yıl"), "durum": g("Durum"), "puan": g("Puanım (10)"), "yonetmen": g("Yönetmen"),
                "tur": _list(g("Tür")), "platformlar": _list(g("Platformlar")),
                "izleme_listesi_tarihi": g("date:Watchlist Tarihi:start"),
                "platform_kontrolu": g("date:Platform Kontrolü:start")}
    elif key == "kitaplar":
        title = g("Kitaplar")
        data = {"yazar": g("Yazar"), "tur": g("Tür"), "durum": g("Durum"), "dil": g("Dil"),
                "sayfa": g("Sayfa Sayısı"), "tarih": g("date:Tarihler:start"), "tarih_bitis": g("date:Tarihler:end")}
    else:
        title = g("Şir")
        data = {"yazar": ", ".join(_list(g("Yazar"))), "yil": g("Yıl"), "tarih_turu": g("Tarih Türü"),
                "kaynak": g("Kaynak")}
    sch = kol.SCHEMAS[key]
    clean = {}
    for k, v in data.items():
        try:
            v = kol.clean_value(sch.field(k), v)
        except (kol.Invalid, ValueError):
            v = str(v).strip() or None
        if v not in (None, "", []):
            clean[k] = v
    url = g("url")
    rid = _page_id(url) or kol.new_id()
    meta = {"notion": url} if url else {}
    return kol.Record(key=key, id=rid, title=plain(str(title or "")) or "Adsız", data=clean,
                      body=notion_body(g("_body") or ""), meta=meta)


def import_bundle(bundle: Path, root: Path, force: bool = False) -> int:
    b = json.loads(bundle.read_text(encoding="utf-8"))
    errors = b.get("errors") or []
    if errors and not force:
        print(f"DURDU: bundle {len(errors)} hata taşıyor (eksik gövde = veri kaybı); --force ile geç", file=sys.stderr)
        return 2
    today = _today()
    total = 0
    for key, sch in kol.SCHEMAS.items():
        if key == "sayfalar":          # Notion göçünde sayfa yok; klasör Defter'de dolar
            continue
        rows = (b.get("databases", {}).get(key) or {}).get("rows") or []
        folder = root / sch.folder
        if folder.is_dir() and any(folder.glob("*.md")) and not force:
            print(f"{sch.folder}: zaten dolu, atlandı")
            continue
        idx: dict = {}
        for row in rows:
            rec = from_bundle_row(key, row)
            rec.meta.setdefault("created", today)
            write_record(sch, folder, idx, rec, None)
        print(f"{sch.folder}: {len(idx)} kayıt (bundle {len(rows)})")
        total += len(idx)
    print(f"toplam {total}; bundle {b.get('exported_at')}")
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="render_collections")
    sub = ap.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("apply")
    a.add_argument("--db", type=Path, required=True)
    a.add_argument("--root", type=Path, required=True)
    a.add_argument("--out", type=Path, required=True)
    a.add_argument("--vault-root", type=Path, default=None)
    m = sub.add_parser("mark")
    m.add_argument("--db", type=Path, required=True)
    m.add_argument("--applied", type=Path, required=True)
    m.add_argument("--commit", required=True)
    i = sub.add_parser("import")
    i.add_argument("--bundle", type=Path, required=True)
    i.add_argument("--root", type=Path, required=True)
    i.add_argument("--force", action="store_true")
    ns = ap.parse_args(argv)
    if ns.cmd == "apply":
        return apply(ns.db, ns.root, ns.out, ns.vault_root)
    if ns.cmd == "mark":
        return mark(ns.db, ns.applied, ns.commit)
    return import_bundle(ns.bundle, ns.root, ns.force)


if __name__ == "__main__":
    raise SystemExit(main())
