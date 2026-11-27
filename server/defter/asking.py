"""v1.2 bağlamlı "Sor": açık sayfa bağlamı + vault araması + sohbet geçmişi.

Bağlam metni burada kurulur, motor (`engine.py`) yalnız metni modele verir.
Kaynak listesi yalnız bağlama gerçekten giren öğelerdir.
"""
from __future__ import annotations

import re
from datetime import datetime

from . import eylem
from . import timeline as tl
from .engine import MODELS
from .notebook import Notebook
from .service import ApiError, parse_day
from .vault import tr_fold

NOTE_CHARS = 12000        # tek notun bağlama giren en çok uzunluğu
COLLECTION_ROWS = 2000    # tablo koleksiyonundan en çok satır (Filmler 727; sıkı biçimde ~25k token)
PAGE_ROWS = 150          # sayfa koleksiyonundan en çok kayıt
SEARCH_HITS = 8
HISTORY_TURNS = 6
MAX_SOURCES = 4
# Soru bunlardan birini anıyorsa günün fotoğrafları modele gider (tr_fold'lanmış kökler).
PHOTO_WORDS = ("foto", "resim", "gorsel", "davetiye", "bilet", "afis", "belge", "kagit",
               "ekran goruntusu", "goruntu", "fis", "makbuz", "recete", "menu", "tabela")
_CITE = re.compile(r"\s*\[(?:kayıt|kayit|entry|note|not|day|gün):[^\]]{1,80}\]")

# Soru sözcüğü sayılmayan kısa/işlev sözcükleri (tr_fold'lanmış biçimde).
STOP = {tr_fold(w) for w in """
ve veya ile ama fakat ki de da mi mı mu mü ne neden nasıl nerede ne zaman hangi hangisi kim
iyi iyisi kötü kötüsü güzel güzeli
bu şu o bir için gibi kadar daha en çok az var yok mı mıydı miydi muydu müydü
ben sen biz siz onlar beni bana benim bende benden bunu buna bunun şunu şuna
olan oldu olur olmuş etti eder yaptım yaptı yaptın yapıyorum
""".split()}
WORD = re.compile(r"[0-9A-Za-zÇĞİÖŞÜçğıöşüÂâÎîÛû]+")


def keywords(question: str) -> list[str]:
    out, seen = [], set()
    for w in WORD.findall(question or ""):
        f = tr_fold(w)
        if len(f) < 4 or f in STOP or f in seen:
            continue
        seen.add(f)
        out.append(w)
    return out[:6]


def _day_block(nb: Notebook, day: str, photos=None) -> tuple[str, list[dict]]:
    d = nb.extend_day(nb.svc.day(day))
    lines = [f"## Gün {day} (gün 05:00'te başlar)"]
    for j in d.get("journal", []):
        if j.get("ozet"):
            lines.append(f"Özet ({j['source']}): {j['ozet']}")
        if j.get("body_md"):
            lines.append(j["body_md"][:NOTE_CHARS])
    stays = [it for it in d["timeline"] if it["type"] == "stay"]
    if stays:
        lines.append("Duraklar: " + "; ".join(
            f"{it['start'][11:16]}–{(it['end'] or '')[11:16]} {(it['place'] or {}).get('name') or 'adsız yer'}"
            for it in stays))
    src = [{"kind": "day", "ref": f"gun:{day}", "title": f"{day} günü", "collection": None, "day": day}]
    for e in d["entries"]:
        t = (e.get("text") or e.get("transcript") or "").strip()
        if t:
            lines.append(f"- [kayıt:{e['id']}] {e['created_at'][11:16]} {t}")
            src.append({"kind": "entry", "ref": e["id"], "title": t.splitlines()[0][:80],
                        "collection": None, "day": day})
    if photos is not None:
        ps = photos.for_day(day)
        if ps:
            lines.append(f"Fotoğraflar: {len(ps)} adet (" + ", ".join(_photo_label(p) for p in ps) + ")")
    if len(lines) == 1:
        lines.append("(bu gün için kayıt yok)")
    return "\n".join(lines), src


def _photo_label(p: dict) -> str:
    t = (p.get("taken_at") or p.get("created_at") or "")[11:16]
    return (t or "saat yok") + (" · bir kayda bağlı" if p.get("entry_id") else "")


def wants_photos(question: str) -> bool:
    q = tr_fold(question or "")
    return any(w in q for w in PHOTO_WORDS)


