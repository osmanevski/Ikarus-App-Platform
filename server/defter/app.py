"""Defter API v1 — HTTP katmanı (sözleşme: docs/API.md)."""
from __future__ import annotations

import json
import logging
import secrets
import threading
import uuid
from contextlib import asynccontextmanager
from typing import Literal

from fastapi import Depends, FastAPI, File, Form, Query, Request, UploadFile
from fastapi.exceptions import RequestValidationError
from fastapi.responses import FileResponse, JSONResponse, StreamingResponse
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, ValidationError
from starlette.exceptions import HTTPException as StarletteHTTPException

from . import asking
from .gcal import GoogleCalendar
from .audiostore import make_store
from .config import VERSION, Settings, load_settings
from .db import Database
from .bildirim import BildirimIn, Bildirimler, EylemIn
from .mesaj_eslesme import EslesmeIn, MesajEslesme
from .istatistik import Istatistik
from .harcama import HarcamaYukle, Harcamalar
from .ders_pdf import CoursePdfs
from .kapak import Covers
from .engine import EngineError, make_engine
from .journal import JournalStore
from .koleksiyon_store import CollectionStore, capture
from .eser_oneri import EserOneri
from .komut import Komut
from .apns import Apns
from .fields import FieldFiller
from .foto import MAX_BYTES as MAX_PHOTO_BYTES, MAX_THUMB_BYTES, PhotoStore, make_drive
from . import insights
from .engine import ClaudeEngine
from .notebook import Notebook
from .service import ApiError, Defter, Deps
from .transcribe import make_transcriber
from .vault import Vault

log = logging.getLogger("defter")


# ---------------------------------------------------------------- şemalar

class LocationPoint(BaseModel):
    id: str
    ts: AwareDatetime
    lat: float
    lon: float
    acc: float | None = None
    # "photo": Fotoğraflar kitaplığındaki bir çekimin saati ve konumu (görüntü gelmez).
    source: Literal["visit_arrival", "visit_departure", "significant", "record", "manual", "photo"]
    speed: float | None = None


class LocationsIn(BaseModel):
    points: list[LocationPoint]


class ActivitySegment(BaseModel):
    start: AwareDatetime
    end: AwareDatetime
    type: Literal["stationary", "walking", "running", "cycling", "automotive", "unknown"]
    confidence: Literal["low", "medium", "high"]


class ActivitiesIn(BaseModel):
    segments: list[ActivitySegment]


class EntryMeta(BaseModel):
    id: str
    created_at: AwareDatetime
    kind: Literal["voice", "text"]
    text: str | None = None
    lat: float | None = None
    lon: float | None = None
    acc: float | None = None
    duration_s: float | None = None


class CaptureBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    text: str


class PushDeviceBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    token: str = Field(..., min_length=64, max_length=200)
    ortam: Literal["sandbox", "production"]


class CommandResultBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status: Literal["yapildi", "hata"]
    message: str | None = Field(None, max_length=500)


class ScanBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    days: int = Field(7, ge=1, le=120)


class CollectionItemBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str | None = None
    data: dict | None = None
    body_md: str | None = None
    base_hash: str | None = None    # sayfa: düzenlemenin başladığı gövdenin özeti (çakışma)


class EntryPatch(BaseModel):
    model_config = ConfigDict(extra="forbid")
    text: str | None = None
    transcript: str | None = None


class PlacePatch(BaseModel):
    name: str
    # "map": uygulamanın Apple Haritalar'dan bulduğu ad; yalnız adsız yere yazılır.
    named_by: Literal["osman", "map"] = "osman"


class StayPatch(BaseModel):
    place_id: str | None = None
    name: str | None = None


class CalendarEventIn(BaseModel):
    """Sunucudan Google Takvim'e etkinlik (cihazsız işler: Hermes, Telegram)."""
    title: str
    start: str
    end: str | None = None
    location: str | None = None
    key: str | None = None
    calendar: str | None = None
    notes: str | None = None


