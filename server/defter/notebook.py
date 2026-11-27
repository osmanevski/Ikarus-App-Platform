"""v1.1 Notlarım: /home, /collections, /notes, /journal, /search ve günün `journal` alanı.

Vault okuyucusu (`vault.Vault`) ile Defter kayıtlarını (SQLite) birleştirir.
Vault'a yazmaz.
"""
from __future__ import annotations

import re
from datetime import date, datetime, timedelta

from . import koleksiyon_sema
from . import timeline as tl
from .service import ApiError, Defter, parse_day
from .ders_pdf import fold
from .koleksiyon import PAGE_COLLECTIONS
from .koleksiyon_store import note_json, schema_json
from .sayfalar import Links
from .vault import (COLLECTION_BY_KEY, COLLECTION_STYLE, HOME_COLLECTIONS, Collection, Note, Vault,
                    find_match, flat, md_plain, tr_fold)

JOURNAL_DEFAULT_DAYS = 60
JOURNAL_Q_LIMIT = 100
SEARCH_LIMIT = 50
SNIPPET = 120


def snippet(text: str, query: str, width: int = SNIPPET) -> str | None:
    text = flat(text or "")
    i = find_match(query, text)
    if i < 0:
        return None
    start = max(0, i - (width - len(query)) // 2)
    end = min(len(text), start + width)
    start = max(0, end - width)
    out = text[start:end].strip()
    return ("…" if start > 0 else "") + out + ("…" if end < len(text) else "")


def _first_line(rows) -> str | None:
    for r in rows:
        t = (r["text"] or r["transcript"] or "").strip()
        if t:
            return t.splitlines()[0][:160]
    return None


def _uniq(*lists: list[str]) -> list[str]:
    seen, out = set(), []
    for lst in lists:
        for x in lst:
            k = tr_fold(x)
            if k not in seen:
                seen.add(k)
                out.append(x)
    return out


def _preview(body: str) -> str | None:
    """Gün kartının gövde parçası: başlıklar, "(yazı yok)" ve kayıt satırlarının saat/tür öneki atılır."""
    t = re.sub(r"^#{1,6} .*$", "", body or "", flags=re.M)
    t = t.replace("(yazı yok)", "")
    t = re.sub(r"^\s*Kayıtlar:\s*$", "", t, flags=re.M)
    t = md_plain(t)
    t = re.sub(r"\b\d{1,2}:\d{2}\s*(?:·|\()[^—]{0,40}?—\s*", "", t)
    p = " ".join(t.split())[:320].strip()
    return p or None


class Notebook:
    def __init__(self, svc: Defter, vault: Vault, jstore=None, pdfs=None, covers=None):
        self.svc = svc
        self.vault = vault
        self.jstore = jstore
        self.pdfs = pdfs                 # ders_pdf.CoursePdfs ya da None
        self.covers = covers             # kapak.Covers ya da None (v1.6)
        self.links = Links(vault)        # [[bağlantı]] çözümü ve geri bağlantılar

    def _cover(self, key: str) -> str | None:
        return self.covers.for_key(key) if self.covers else None

    def _page_cover(self, n: Note) -> str | None:
        return self.covers.for_page(n.collection, n.title) if self.covers else None

    def _course_pdfs(self, n: Note) -> list[dict] | None:
        """Ders sayfasıysa PDF listesi (boş olabilir), değilse None."""
        if n.course is None:
            return None
        return [p.json() for p in self.pdfs.for_course(n.course)] if self.pdfs else []

    def _ensure_journal(self) -> bool:
        """Depo boşsa (ilk açılış) vault'tan bir kez eşzamanlı doldurur. Depo kullanılabilir mi?"""
        if self.jstore is None:
            return False
        if not self.jstore.has_rows():
            self.jstore.sync_from_vault()
        return self.jstore.has_rows()

    def _journal(self) -> dict:
        """gün → [JournalDoc]. Günlük deposu doluysa kaynak odur (Defter sahip); boşsa vault."""
        if self._ensure_journal():
            return {d: [doc] for d, doc in self.jstore.all_docs().items()}
        return self.vault.journal()

    def warm(self) -> None:
        """Açılışta önbelleği doldurur (ilk istek beklemesin). Hata yutulur."""
        try:
            self.vault.all_notes()
            self.vault.journal()
            if self.jstore is not None:
                self.jstore.sync_from_vault()
        except Exception:  # noqa: BLE001 — ısınma isteğe bağlı
            pass

    # ------------------------------------------------------------ yardımcılar

    def _card(self, col: Collection) -> dict:
        return {"key": col.key, "label": col.label, "icon": col.icon, "count": len(col.items),
                "emoji": col.emoji, "color": col.color, "cover": self._cover(col.key)}

    @staticmethod
    def _subtitle(n: Note, kind: str) -> str | None:
        if kind == "table":
            vals = [v for v in n.fields.values() if v][:2]
            return " · ".join(vals) or None
        if n.subtitle:
            return n.subtitle
        if n.url and not n.body_md:
            return None
        if n.parent_path:
            return " › ".join(n.parent_path)
        p = n.body_plain
        return p[:80] or None

    def _entry_rows(self, where: str = "", args: tuple = ()):
        with self.svc.db.read() as c:
            cond = f"{where} AND deleted_at IS NULL" if where else "WHERE deleted_at IS NULL"
            return c.execute(f"SELECT * FROM entries {cond} ORDER BY created_at, id", args).fetchall()

    def _today(self, now: datetime | None) -> date:
        return tl.day_of(now or datetime.now(tl.UTC))

    # ------------------------------------------------------------ /home

    def home(self, now: datetime | None = None) -> dict:
        today = self._today(now).isoformat()
        rows = self._entry_rows("WHERE day=?", (today,))
        cols = {c.key: c for c in self.vault.collections()}
        # Devam et: önce Durum'u "Okunuyor" olan kitaplar (canlı gerçek), sonra
        # Notion kartı. Notion kartı elle güncellenir ve bayatlar; bitmiş
        # ("Okundu") bir kitabı gösteriyorsa düşer.
        cont = [{"title": n.title, "collection": n.collection, "ref": n.ref, "emoji": n.emoji}
                for n in cols["kitaplar"].items
                if tr_fold(n.fields.get("Durum", "")) == tr_fold("Okunuyor")]
        seen = {tr_fold(c["title"]) for c in cont}
        devam = self.vault.home_meta().get("devam_et")
        for item in devam if isinstance(devam, list) else []:
            if not isinstance(item, dict):
                continue
            title = str(item.get("title") or "").strip()
            if not title or tr_fold(title) in seen:
                continue
            hit = next((n for key in COLLECTION_BY_KEY for n in cols[key].items
                        if tr_fold(n.title) == tr_fold(title)), None)
            if hit and tr_fold(hit.fields.get("Durum", "")) in {tr_fold("Okundu"), tr_fold("İzlendi")}:
                continue
            seen.add(tr_fold(title))
            cont.append({"title": title, "collection": hit.collection if hit else None,
                         "ref": hit.ref if hit else None, "emoji": hit.emoji if hit else None})
        journal = self._journal()
        entry_days = {r["day"] for r in self._entry_rows()}
        return {
            "today": {"day": today, "entry_count": len(rows), "first_line": _first_line(rows),
                      "has_journal": bool(journal.get(today))},
            "continue": cont,
            "collections": [self._card(cols[k]) for k in HOME_COLLECTIONS],
            "links": [self._card(cols["yer-imleri"])],
            "archive": [self._card(cols["arsiv"]),
                        {"key": "gunluk", "label": "Günlükler", "icon": "calendar",
                         "count": len(set(journal) | entry_days),
                         "emoji": COLLECTION_STYLE["gunluk"][0], "color": COLLECTION_STYLE["gunluk"][1],
                         "cover": None}],
            "mirror_exported": self.vault.mirror_exported(),
            "cover": self._cover("home"),
        }

    # ------------------------------------------------------------ /collections

    def collection(self, key: str, q: str | None = None, status: str | None = None) -> dict:
        col = self.vault.collection(key)
        if col is None:
            raise ApiError(404, "collection_not_found", f"koleksiyon yok: {key!r}")
        facets: dict[str, list[str]] = {}
        if col.kind == "table" and "Durum" in col.columns:
            counts: dict[str, int] = {}
            order: list[str] = []
            for n in col.items:
                v = n.fields.get("Durum")
                if v:
                    if v not in counts:
                        order.append(v)
                    counts[v] = counts.get(v, 0) + 1
            facets["Durum"] = sorted(order, key=lambda v: (-counts[v], order.index(v)))
        items = col.items
        if status:
            items = [n for n in items if tr_fold(n.fields.get("Durum", "")) == tr_fold(status)]
        q = (q or "").strip()
        out = []
        by_course: dict[str, list] = {}
        if self.pdfs and any(n.course is not None for n in items):
            for p in self.pdfs.scan():
                by_course.setdefault(fold(p.course), []).append(p)
        for n in items:
            if q and find_match(q, n.title) < 0 and not any(find_match(q, v) >= 0 for v in n.fields.values()):
                continue
            item = {"ref": n.ref, "title": n.title, "fields": n.fields,
                    "subtitle": self._subtitle(n, col.kind), "snippet": None,
                    "has_body": bool(n.body_md), "emoji": n.emoji}
            if n.rid:
                item["data"] = n.data
                item["notion"] = n.notion
            if n.url:
                item["url"] = n.url
            if n.parent_path and n.origin == "inbox":
                item["group"] = n.parent_path[0]
            if n.course is not None:
                item["pdf_count"] = len(by_course.get(fold(n.course), []))
            out.append(item)
        res = {"key": col.key, "label": col.label, "kind": col.kind, "columns": col.columns,
               "facets": facets, "intro": self.links.link_md(col.intro) if col.intro else None, "items": out,
               "editable": col.source == "koleksiyon", "schema": None,
               "pages": col.key in PAGE_COLLECTIONS,
               "emoji": col.emoji, "color": col.color, "cover": self._cover(col.key)}
        res["views"] = []
        if col.source == "koleksiyon":
            sema = self.vault.collection_sema(key)
            res["schema"] = koleksiyon_sema.apply(self._schema_with_options(key, col.items), sema)
            res["views"] = sema["views"]
        return res

    @staticmethod
    def _schema_with_options(key: str, items: list[Note]) -> list[dict]:
        """Şema + seçim alanlarında görülen değerler (sabit seçenekler önce)."""
        sch = schema_json(key) or []
        for f in sch:
            if f["type"] not in ("select", "multi"):
                continue
            seen: dict[str, int] = {}
            for n in items:
                v = (n.data or {}).get(f["key"])
                for x in (v if isinstance(v, list) else [v]):
                    if isinstance(x, str) and x.strip():
                        seen[x] = seen.get(x, 0) + 1
            extra = sorted((x for x in seen if x not in f["options"]), key=lambda x: (-seen[x], tr_fold(x)))
            f["options"] = f["options"] + extra
        return sch

    # ------------------------------------------------------------ /notes

    def note(self, ref: str) -> dict:
        n = self.vault.note(ref)
        if n is None:
            raise ApiError(404, "note_not_found", "not bulunamadı")
        out = note_json(n, editable=True)
        # Bağlantılar: düzenleyici ham gövdeyi ([[…]]) alır, okuyucu tıklanabilir hâlini.
        out["body_raw"] = n.edit_body if n.vpath else n.body_md
        out["body_md"] = self.links.link_md(n.body_md)
        out["backlinks"] = self.links.backlinks(n.ref)
        out["emoji"] = n.emoji
        out["cover"] = self._page_cover(n)
        if n.url:
            out["url"] = n.url
        pdfs = self._course_pdfs(n)
        if pdfs is not None:
            out["pdfs"] = pdfs
        return out

    def course_pdf(self, pid: str):
        p = self.pdfs.get(pid) if self.pdfs else None
        if p is None:
            raise ApiError(404, "pdf_not_found", "PDF bulunamadı")
        return p

    # ------------------------------------------------------------ günlük

    @staticmethod
    def _journal_json(doc) -> dict:
        return {"source": doc.source, "body_md": doc.body_md, "ozet": doc.ozet,
                "kisiler": doc.kisiler, "yerler": doc.yerler, "etiketler": doc.etiketler}

    def day_journal(self, day: str) -> list[dict]:
        if self._ensure_journal():
            d = self.jstore.get(day)
            if d is None:
                return []
            return [{"source": "defter" if d["edited"] else d["origin"], "body_md": d["body_md"],
                     "ozet": d["ozet"], "kisiler": d["kisiler"], "yerler": d["yerler"],
                     "etiketler": d["etiketler"]}] if (d["body_md"].strip() or d["ozet"]) else []
        return [self._journal_json(d) for d in self.vault.journal_day(day)]

    def extend_day(self, d: dict) -> dict:
        """`/v1/days/{day}` cevabına `journal` ekler; boş `fields`'i doldurur."""
        j = self.day_journal(d["day"])
        d["journal"] = j
        # v1.3: düzenlenebilir gün belgesi (yoksa null; ilk yazımda base_version 0).
        d["doc"] = self.jstore.get(d["day"]) if self._ensure_journal() else None
        f = d["fields"]
        if j:
            if not f.get("ozet"):
                f["ozet"] = next((x["ozet"] for x in j if x["ozet"]), None)
            for k in ("kisiler", "yerler", "etiketler"):
                if not f.get(k):
                    f[k] = _uniq(*(x[k] for x in j))
        return d

    def journal(self, from_s: str | None, to_s: str | None, q: str | None,
                now: datetime | None = None) -> dict:
        q = (q or "").strip()
        today = self._today(now)
        to_d = parse_day(to_s) if to_s else (None if q else today)
        from_d = parse_day(from_s) if from_s else (None if q else to_d - timedelta(days=JOURNAL_DEFAULT_DAYS))
        if from_d and to_d and from_d > to_d:
            raise ApiError(422, "invalid_range", "`from` `to`'dan sonra olamaz")

        def in_range(day: str) -> bool:
            return (from_d is None or day >= from_d.isoformat()) and (to_d is None or day <= to_d.isoformat())

        journal = self._journal()
        rows_by_day: dict[str, list] = {}
        for r in self._entry_rows():
            rows_by_day.setdefault(r["day"], []).append(r)
        days = sorted({d for d in journal if in_range(d)} | {d for d in rows_by_day if in_range(d)},
                      reverse=True)
        out = []
        for day in days:
            docs = journal.get(day, [])
            rows = rows_by_day.get(day, [])
            if q:
                texts = [x for doc in docs for x in (doc.body_md, doc.ozet, *doc.kisiler, *doc.yerler,
                                                     *doc.etiketler)]
                texts += [r["text"] or r["transcript"] or "" for r in rows]
                if not any(find_match(q, t) >= 0 for t in texts):
                    continue
            sources = list(dict.fromkeys([s for d in docs for s in d.source.split("+")] + (["defter"] if rows else [])))
            out.append({"day": day, "ozet": next((d.ozet for d in docs if d.ozet), None)
                        or _first_line(rows),
                        "kisiler": _uniq(*(d.kisiler for d in docs)),
                        "yerler": _uniq(*(d.yerler for d in docs)),
                        "etiketler": _uniq(*(d.etiketler for d in docs)),
                        "sources": sources, "entry_count": len(rows),
                        # Apple Günlük kartı gibi: özetin altında gövdeden kısa bir parça.
                        "onizleme": next((p for p in (_preview(d.body_md) for d in docs) if p), None)
                        or _first_line(rows)})
            if q and len(out) >= JOURNAL_Q_LIMIT:
                break
        return {"days": out}

    # ------------------------------------------------------------ /search

    def search(self, q: str | None) -> dict:
        q = (q or "").strip()
        if not q:
            raise ApiError(422, "query_required", "`q` boş olamaz")
        title_hits, other_hits, day_hits, entry_hits = [], [], [], []
        for n in self.vault.all_notes():
            if find_match(q, n.title) >= 0:
                title_hits.append(self._note_hit(n, snippet(n.body_plain, q)))
                continue
            field_val = next((v for v in n.fields.values() if find_match(q, v) >= 0), None)
            sn = snippet(field_val, q) if field_val else snippet(n.body_plain, q)
            if sn:
                other_hits.append(self._note_hit(n, sn))
        journal = self._journal()
        for day in sorted(journal, reverse=True):
            for doc in journal[day]:
                sn = snippet(md_plain(doc.body_md), q) or snippet(doc.ozet, q)
                if sn:
                    day_hits.append({"kind": "day", "ref": f"gun:{day}", "title": day,
                                     "snippet": sn, "collection": None, "day": day})
                    break
        for r in reversed(self._entry_rows()):
            sn = snippet(r["text"] or r["transcript"] or "", q)
            if sn:
                entry_hits.append({"kind": "entry", "ref": r["id"],
                                   "title": f"{r['day']} · {'Sesli kayıt' if r['kind'] == 'voice' else 'Not'}",
                                   "snippet": sn, "collection": None, "day": r["day"]})
        results = (title_hits + entry_hits + other_hits + day_hits)[:SEARCH_LIMIT]
        return {"results": results}

    @staticmethod
    def _note_hit(n: Note, sn: str | None) -> dict:
        return {"kind": "note", "ref": n.ref, "title": n.title, "snippet": sn,
                "collection": n.collection, "day": None, "emoji": n.emoji}