def pick_images(photos, days: list[str], ids: list[str] | None, question: str) -> list[tuple]:
    """Modele gidecek fotoğraflar: açıkça iliştirilenler, yoksa soru fotoğraf anıyorsa günün
    fotoğrafları (en yenileri, en çok MAX). Dosyası alınamayan atlanır."""
    if photos is None:
        return []
    chosen: list[dict] = []
    if ids:
        for d in days:
            chosen += [p for p in photos.for_day(d) if p["id"] in ids]
        missing = [i for i in ids if i not in {p["id"] for p in chosen}]
        chosen += [{"id": i} for i in missing]
    elif wants_photos(question):
        for d in days:
            chosen += photos.for_day(d)
        chosen = chosen[-4:]
    out = []
    for p in chosen[:4]:
        try:
            f = photos.file(p["id"])
        except ApiError:
            continue
        out.append((f.path, "fotoğraf " + _photo_label(p) if p.get("created_at") else "iliştirilen fotoğraf"))
    return out


def tidy(answer: str) -> str:
    """İç kimlik atıflarını ([kayıt:…]) cevaptan siler."""
    return _CITE.sub("", answer or "").strip()


def trim_sources(answer: str, sources: list[dict]) -> list[dict]:
    """Kaynaklar yalnız işe yarayanlar: açık sayfa (ilk kaynak) ve cevapta adı geçenler;
    en çok MAX_SOURCES. Önceden soruyla ilgisiz arama sonuçları da diziliyordu."""
    a = tr_fold(answer or "")
    keep = []
    for i, s in enumerate(sources):
        if i == 0 and s["kind"] in ("day", "note", "collection"):
            keep.append(s)
            continue
        head = tr_fold((s.get("title") or "")[:24]).strip()
        if len(head) >= 6 and head in a:
            keep.append(s)
    return keep[:MAX_SOURCES]


def _note_block(nb: Notebook, ref: str) -> tuple[str, list[dict]]:
    n = nb.note(ref)
    head = f"## Not: {n['title']} ({n['collection']})"
    if n["parent_path"]:
        head += f" — konum: {' › '.join(n['parent_path'])}"
    fields = "; ".join(f"{k}: {v}" for k, v in n["fields"].items() if v)
    body = (n["body_md"] or "")[:NOTE_CHARS]
    text = "\n".join(x for x in (head, fields, body) if x)
    return text, [{"kind": "note", "ref": n["ref"], "title": n["title"],
                   "collection": n["collection"], "day": None}]


def _collection_block(nb: Notebook, key: str) -> tuple[str, list[dict]]:
    """Açık koleksiyon. Tablo bütünüyle ve sütunlarıyla girer: "en iyisi hangisi" gibi bir soru
    puan, durum ve platformlara bakmadan cevaplanamaz; ilk N satır alfabetik bir dilim olur."""
    c = nb.collection(key)
    items = c["items"]
    lines = [f"## Koleksiyon: {c['label']} ({len(items)} kayıt)"]
    if c.get("intro"):
        lines.append(c["intro"][:2000])
    if c["kind"] == "table" and c["columns"]:
        cols = c["columns"]
        lines.append("Tablo, her satır bir kayıt; boş hücre = değer yok:")
        lines.append(" | ".join(cols))
        for it in items[:COLLECTION_ROWS]:
            cells = [it["title"]] + [str(it["fields"].get(k) or "").replace("|", "/") for k in cols[1:]]
            lines.append(" | ".join(cells))
        cap = COLLECTION_ROWS
    else:
        for it in items[:PAGE_ROWS]:
            extra = it.get("subtitle") or it.get("snippet") or ""
            lines.append(f"- {it['title']}" + (f" — {extra}" if extra else ""))
        cap = PAGE_ROWS
    if len(items) > cap:
        lines.append(f"(… {len(items) - cap} kayıt daha; aramayla ulaşılır)")
    return "\n".join(lines), [{"kind": "collection", "ref": key, "title": c["label"],
                               "collection": key, "day": None}]


def _home_block(nb: Notebook) -> tuple[str, list[dict]]:
    h = nb.home()
    lines = ["## Ana Sayfa",
             "Devam et: " + (", ".join(c["title"] for c in h["continue"]) or "yok"),
             "Koleksiyonlar: " + ", ".join(f"{c['label']} {c['count']}"
                                           for c in h["collections"] + h["links"] + h["archive"])]
    return "\n".join(lines), []


