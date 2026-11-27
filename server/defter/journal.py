"""Günlük deposu: günün sahibi Defter (Osman, 19 Kas 2026).

Her gün tek belge (`body_md`) + türetilmiş alanlar. Her kaydetme ve silmede önceki hâl
`journal_versions`'a yazılır; uygulamadaki "önceki sürümler" buradan gelir.

Vault'tan alma (`sync_from_vault`):
- Depoda olmayan gün eklenir. İki kaynaklı günde Notion metni üstte, mesajlardan altında
  başlıklı bölüm olarak birleşir.
- Defter'de hiç düzenlenmemiş gün (`edited=0`) vault değişince tazelenir: geçiş bitene kadar
  Notion'a yazılan günler akmaya devam eder.
- Defter'de düzenlenmiş ya da silinmiş gün vault'tan asla ezilmez/geri gelmez.
"""
from __future__ import annotations

import json
import threading

from .db import Database, now_db
from .service import ApiError, parse_day
from .vault import JournalDoc, Vault

SCHEMA = """
CREATE TABLE IF NOT EXISTS journal_days (
  day TEXT PRIMARY KEY, body_md TEXT NOT NULL, ozet TEXT NOT NULL DEFAULT '',
  kisiler TEXT NOT NULL DEFAULT '[]', yerler TEXT NOT NULL DEFAULT '[]',
  etiketler TEXT NOT NULL DEFAULT '[]', origin TEXT NOT NULL,
  version INTEGER NOT NULL DEFAULT 1, edited INTEGER NOT NULL DEFAULT 0,
  vault_sig TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT);

CREATE TABLE IF NOT EXISTS journal_versions (
  day TEXT NOT NULL, version INTEGER NOT NULL, body_md TEXT NOT NULL, ozet TEXT NOT NULL,
  kisiler TEXT NOT NULL, yerler TEXT NOT NULL, etiketler TEXT NOT NULL,
  saved_at TEXT NOT NULL, reason TEXT NOT NULL, PRIMARY KEY (day, version));
"""

MERGE_HEADING = "## Mesajlardan"
MAX_BODY = 500_000
FIELDS = ("kisiler", "yerler", "etiketler")


def merge_docs(docs: list[JournalDoc]) -> dict:
    """Vault'taki bir günün belgeleri → tek belge. Notion önce, mesajlardan altında."""
    docs = sorted(docs, key=lambda d: 0 if d.source == "notion" else 1)
    parts, origin = [], "+".join(d.source for d in docs)
    for d in docs:
        body = d.body_md.strip()
        if not body:
            continue
        if parts and d.source == "mesajlar":
            parts.append(f"{MERGE_HEADING}\n\n{body}")
        else:
            parts.append(body)
    out = {"body_md": "\n\n".join(parts), "origin": origin,
           "ozet": next((d.ozet for d in docs if d.ozet), "")}
    for k in FIELDS:
        seen, vals = set(), []
        for d in docs:
            for v in getattr(d, k):
                if v.casefold() not in seen:
                    seen.add(v.casefold())
                    vals.append(v)
        out[k] = vals
    return out


def _sig(m: dict) -> str:
    return json.dumps([m["body_md"], m["ozet"], *[m[k] for k in FIELDS]], ensure_ascii=False)


