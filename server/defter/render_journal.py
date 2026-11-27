"""Defter günlüğünü vault'a yayın biçiminde üretir: `📓 700-Gunluk/` ağacının tamamı.

Kullanım (sunucuda, defter kullanıcısıyla):
    python -m defter.render_journal --db /var/lib/defter/data/defter.sqlite3 \\
        --existing "<worktree>/📓 700-Gunluk" --out <boş dizin>

- Her gün bir dosya. Yol: yalnız mesajlardan gelmiş ve Defter'de hiç Notion'a ait olmamış gün
  `mesajlardan/<YYYY>/`, diğer her gün `<YYYY>/`. Yollar korunur, vault'taki bağlantılar kırılmaz.
- Gövde Osman'ın belgesi; altında `## Kayıtlar` (Defter kartları: saat, tür, metin). Kart
  kimliği yorum satırında; Beyin "kayıt:<id>" ile bulur.
- `created:` mevcut dosyadan taşınır; çıktı içerik değişmedikçe bayt bayt aynıdır, yayın işi
  boş commit atmaz.
- index.md, kisiler.md, yerler.md, etiketler.md dizinleri (eski publisher biçimiyle aynı).
"""
from __future__ import annotations

import argparse
import json
import sqlite3
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

TZ = ZoneInfo("Europe/Istanbul")
FIELDS = ("kisiler", "yerler", "etiketler")
HEADER = "> **Bu dosya Defter'den üretildi. Elle düzenleme; düzeltme Defter'de.**"


def _yaml_list(values: list[str]) -> str:
    return "[" + ", ".join(v.replace("]", "").replace(",", " ") for v in values) + "]"


def _yaml_text(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ") + '"'


def _created(existing: Path | None, rel: str, fallback: str) -> str:
    if existing is not None:
        p = existing / rel
        if p.is_file():
            for line in p.read_text(encoding="utf-8").splitlines()[1:20]:
                if line.startswith("created: "):
                    return line[len("created: "):].strip()
                if line == "---":
                    break
    return fallback


def day_rel(day: str, origin: str) -> str:
    if origin == "mesajlar":
        return f"mesajlardan/{day[:4]}/{day}.md"
    return f"{day[:4]}/{day}.md"


def _hm(iso: str) -> str:
    return datetime.fromisoformat(iso).astimezone(TZ).strftime("%H:%M")


def render_entry(e: sqlite3.Row) -> list[str]:
    text = (e["text"] or e["transcript"] or "").strip()
    if e["kind"] == "voice":
        kind = "sesli" + (f", {e['transcript_kind']}" if e["transcript_kind"] else "")
        if not text:
            text = {"failed": "*(döküm başarısız)*"}.get(e["status"], "*(döküm bekliyor)*")
    else:
        kind = "yazılı"
    first, *rest = text.splitlines() or [""]
    out = [f"- **{_hm(e['created_at'])}** · {kind} — {first} <!-- kayıt:{e['id']} -->"]
    out += [f"  {ln}" if ln.strip() else "" for ln in rest]
    return out


def render(db_path: Path, out: Path, existing: Path | None, now_iso: str) -> dict:
    c = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    c.row_factory = sqlite3.Row
    docs = {r["day"]: r for r in c.execute("SELECT * FROM journal_days WHERE deleted_at IS NULL")}
    entries: dict[str, list] = {}
    for e in c.execute("SELECT * FROM entries WHERE deleted_at IS NULL ORDER BY created_at, id"):
        entries.setdefault(e["day"], []).append(e)
    c.close()

    index = []
    for day in sorted(set(docs) | set(entries)):
        d = docs.get(day)
        body = (d["body_md"] if d else "").strip()
        es = entries.get(day, [])
        if not body and not es and not (d and d["ozet"]):
            continue
        meta = {k: json.loads(d[k]) if d else [] for k in FIELDS}
        ozet = d["ozet"] if d else ""
        origin = d["origin"] if d else "defter"
        rel = day_rel(day, origin)
        lines = ["---", f"title: {day}", f"created: {_created(existing, rel, now_iso)}",
                 f"date: {day}", "type: gunluk", f"ozet: {_yaml_text(ozet)}",
                 *[f"{k}: {_yaml_list(meta[k])}" for k in FIELDS],
                 f"source: Defter ({origin})", "---", "", HEADER, "", f"# {day}", ""]
        if ozet:
            lines += [f"> {ozet}", ""]   # eski düzen: özet başlığın altında; Defter okurken atar
        lines.append(body if body else "*(yazı yok)*")
        if es:
            lines += ["", "## Kayıtlar", ""]
            for e in es:
                lines += render_entry(e)
        p = out / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text("\n".join(lines).rstrip() + "\n", encoding="utf-8")
        index.append({"day": day, "ozet": ozet, **meta})

    def head(title: str, rel: str, records: int) -> list[str]:
        return ["---", f"title: {title}", f"created: {_created(existing, rel, now_iso)}",
                "type: index", "status: 🟢 active", "source: Defter (türetilmiş)",
                f"records: {records}", "tags: [gunluk, indeks, salt-okunur]", "---", "",
                "> **Bu dosya Defter'den üretildi. Elle düzenleme.**", ""]

    for name, title, field in (("kisiler.md", "Günlük — Kişiler", "kisiler"),
                               ("yerler.md", "Günlük — Yerler", "yerler"),
                               ("etiketler.md", "Günlük — Etiketler", "etiketler")):
        buckets: dict[str, list[str]] = {}
        for x in index:
            for v in x[field]:
                buckets.setdefault(v, []).append(x["day"])
        lines = head(title, name, len(buckets)) + [f"# {title}", ""]
        for v in sorted(buckets, key=lambda k: (-len(buckets[k]), k)):
            lines.append(f"- **{v}** ({len(buckets[v])}) — " + ", ".join(sorted(buckets[v])))
        (out / name).write_text("\n".join(lines).rstrip() + "\n", encoding="utf-8")

    lines = head("Günlük Akış", "index.md", len(index)) + [
        "# Günlük Akış", "",
        "Bir güne bakmadan önce burayı tara. Kesişim aramak için [[kisiler]], [[yerler]], [[etiketler]].",
        "", "| Tarih | Özet | Kişiler | Yerler | Etiketler |", "|---|---|---|---|---|"]
    for x in index:
        lines.append("| " + " | ".join([f"[[{x['day']}]]", x["ozet"].replace("|", "/"),
                                         ", ".join(x["kisiler"]), ", ".join(x["yerler"]),
                                         ", ".join(x["etiketler"])]) + " |")
    (out / "index.md").write_text("\n".join(lines).rstrip() + "\n", encoding="utf-8")
    return {"days": len(index)}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--db", required=True, type=Path)
    ap.add_argument("--out", required=True, type=Path)
    ap.add_argument("--existing", type=Path)
    a = ap.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    if any(a.out.iterdir()):
        raise SystemExit("--out boş olmalı")
    r = render(a.db, a.out, a.existing, datetime.now(TZ).date().isoformat())
    print(f"defter günlük: {r['days']} gün")


if __name__ == "__main__":
    main()