def _alerts_block(nb: Notebook) -> tuple[str, list[dict]]:
    """Bildirimler sayfası (21 Kas): açık kartlar, son özet ve taramalar, yakın zamanda kapananlar."""
    store = getattr(nb, "bildirimler", None)
    if store is None:
        raise ApiError(404, "not_found", "bildirim deposu yok")
    l = store.liste(gun=7)
    lines = ["## Bildirimler", f"Açık: {len(l['acik'])}"]
    for b in l["acik"]:
        extra = f" — yapılacak: {b['yapilacak']}" if b.get("yapilacak") else ""
        lines.append(f"- [{b['seviye']}] {b['baslik']} ({b['kaynak']}, {b['sayac']}. kez){extra}")
    ozet = [b for b in l["digerleri"] if b["tur"] == "ozet"][:2]
    for b in ozet:
        lines += ["", f"### Özet: {b['baslik']} ({b['son'][:10]})", (b.get("metin") or "")[:1500]]
    tarama = [b for b in l["digerleri"] if b["tur"] == "tarama"][:5]
    if tarama:
        lines += ["", "Son taramalar:"] + [f"- {b['kaynak']}: {b['baslik']} ({b['son'][:16]})" for b in tarama]
    kapanan = [b for b in l["digerleri"] if b["durum"] == "cozuldu"][:8]
    if kapanan:
        lines += ["", "Son kapananlar:"]
        lines += [f"- {b['baslik']} ({b['kaynak']}; " + (f"Osman '{b['eylem']}' dedi" if b.get("eylem") else "düzeldi")
                  + ")" for b in kapanan]
    return "\n".join(lines), []


def mentioned_collections(nb: Notebook, question: str) -> list[str]:
    """Soruda adı (ya da adının kökü: "kitaplarımdan" → Kitaplar) geçen koleksiyonların anahtarları."""
    q = tr_fold(question or "")
    try:
        h = nb.home()
    except ApiError:
        return []
    out = []
    for c in h.get("collections", []) + h.get("links", []):
        label = tr_fold(c.get("label") or "")
        stem = label[:max(4, len(label) - 3)] if len(label) > 5 else label
        if stem and stem in q:
            out.append(c["key"])
    return out[:2]


def build_context(nb: Notebook, question: str, day: str | None,
                  context: list[dict] | None, photos=None, days: list[str] | None = None) -> tuple[str, list[dict]]:
    blocks: list[str] = []
    sources: list[dict] = []
    if context is None:  # v1 davranışı: günün bağlamı
        context = [{"kind": "day", "day": day}]
    for item in context[:6]:
        kind = item.get("kind")
        try:
            if kind == "day":
                d = item.get("day") or day
                d = parse_day(d).isoformat() if d else tl.day_of(datetime.now(tl.UTC)).isoformat()
                b, s = _day_block(nb, d, photos)
                if days is not None:
                    days.append(d)
            elif kind == "note" and item.get("ref"):
                b, s = _note_block(nb, item["ref"])
            elif kind == "collection" and item.get("key"):
                b, s = _collection_block(nb, item["key"])
            elif kind == "home":
                b, s = _home_block(nb)
            elif kind == "alerts":
                b, s = _alerts_block(nb)
            else:
                continue
        except ApiError:
            continue  # silinmiş/bilinmeyen bağlam soruyu düşürmesin
        if not blocks:
            b = "# Osman'ın şu an açık sayfası\n" + b
        blocks.append(b)
        sources += s

    # Soruda adı geçen koleksiyon da bağlama girer (Bugün'deyken "kitaplarımdan öner" gibi; 21 Kas).
    have = {s["ref"] for s in sources if s["kind"] == "collection"}
    for key in mentioned_collections(nb, question):
        if key in have or len(blocks) >= 6:
            continue
        try:
            b, s = _collection_block(nb, key)
        except ApiError:
            continue
        blocks.append(b)
        sources += s

    seen = {(s["kind"], s["ref"]) for s in sources}
    hits: list[dict] = []
    for w in keywords(question):
        try:
            for r in nb.search(w)["results"]:
                if (r["kind"], r["ref"]) not in seen:
                    seen.add((r["kind"], r["ref"]))
                    hits.append(r)
        except ApiError:
            pass
        if len(hits) >= SEARCH_HITS * 2:
            break
    hits = hits[:SEARCH_HITS]
    if hits:
        lines = ["## Arama sonuçları (soru sözcükleriyle, vault geneli)"]
        for r in hits:
            where = r.get("collection") or r.get("day") or ""
            lines.append(f"- [{r['kind']}:{r['ref']}] {r['title']} ({where}): {r.get('snippet') or ''}")
        blocks.append("\n".join(lines))
        sources += [{"kind": r["kind"], "ref": r["ref"], "title": r["title"],
                     "collection": r.get("collection"), "day": r.get("day")} for r in hits]
    return "\n\n".join(blocks), sources