class JournalStore:
    def __init__(self, db: Database, vault: Vault, import_enabled: bool = True):
        self.db = db
        self.vault = vault
        self.import_enabled = import_enabled
        self._sync_lock = threading.Lock()
        c = db.connect()
        try:
            c.executescript(SCHEMA)  # kendi işlemini açar; write() içinde çağrılmaz
        finally:
            c.close()

    # ------------------------------------------------------------ vault'tan alma

    def sync_from_vault(self) -> dict:
        """Eklenen/tazelenen gün sayısı. Vault boşsa hiçbir şeye dokunmaz."""
        if not self.import_enabled:
            return {"added": 0, "refreshed": 0, "import": "off"}
        with self._sync_lock:
            vj = self.vault.journal()
            if not vj:
                return {"added": 0, "refreshed": 0}
            added = refreshed = 0
            now = now_db()
            with self.db.write() as c:
                have = {r["day"]: r for r in c.execute(
                    "SELECT day, edited, deleted_at, vault_sig FROM journal_days")}
                for day, docs in vj.items():
                    if any(d.source == "defter-yayin" for d in docs):
                        continue  # vault'taki hâl Defter'in kendi çıktısı
                    m = merge_docs(docs)
                    sig = _sig(m)
                    row = have.get(day)
                    if row is None:
                        c.execute(
                            "INSERT INTO journal_days(day, body_md, ozet, kisiler, yerler, etiketler, origin,"
                            " version, edited, vault_sig, created_at, updated_at) VALUES (?,?,?,?,?,?,?,1,0,?,?,?)",
                            (day, m["body_md"], m["ozet"], *[json.dumps(m[k], ensure_ascii=False) for k in FIELDS],
                             m["origin"], sig, now, now))
                        added += 1
                    elif not row["edited"] and row["deleted_at"] is None and row["vault_sig"] != sig:
                        c.execute(
                            "UPDATE journal_days SET body_md=?, ozet=?, kisiler=?, yerler=?, etiketler=?,"
                            " origin=?, vault_sig=?, updated_at=? WHERE day=?",
                            (m["body_md"], m["ozet"], *[json.dumps(m[k], ensure_ascii=False) for k in FIELDS],
                             m["origin"], sig, now, day))
                        refreshed += 1
            return {"added": added, "refreshed": refreshed}

    # ------------------------------------------------------------ okuma

    @staticmethod
    def _doc(r) -> dict:
        return {"day": r["day"], "body_md": r["body_md"], "ozet": r["ozet"],
                **{k: json.loads(r[k]) for k in FIELDS},
                "origin": r["origin"], "version": r["version"], "edited": bool(r["edited"]),
                "updated_at": r["updated_at"]}

    def get(self, day: str) -> dict | None:
        with self.db.read() as c:
            r = c.execute("SELECT * FROM journal_days WHERE day=? AND deleted_at IS NULL", (day,)).fetchone()
        return self._doc(r) if r else None

    def has_rows(self) -> bool:
        with self.db.read() as c:
            return c.execute("SELECT 1 FROM journal_days LIMIT 1").fetchone() is not None

    def all_docs(self) -> dict[str, JournalDoc]:
        """gün → JournalDoc (okuma yolları için, silinmemiş ve boş olmayan)."""
        with self.db.read() as c:
            rows = c.execute("SELECT * FROM journal_days WHERE deleted_at IS NULL").fetchall()
        out = {}
        for r in rows:
            d = JournalDoc(day=r["day"], source="defter" if r["edited"] else r["origin"],
                           body_md=r["body_md"], ozet=r["ozet"],
                           **{k: json.loads(r[k]) for k in FIELDS})
            if not d.empty:
                out[r["day"]] = d
        return out

    def deleted_days(self) -> set[str]:
        with self.db.read() as c:
            return {r["day"] for r in c.execute("SELECT day FROM journal_days WHERE deleted_at IS NOT NULL")}

    # ------------------------------------------------------------ yazma

    def _snapshot(self, c, r, reason: str) -> None:
        c.execute("INSERT OR REPLACE INTO journal_versions VALUES (?,?,?,?,?,?,?,?,?)",
                  (r["day"], r["version"], r["body_md"], r["ozet"], r["kisiler"], r["yerler"],
                   r["etiketler"], now_db(), reason))

    def put(self, day_s: str, body: dict) -> dict:
        day = parse_day(day_s).isoformat()
        text = body.get("body_md")
        if not isinstance(text, str):
            raise ApiError(422, "body_required", "`body_md` metin olmalı")
        if len(text) > MAX_BODY:
            raise ApiError(413, "too_large", "gün belgesi çok uzun")
        base = body.get("base_version")
        now = now_db()
        with self.db.write() as c:
            r = c.execute("SELECT * FROM journal_days WHERE day=?", (day,)).fetchone()
            if r is None or r["deleted_at"] is not None:
                if base not in (None, 0):
                    raise ApiError(409, "version_conflict", "gün bu arada silinmiş")
                if r is not None:
                    self._snapshot(c, r, "silinmisten-yazildi")
                    ver = r["version"] + 1
                    c.execute("UPDATE journal_days SET body_md=?, version=?, edited=1, origin='defter',"
                              " updated_at=?, deleted_at=NULL WHERE day=?", (text, ver, now, day))
                else:
                    c.execute(
                        "INSERT INTO journal_days(day, body_md, origin, version, edited, created_at, updated_at)"
                        " VALUES (?,?,'defter',1,1,?,?)", (day, text, now, now))
            else:
                if base is not None and base != r["version"]:
                    raise ApiError(409, "version_conflict",
                                   f"gün başka yerde değişti (sende {base}, sunucuda {r['version']})")
                if text == r["body_md"]:
                    return self._doc(r)
                self._snapshot(c, r, "duzenleme")
                c.execute("UPDATE journal_days SET body_md=?, version=version+1, edited=1, updated_at=?"
                          " WHERE day=?", (text, now, day))
            r = c.execute("SELECT * FROM journal_days WHERE day=?", (day,)).fetchone()
        return self._doc(r)

    def delete_day(self, day_s: str) -> dict:
        """Gün belgesini ve kartlarını siler (geri alınabilir: `restore`)."""
        day = parse_day(day_s).isoformat()
        now = now_db()
        with self.db.write() as c:
            r = c.execute("SELECT * FROM journal_days WHERE day=? AND deleted_at IS NULL", (day,)).fetchone()
            if r is not None:
                self._snapshot(c, r, "silme")
                c.execute("UPDATE journal_days SET deleted_at=?, edited=1, version=version+1, updated_at=?"
                          " WHERE day=?", (now, now, day))
            n = c.execute("UPDATE entries SET deleted_at=? WHERE day=? AND deleted_at IS NULL",
                          (now, day)).rowcount
        if r is None and n == 0:
            raise ApiError(404, "not_found", "bu gün için kayıt yok")
        return {"day": day, "deleted": True, "deleted_at": now, "entries": n}

    def restore(self, day_s: str, body: dict) -> dict:
        """Silinmiş günü geri getirir; `version` verilirse o sürümün metnine döner.
        Silmeyle birlikte silinen kartlar da (aynı damga) geri gelir."""
        day = parse_day(day_s).isoformat()
        want = body.get("version")
        now = now_db()
        with self.db.write() as c:
            r = c.execute("SELECT * FROM journal_days WHERE day=?", (day,)).fetchone()
            if r is None:
                raise ApiError(404, "not_found", "bu gün hiç yok")
            if want is None:
                v = c.execute("SELECT * FROM journal_versions WHERE day=? ORDER BY version DESC LIMIT 1",
                              (day,)).fetchone()
            else:
                v = c.execute("SELECT * FROM journal_versions WHERE day=? AND version=?", (day, want)).fetchone()
            if v is None:
                raise ApiError(404, "version_not_found", "bu sürüm yok")
            if r["deleted_at"] is None:
                self._snapshot(c, r, "geri-donus")
            else:
                c.execute("UPDATE entries SET deleted_at=NULL WHERE day=? AND deleted_at=?", (day, r["deleted_at"]))
            c.execute("UPDATE journal_days SET body_md=?, ozet=?, kisiler=?, yerler=?, etiketler=?,"
                      " version=version+1, edited=1, deleted_at=NULL, updated_at=? WHERE day=?",
                      (v["body_md"], v["ozet"], v["kisiler"], v["yerler"], v["etiketler"], now, day))
            r = c.execute("SELECT * FROM journal_days WHERE day=?", (day,)).fetchone()
        return self._doc(r)

    def versions(self, day_s: str) -> dict:
        day = parse_day(day_s).isoformat()
        with self.db.read() as c:
            rows = c.execute("SELECT version, saved_at, reason, body_md FROM journal_versions"
                             " WHERE day=? ORDER BY version DESC", (day,)).fetchall()
        return {"day": day, "versions": [
            {"version": r["version"], "saved_at": r["saved_at"], "reason": r["reason"],
             "preview": r["body_md"][:200], "length": len(r["body_md"])} for r in rows]}

    # ------------------------------------------------------------ kartlar

    def delete_entry(self, eid: str) -> dict:
        now = now_db()
        with self.db.write() as c:
            n = c.execute("UPDATE entries SET deleted_at=? WHERE id=? AND deleted_at IS NULL", (now, eid)).rowcount
        if not n:
            raise ApiError(404, "not_found", "kayıt yok")
        return {"id": eid, "deleted": True}

    def restore_entry(self, eid: str) -> dict:
        with self.db.write() as c:
            n = c.execute("UPDATE entries SET deleted_at=NULL WHERE id=? AND deleted_at IS NOT NULL", (eid,)).rowcount
        if not n:
            raise ApiError(404, "not_found", "silinmiş kayıt yok")
        return {"id": eid, "deleted": False}