class AskIn(BaseModel):
    question: str
    day: str | None = None
    context: list[dict] | None = None
    model: str | None = None
    history: list[dict] | None = None
    # İliştirilen fotoğraflar (önce /v1/photos ile güne eklenir); verilmezse soru fotoğraf
    # anıyorsa açık günün fotoğrafları modele gider.
    photos: list[str] | None = None
    # Ö6: sohbet kimliği (uygulamanın oturumu). Aynı kimlikle gelen sorular sunucuda açık kalan
    # aynı süreçte sorulur.
    conversation: str | None = None


# ---------------------------------------------------------------- uygulama

class DocPut(BaseModel):
    model_config = ConfigDict(extra="forbid")
    body_md: str
    base_version: int | None = None


class RestoreIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    version: int | None = None


def err(status: int, code: str, message: str) -> JSONResponse:
    return JSONResponse({"error": {"code": code, "message": message}}, status_code=status)


def build_app(settings: Settings | None = None, deps: Deps | None = None) -> FastAPI:
    settings = settings or load_settings()
    if deps is None:
        deps = Deps(db=Database(settings.db_path), tmp_dir=settings.tmp_dir,
                    transcriber=make_transcriber(settings.transcriber),
                    store=make_store(settings.audio_store),
                    engine=make_engine(settings.engine))
    svc = Defter(deps)
    vault = Vault(settings.vault)
    jstore = JournalStore(deps.db, vault, settings.journal_import)
    nb = Notebook(svc, vault, jstore, CoursePdfs(settings.ders_pdf), Covers(settings.kapak))
    kstore = CollectionStore(deps.db, vault)
    # v1.8: fotoğraflar sunucu diskinde (veri klasörü, gece yedeğine girer).
    # v1.8: fotoğrafın aslı Drive'da (sesle aynı depo); sunucuda önizleme, gelen kutusu, önbellek.
    photos = PhotoStore(deps.db, settings.data_dir / "foto", drive=make_drive(settings.photo_store),
                        thumbs=settings.data_dir / "foto-onizleme", cache=settings.data_dir / "foto-onbellek")
    stop_sync = threading.Event()
    # Alan doldurucu (Özet/Kişiler/Yerler/Etiketler): abonelikteki Sonnet; motor yoksa kapalı.
    llm = (lambda p: deps.engine._run(p, "sonnet")) if isinstance(deps.engine, ClaudeEngine) else None
    filler = FieldFiller(deps.db, svc, llm)
    # Kayıtlarda izlenen film → "Filmlere ekleyeyim mi?" önerisi; Osman onaylamadan yazmaz.
    oneri = EserOneri(deps.db, kstore, llm)
    # Kayıttaki açık "hatırlatıcı ekle / takvime ekle" komutu: telefon kart beklemeden yazar (25 Kas).
    komut = Komut(deps.db, llm)
    # Yeni iş olunca kapalı uygulama sessiz bildirimle uyandırılır (26 Kas).
    apns = Apns(deps.db)

    def komut_loop():
        while not stop_sync.wait(20):
            try:
                r = komut.scan()
                if r["made"]:
                    log.info("komut: %d yeni iş; uyandırma %s", len(r["made"]), apns.wake())
            except Exception:  # noqa: BLE001
                log.exception("komut turu")

    def oneri_loop():
        while not stop_sync.wait(60):
            try:
                r = oneri.scan()
                if r["suggested"]:
                    log.info("eser önerisi: %d yeni", len(r["suggested"]))
            except Exception:  # noqa: BLE001
                log.exception("eser önerisi turu")

    def fields_loop():
        while not stop_sync.wait(600):
            try:
                done = filler.run_once()
                if done:
                    log.info("alanlar dolduruldu: %s", ", ".join(done))
            except Exception:  # noqa: BLE001
                log.exception("alan doldurma turu")

    def sync_loop():
        # Geçiş bitene kadar vault'taki (Notion'dan gelen) yeni/değişen günler depoya akar;
        # Defter'de düzenlenmiş gün ezilmez (journal.py).
        while not stop_sync.wait(300):
            try:
                jstore.sync_from_vault()
            except Exception:  # noqa: BLE001 — bir tur kaçarsa sonraki dener
                log.exception("günlük eşitleme")

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        svc.start_worker()
        threading.Thread(target=nb.warm, name="defter-vault-warm", daemon=True).start()
        photos.kick()   # önceki çalışmadan Drive'a gidemeyen fotoğraflar
        threading.Thread(target=sync_loop, name="defter-journal-sync", daemon=True).start()
        threading.Thread(target=fields_loop, name="defter-fields", daemon=True).start()
        threading.Thread(target=oneri_loop, name="defter-eser-oneri", daemon=True).start()
        threading.Thread(target=komut_loop, name="defter-komut", daemon=True).start()
        yield
        stop_sync.set()
        svc.stop_worker()

    app = FastAPI(title="Defter API", version=VERSION, lifespan=lifespan)
    app.state.svc = svc
    app.state.notebook = nb
    app.state.journal = jstore
    app.state.kstore = kstore
    app.state.fields = filler
    app.state.oneri = oneri
    app.state.komut = komut
    app.state.apns = apns
    app.state.settings = settings

    @app.exception_handler(ApiError)
    async def _api_err(_r: Request, e: ApiError):
        return err(e.status, e.code, e.message)

    @app.exception_handler(EngineError)
    async def _engine_err(_r: Request, e: EngineError):
        return err(504 if e.code == "engine_timeout" else 502, e.code, e.message)

    @app.exception_handler(RequestValidationError)
    async def _val_err(_r: Request, e: RequestValidationError):
        first = e.errors()[0] if e.errors() else {}
        loc = ".".join(str(x) for x in first.get("loc", []) if x != "body")
        return err(422, "invalid_request", f"geçersiz istek: {loc} — {first.get('msg', '')}".strip())

    @app.exception_handler(StarletteHTTPException)
    async def _http_err(_r: Request, e: StarletteHTTPException):
        codes = {404: "not_found", 405: "method_not_allowed", 401: "unauthorized"}
        return err(e.status_code, codes.get(e.status_code, "http_error"), str(e.detail))

    def auth(request: Request) -> None:
        h = request.headers.get("authorization", "")
        scheme, _, tok = h.partition(" ")
        if scheme.lower() != "bearer" or not secrets.compare_digest(tok.strip(), settings.token):
            raise ApiError(401, "unauthorized", "geçerli bir Bearer token gerekli")

    A = [Depends(auth)]

    # Bildirim üreticileri (Hermes, betikler) ayrı ve dar bir anahtar taşır: yalnız bildirim uçları.
    def auth_bildirim(request: Request) -> None:
        h = request.headers.get("authorization", "")
        scheme, _, tok = h.partition(" ")
        tok = tok.strip()
        ok = scheme.lower() == "bearer" and (
            secrets.compare_digest(tok, settings.token)
            or (bool(settings.bildirim_token) and secrets.compare_digest(tok, settings.bildirim_token)))
        if not ok:
            raise ApiError(401, "unauthorized", "geçerli bir Bearer token gerekli")

    B = [Depends(auth_bildirim)]
    bildirimler = Bildirimler(deps.db)
    app.state.bildirimler = bildirimler
    nb.bildirimler = bildirimler   # İkarus Bildirimler sayfasındayken kartları bağlam olarak okur

    eslesme = MesajEslesme(deps.db)
    harcama = Harcamalar(deps.db)
    istatistik = Istatistik(svc)   # 23 Kas: istatistik paneli (gün özetleri)

    @app.post("/v1/harcamalar", dependencies=A)
    def harcama_yukle(body: HarcamaYukle):
        return harcama.yukle(body)

    @app.delete("/v1/harcamalar", dependencies=A)
    def harcama_sil(kaynak: str | None = Query(default=None, pattern=r"^(ekstre|posta)$")):
        return {"silinen": harcama.sil(kaynak)}

    @app.post("/v1/mesaj-eslesme", dependencies=A)
    def mesaj_eslesme_yaz(body: EslesmeIn):
        return eslesme.yaz(body)

    @app.delete("/v1/mesaj-eslesme", dependencies=A)
    def mesaj_eslesme_sil(gun: list[str] | None = Query(default=None)):
        return {"silinen": eslesme.sil(gun)}

    @app.post("/v1/bildirimler", dependencies=B)
    def bildirim_gonder(body: BildirimIn):
        return bildirimler.gonder(body)

    @app.get("/v1/bildirimler/eylemler", dependencies=B)
    def bildirim_eylemleri(kaynak: str = Query(min_length=1, max_length=60), sonra: AwareDatetime | None = None):
        return {"eylemler": bildirimler.eylemler(kaynak, sonra)}

    @app.get("/v1/bildirimler", dependencies=A)
    def bildirim_liste(gun: int = Query(default=30, ge=1, le=365)):
        return bildirimler.liste(gun)

    @app.post("/v1/bildirimler/{anahtar}/eylem", dependencies=A)
    def bildirim_eylem(anahtar: str, body: EylemIn):
        return bildirimler.eylem(anahtar, body.eylem)

    @app.get("/v1/health")
    def health():
        return {"ok": True, "version": VERSION, "engine": deps.engine.name}

    @app.post("/v1/locations", dependencies=A)
    def locations(body: LocationsIn):
        return svc.add_points([p.model_dump() for p in body.points])

    @app.post("/v1/activities", dependencies=A)
    def activities(body: ActivitiesIn):
        for s in body.segments:
            if s.end < s.start:
                raise ApiError(422, "invalid_segment", "segment `end` `start`'tan önce olamaz")
        return svc.add_activities([s.model_dump() for s in body.segments])

    @app.post("/v1/entries", dependencies=A)
    def create_entry(meta: str = Form(...), audio: UploadFile | None = File(None)):
        try:
            m = EntryMeta.model_validate(json.loads(meta))
        except (json.JSONDecodeError, ValidationError) as e:
            raise ApiError(422, "invalid_meta", f"`meta` geçersiz: {str(e)[:300]}") from e
        tmp = None
        if audio is not None and audio.filename is not None:
            settings.tmp_dir.mkdir(parents=True, exist_ok=True)
            tmp = settings.tmp_dir / f"upload-{uuid.uuid4()}.part"
            size = 0
            with tmp.open("wb") as f:
                while chunk := audio.file.read(1024 * 1024):
                    size += len(chunk)
                    if size > settings.max_audio_bytes:
                        f.close()
                        tmp.unlink(missing_ok=True)
                        raise ApiError(413, "audio_too_large", "ses dosyası 200 MB sınırını aşıyor")
                    f.write(chunk)
            if m.kind == "text":
                tmp.unlink(missing_ok=True)
                tmp = None
        entry, created = svc.create_entry(m.model_dump(), tmp)
        return JSONResponse(entry, status_code=202 if created else 200)

    @app.get("/v1/entries/{eid}", dependencies=A)
    def get_entry(eid: str):
        return svc.get_entry(eid)

    @app.get("/v1/entries/{eid}/audio", dependencies=A)
    def get_audio(eid: str):
        kind, src = svc.audio_source(eid)
        if kind == "path":
            return FileResponse(src, media_type="audio/m4a", filename=f"{eid}.m4a")
        return StreamingResponse(src, media_type="audio/m4a")

    @app.patch("/v1/entries/{eid}", dependencies=A)
    def patch_entry(eid: str, body: EntryPatch):
        return svc.patch_entry(eid, body.model_dump(exclude_unset=True))

    @app.get("/v1/days/{day}", dependencies=A)
    def get_day(day: str):
        d = nb.extend_day(svc.day(day))
        d["photos"] = photos.for_day(d["day"])
        d["mesaj_maddeleri"] = eslesme.gun(d["day"])   # mesajlardan günlük maddeleri, saatleriyle
        d["harcamalar"] = harcama.gun(d["day"])        # kart harcamaları (ekstre + Akbank postası)
        return d

    # ---- v1.3: günlük Defter'in (yazma, silme, sürümler) ----

    @app.put("/v1/days/{day}/doc", dependencies=A)
    def put_doc(day: str, body: DocPut):
        return jstore.put(day, body.model_dump())

    @app.post("/v1/days/{day}/fields", dependencies=A)
    def refresh_fields(day: str):
        return filler.fill(day)

    @app.delete("/v1/days/{day}", dependencies=A)
    def delete_day(day: str):
        # İlk içe alma (açılıştaki ısınma) bitmeden silinen gün, içe alma sonradan
        # ekleyince geri gelirdi: önce depo dolu olsun.
        nb._ensure_journal()
        return jstore.delete_day(day)

    @app.post("/v1/days/{day}/restore", dependencies=A)
    def restore_day(day: str, body: RestoreIn):
        return jstore.restore(day, body.model_dump())

    @app.get("/v1/days/{day}/versions", dependencies=A)
    def day_versions(day: str):
        return jstore.versions(day)

    @app.delete("/v1/entries/{eid}", dependencies=A)
    def delete_entry(eid: str):
        return jstore.delete_entry(eid)

    @app.post("/v1/entries/{eid}/restore", dependencies=A)
    def restore_entry(eid: str):
        return jstore.restore_entry(eid)

    @app.get("/v1/days", dependencies=A)
    def list_days(from_: str | None = Query(None, alias="from"), to: str | None = None):
        return svc.days(from_, to)

    @app.get("/v1/timeline/days", dependencies=A)
    def location_days(from_: str = Query(alias="from"), to: str = Query()):
        return svc.location_days(from_, to)

    @app.get("/v1/places", dependencies=A)
    def places():
        return svc.places()

    @app.get("/v1/places/days", dependencies=A)
    def place_days():
        return svc.place_days()

    @app.get("/v1/istatistik", dependencies=A)
    def istatistik_panel(yil: str | None = Query(default=None, pattern=r"^\d{4}$")):
        return istatistik.panel(yil)

    @app.patch("/v1/places/{pid}", dependencies=A)
    def patch_place(pid: str, body: PlacePatch):
        return svc.patch_place(pid, body.model_dump())

    @app.patch("/v1/timeline/stays/{sid}", dependencies=A)
    def patch_stay(sid: str, body: StayPatch):
        return svc.patch_stay(sid, body.model_dump(exclude_none=True))

    # ------------------------------------------------ v1.1 Notlarım (salt-okunur)

    @app.get("/v1/home", dependencies=A)
    def home():
        return nb.home()

    @app.get("/v1/collections/{key}", dependencies=A)
    def collection(key: str, q: str | None = None, status: str | None = None):
        return nb.collection(key, q, status)

    @app.post("/v1/collections/capture", dependencies=A)
    def collection_capture(body: CaptureBody):
        return capture(kstore, body.text, llm)

    # ---- v1.7: kayıtlardan eser önerisi (sorar, onaysız yazmaz) ----

    @app.get("/v1/suggestions", dependencies=A)
    def suggestions(status: Literal["pending", "accepted", "dismissed"] = "pending"):
        return oneri.list(status)

    @app.post("/v1/suggestions/scan", dependencies=A)
    def suggestions_scan(body: ScanBody | None = None):
        if oneri.llm is None:
            raise ApiError(503, "engine_unavailable", "eser önerisi için motor yok")
        return oneri.scan(days=(body or ScanBody()).days, limit=None)

    # ---- 25 Kas: kayıttaki açık komutlar (anımsatıcı/olay); telefon yazar, sonucu bildirir ----

    @app.get("/v1/commands", dependencies=A)
    def commands(status: Literal["bekliyor", "yapildi", "hata"] = "bekliyor"):
        return komut.list(status)

    @app.post("/v1/devices/push", dependencies=A)
    def device_push(body: PushDeviceBody):
        try:
            return apns.register(body.token, body.ortam)
        except ValueError as e:
            raise ApiError(422, "invalid_token", str(e)) from e

    @app.post("/v1/commands/{oid}/result", dependencies=A)
    def command_result(oid: str, body: CommandResultBody):
        return komut.sonuc(oid, body.status, body.message)

    @app.post("/v1/suggestions/{oid}/accept", dependencies=A)
    def suggestion_accept(oid: str):
        return oneri.accept(oid)

    @app.post("/v1/suggestions/{oid}/dismiss", dependencies=A)
    def suggestion_dismiss(oid: str):
        return oneri.dismiss(oid)

    @app.post("/v1/collections/{key}/items", dependencies=A)
    def collection_create(key: str, body: CollectionItemBody):
        return kstore.create(key, body.model_dump(exclude_unset=True))

    @app.patch("/v1/collections/{key}/items/{ref}", dependencies=A)
    def collection_patch(key: str, ref: str, body: CollectionItemBody):
        return kstore.patch(key, ref, body.model_dump(exclude_unset=True))

    @app.delete("/v1/collections/{key}/items/{ref}", dependencies=A)
    def collection_delete(key: str, ref: str):
        return kstore.delete(key, ref)

    @app.post("/v1/collections/{key}/items/{ref}/restore", dependencies=A)
    def collection_restore(key: str, ref: str):
        return kstore.restore(key, ref)

    @app.get("/v1/notes/{ref}", dependencies=A)
    def note(ref: str):
        return nb.note(ref)

    @app.get("/v1/ders-pdf/{pid}", dependencies=A)
    def ders_pdf(pid: str):
        p = nb.course_pdf(pid)
        # ASCII'ye inmeyen ad için Starlette `filename*=` (RFC 5987) yazar.
        return FileResponse(p.path, media_type="application/pdf", filename=p.file,
                            content_disposition_type="inline")

    @app.get("/v1/kapak/{cid}", dependencies=A)
    def kapak(cid: str):
        c = nb.covers.get(cid)
        if c is None:
            raise ApiError(404, "cover_not_found", "kapak bulunamadı")
        # Kimlik içeriğe bağlı: değişen dosya yeni kimlik alır, eskisi önbellekte kalabilir.
        return FileResponse(c.path, media_type=c.media_type,
                            headers={"Cache-Control": "private, max-age=31536000, immutable"})

    # ---- v1.8: fotoğraflar ve günlüğün özet sayıları ----

    @app.post("/v1/photos", dependencies=A)
    def add_photo(meta: str = Form(...), photo: UploadFile = File(...), thumb: UploadFile | None = File(None)):
        try:
            m = json.loads(meta)
            if not isinstance(m, dict):
                raise ValueError("nesne değil")
        except (json.JSONDecodeError, ValueError) as e:
            raise ApiError(422, "invalid_meta", f"`meta` geçersiz: {str(e)[:200]}") from e
        settings.tmp_dir.mkdir(parents=True, exist_ok=True)
        tmp = settings.tmp_dir / f"photo-{uuid.uuid4()}.part"
        size = 0
        with tmp.open("wb") as f:
            while chunk := photo.file.read(1024 * 1024):
                size += len(chunk)
                if size > MAX_PHOTO_BYTES:
                    f.close()
                    tmp.unlink(missing_ok=True)
                    raise ApiError(413, "photo_too_large", "fotoğraf 25 MB sınırını aşıyor")
                f.write(chunk)
        thumb_tmp = None
        if thumb is not None:
            # İstemcinin önizlemesi (küçük JPEG); fazla büyükse yok sayılır.
            thumb_tmp = settings.tmp_dir / f"photo-{uuid.uuid4()}.thumb"
            data = thumb.file.read(MAX_THUMB_BYTES + 1)
            if len(data) <= MAX_THUMB_BYTES:
                thumb_tmp.write_bytes(data)
            else:
                thumb_tmp = None
        p, created = photos.add(m, tmp, thumb_tmp)
        return JSONResponse(p, status_code=201 if created else 200)

    @app.get("/v1/photos/{pid}", dependencies=A)
    def get_photo(pid: str, boyut: str | None = Query(None)):
        # `?boyut=kucuk`: gün ızgarası için önizleme; yoksa tam boy (gerekirse Drive'dan).
        f = photos.file(pid, small=(boyut == "kucuk"))
        # Fotoğraf değişmez (kimlik istemcinin): uzun önbellek.
        return FileResponse(f.path, media_type=f.media_type,
                            headers={"Cache-Control": "private, max-age=31536000, immutable"})

    @app.delete("/v1/photos/{pid}", dependencies=A)
    def delete_photo(pid: str):
        return photos.delete(pid)

    @app.post("/v1/photos/{pid}/restore", dependencies=A)
    def restore_photo(pid: str):
        return photos.restore(pid)

    @app.get("/v1/insights", dependencies=A)
    def get_insights():
        with deps.db.read() as c:
            places = c.execute("SELECT COUNT(*) FROM places").fetchone()[0]
            entries = c.execute("SELECT COUNT(*) FROM entries WHERE deleted_at IS NULL").fetchone()[0]
        docs = jstore.all_docs() if nb._ensure_journal() else {}
        return insights.compute(docs, nb._today(None), places, entries, photos.count())

    @app.get("/v1/journal", dependencies=A)
    def journal(from_: str | None = Query(None, alias="from"), to: str | None = None,
                q: str | None = None):
        return nb.journal(from_, to, q)

    @app.get("/v1/search", dependencies=A)
    def search(q: str | None = None):
        return nb.search(q)

    gcal = GoogleCalendar()

    @app.post("/v1/calendar/events", dependencies=A)
    def calendar_event(body: CalendarEventIn):
        return gcal.add_event(body.title, body.start, body.end, body.location, body.key, body.calendar, body.notes)

    @app.post("/v1/ask/stream", dependencies=A)
    def ask_stream(body: AskIn):
        """Cevap yazıldıkça NDJSON: {"type":"delta","text"} satırları, sonda {"type":"done",…}
        (`/v1/ask` cevabının alanları) ya da {"type":"error","code","message"}."""
        import json as _json

        def lines():
            try:
                for ev in asking.ask_stream(nb, svc.d.engine, body.question, body.day, body.context,
                                            body.model, body.history, photos=photos, photo_ids=body.photos,
                                            conversation=body.conversation):
                    yield _json.dumps(ev, ensure_ascii=False) + "\n"
            except EngineError as e:
                yield _json.dumps({"type": "error", "code": e.code, "message": e.message}, ensure_ascii=False) + "\n"
            except ApiError as e:
                yield _json.dumps({"type": "error", "code": e.code, "message": e.message}, ensure_ascii=False) + "\n"
        return StreamingResponse(lines(), media_type="application/x-ndjson",
                                 headers={"X-Accel-Buffering": "no", "Cache-Control": "no-cache"})

    @app.get("/v1/ask/models", dependencies=A)
    def ask_models():
        eng = svc.d.engine
        return {"models": eng.models, "default": eng.default_model}

    @app.post("/v1/ask", dependencies=A)
    def ask(body: AskIn):
        if body.context is None and body.model is None and not body.history and not body.photos:
            return svc.ask(body.question, body.day)  # v1 gövdesi: eski davranış
        try:
            return asking.ask(nb, svc.d.engine, body.question, body.day, body.context,
                              body.model, body.history, photos=photos, photo_ids=body.photos)
        except EngineError as e:
            raise ApiError(504 if e.code == "engine_timeout" else 502, e.code, e.message)

    return app


def create_app() -> FastAPI:
    """uvicorn fabrikası: `uvicorn defter.app:create_app --factory`."""
    logging.basicConfig(level=logging.INFO)
    return build_app()