def ask(nb: Notebook, engine, question: str, day: str | None, context: list[dict] | None,
        model: str | None, history: list[dict] | None, photos=None, photo_ids: list[str] | None = None) -> dict:
    if not (question or "").strip():
        raise ApiError(422, "question_required", "`question` boş olamaz")
    if model and model not in {m["id"] for m in getattr(engine, "models", MODELS)}:
        raise ApiError(422, "model_unknown", f"bilinmeyen model: {model!r}")
    days: list[str] = []
    text, sources = build_context(nb, question, day, context, photos, days)
    if not days and photo_ids:
        days.append(parse_day(day).isoformat() if day else tl.day_of(datetime.now(tl.UTC)).isoformat())
    images = pick_images(photos, days, photo_ids, question)
    hist = [h for h in (history or []) if h.get("role") in ("user", "assistant") and h.get("text")]
    now = datetime.now(tl.TZ)
    today = tl.day_of(datetime.now(tl.UTC)).isoformat()
    a = engine.ask_text(question, text, hist[-HISTORY_TURNS:], model, eylem.prompt(now, today),
                        images=images or None)
    # v1.8: önerilen işler bloktan ayrıştırılır; sunucu hiçbirini yapmaz, uygulama onay kartı gösterir.
    answer, actions = eylem.extract(a.answer)
    actions, notes = eylem.resolve_edits(actions, lambda k: nb.collection(k))
    answer = tidy(answer + ("\n\n" + "\n".join(notes) if notes else ""))
    return {"answer": answer, "sources": trim_sources(answer, sources), "engine": a.engine,
            "model": a.model, "actions": actions, "photos_seen": len(images)}


FENCE_START = "```"
HOLD = 16   # sonda yarım kalmış olabilecek ``` ya da [kayıt: gösterilmez, bir sonraki parçayı bekler


def visible_prefix(text: str) -> str:
    """Akışta gösterilebilecek kısım: iş bloğu (```ikarus-eylem) ve sonrası hiç gösterilmez; sondaki
    yarım kalmış ` ya da [ (blok ya da atıf başlangıcı olabilir) bir sonraki parçayı bekler.
    Bitince cevabın temiz hâli bunun yerine geçer."""
    i = text.find(FENCE_START + eylem.FENCE)
    if i >= 0:
        return text[:i]
    start = max(0, len(text) - HOLD)
    j = max(text.rfind("`", start), text.rfind("[", start))
    if j >= 0 and "]" not in text[j:]:
        while j > 0 and text[j] == "`" and text[j - 1] == "`":
            j -= 1   # ``` dizisinin başından kes
        return text[:j]
    return text


def ask_stream(nb: Notebook, engine, question: str, day: str | None, context: list[dict] | None,
               model: str | None, history: list[dict] | None, photos=None, photo_ids: list[str] | None = None,
               conversation: str | None = None):
    """`ask` ile aynı iş, cevap yazıldıkça: {"type":"delta","text"} … {"type":"done", …ask alanları}."""
    if not (question or "").strip():
        raise ApiError(422, "question_required", "`question` boş olamaz")
    if model and model not in {m["id"] for m in getattr(engine, "models", MODELS)}:
        raise ApiError(422, "model_unknown", f"bilinmeyen model: {model!r}")
    days: list[str] = []
    text, sources = build_context(nb, question, day, context, photos, days)
    if not days and photo_ids:
        days.append(parse_day(day).isoformat() if day else tl.day_of(datetime.now(tl.UTC)).isoformat())
    images = pick_images(photos, days, photo_ids, question)
    hist = [h for h in (history or []) if h.get("role") in ("user", "assistant") and h.get("text")]
    now = datetime.now(tl.TZ)
    today = tl.day_of(datetime.now(tl.UTC)).isoformat()
    full, shown, final = "", 0, None
    for ev in engine.stream_text(question, text, hist[-HISTORY_TURNS:], model, eylem.prompt(now, today),
                                 images=images or None, session=conversation):
        if ev["type"] == "delta":
            full += ev["text"]
            vis = visible_prefix(full)
            if len(vis) > shown:
                yield {"type": "delta", "text": vis[shown:]}
                shown = len(vis)
        elif ev["type"] == "status":
            yield ev
        elif ev["type"] == "result":
            final = ev
    answer, actions = eylem.extract((final or {}).get("text") or full)
    actions, notes = eylem.resolve_edits(actions, lambda k: nb.collection(k))
    answer = tidy(answer + ("\n\n" + "\n".join(notes) if notes else ""))
    yield {"type": "done", "answer": answer, "sources": trim_sources(answer, sources),
           "engine": (final or {}).get("engine"), "model": (final or {}).get("model"),
           "actions": actions, "photos_seen": len(images)}
