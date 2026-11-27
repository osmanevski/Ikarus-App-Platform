"""Zaman çizelgesi türetimi — saf fonksiyonlar, HTTP ve veritabanından bağımsız.

Girdi ham noktalar, CoreMotion segmentleri, bilinen yerler ve durak düzeltmeleri;
çıktı duraklar, hareketler, 48 dilimlik grid ve (gerekirse) yeni açılacak yerler.
Aynı girdi her zaman aynı çıktıyı ve aynı kimlikleri verir.
"""
from __future__ import annotations

import os

import math
import uuid
from dataclasses import dataclass, field, replace
from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo

TZ = ZoneInfo("Europe/Istanbul")
UTC = timezone.utc
DAY_SHIFT = timedelta(hours=5)

STAY_RADIUS_M = 150.0
STAY_MIN = timedelta(minutes=10)
PLACE_BIND_M = 120.0
MAX_ACC_M = 1000.0
SLOT = timedelta(minutes=30)
SLOTS_PER_DAY = 48
WINDOW_MARGIN = timedelta(hours=12)

MOVE_MODES = ("walking", "running", "cycling", "automotive", "flight", "unknown",
              # Toplu taşıma yalnız Google geçmişinden gelir (CoreMotion ayırmaz).
              "bus", "tram", "subway", "train", "ferry")
# Uçuş: yolun bir bacağı en az 100 km ve 300 km/s üstü (araçla imkânsız).
FLIGHT_LEG_M = 100_000.0
FLIGHT_KMH = 300.0
CONFIDENCE_WEIGHT = {"low": 0.5, "medium": 0.75, "high": 1.0}

# Kimlikler deterministik: aynı ham veri → aynı durak/hareket/yer kimliği.
NS = uuid.UUID("6f1c0d3e-2b7a-4f5e-9d61-0c8a1e4b2d77")


def stable_id(*parts: str) -> str:
    return str(uuid.uuid5(NS, ":".join(parts)))


# ---------------------------------------------------------------- gün sınırı

def to_istanbul(ts: datetime) -> datetime:
    if ts.tzinfo is None:
        raise ValueError("saat dilimsiz zaman damgası")
    return ts.astimezone(TZ)


def day_of(ts: datetime) -> date:
    """`day_of(ts) = (ts_istanbul - 5h).date()` — 00:00–04:59 önceki güne aittir."""
    return (to_istanbul(ts) - DAY_SHIFT).date()


def day_bounds(day: date) -> tuple[datetime, datetime]:
    """Günün [05:00, ertesi 05:00) aralığı, UTC olarak. DST'ye dayanıklı."""
    start = datetime(day.year, day.month, day.day, 5, 0, tzinfo=TZ)
    nxt = day + timedelta(days=1)
    end = datetime(nxt.year, nxt.month, nxt.day, 5, 0, tzinfo=TZ)
    return start.astimezone(UTC), end.astimezone(UTC)


# ---------------------------------------------------------------- modeller

@dataclass(frozen=True)
class Point:
    id: str
    ts: datetime
    lat: float
    lon: float
    acc: float | None = None
    source: str = "record"
    speed: float | None = None  # m/s


@dataclass(frozen=True)
class Activity:
    start: datetime
    end: datetime
    type: str
    confidence: str = "medium"


@dataclass(frozen=True)
class Place:
    id: str
    name: str | None
    named_by: str | None
    lat: float
    lon: float


@dataclass(frozen=True)
class Correction:
    stay_id: str
    place_id: str
    start: datetime
    end: datetime


@dataclass(frozen=True)
class EntryRef:
    id: str
    created_at: datetime


@dataclass
class Stay:
    id: str
    start: datetime
    end: datetime
    lat: float
    lon: float
    from_visit: bool
    place_id: str | None = None
    entry_ids: list[str] = field(default_factory=list)


@dataclass
class Move:
    id: str
    start: datetime
    end: datetime
    mode: str
    distance_m: float
    path: list[tuple[float, float]]
    entry_ids: list[str] = field(default_factory=list)


@dataclass
class Slot:
    start: datetime
    place_id: str | None
    moving: bool


@dataclass
class DayTimeline:
    day: date
    stays: list[Stay]
    moves: list[Move]
    grid: list[Slot]
    new_places: list[Place]
    places: dict[str, Place]

    def items(self) -> list[Stay | Move]:
        return sorted([*self.stays, *self.moves], key=lambda x: (x.start, x.end))


# ---------------------------------------------------------------- geometri

def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371008.8
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = p2 - p1
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


def path_length_m(path: list[tuple[float, float]]) -> float:
    return sum(haversine_m(*a, *b) for a, b in zip(path, path[1:]))


def _overlap(a0: datetime, a1: datetime, b0: datetime, b1: datetime) -> timedelta:
    d = min(a1, b1) - max(a0, b0)
    return d if d > timedelta(0) else timedelta(0)


# ---------------------------------------------------------------- durak tespiti

# Sahte konum: konum uygulamalarının "sabit konum" denemesinde iOS tam aynı noktayı bildirir; o nokta
# gerçek bir ziyaret değildir. Koordinatlar koda yazılmaz (public kopya, 27 Kas 2026), ortamdan gelir:
#   DEFTER_SAHTE_KONUM="enlem,boylam;enlem,boylam"
FAKE_LOCATIONS: set[tuple[float, float]] = set()
for _pair in (os.environ.get("DEFTER_SAHTE_KONUM") or "").split(";"):
    try:
        _la, _lo = (float(x) for x in _pair.split(","))
        FAKE_LOCATIONS.add((round(_la, 6), round(_lo, 6)))
    except ValueError:
        pass


# Birebir eşleşme yetmez: sahte konumdayken çekilen fotoğrafın koordinatı 6. ondalıkta farklı
# yuvarlanabiliyor (0,25 m). Gerçek bir GPS ölçümü bir noktanın 1 m yakınına neredeyse hiç düşmez:
# 1 m içi sahte, ötesi (4 ondalığa yuvarlanmış 6 m'lik fotoğraf, 11 m'deki ziyaret) gerçek sayılır.
FAKE_RADIUS_M = 1.0


def is_fake(lat: float | None, lon: float | None) -> bool:
    if lat is None or lon is None:
        return False
    la, lo = float(lat), float(lon)
    if (round(la, 6), round(lo, 6)) in FAKE_LOCATIONS:
        return True
    return any(abs(la - fa) < 0.0002 and abs(lo - fo) < 0.0002 and haversine_m(la, lo, fa, fo) <= FAKE_RADIUS_M
               for fa, fo in FAKE_LOCATIONS)


# Işınlanma: uçağın bile yapamayacağı hızla uzağa gidip geri dönen noktalar sahte konum
# denemesidir (Osman, 19 Kas: 12 Kasım'da Bakü). Tek nokta da olabilir, bir küme de.
TELEPORT_KMH = 900.0
# Çizelge türetme kurallarının sürümü: değişince türetilmiş özetler (istatistik) yeniden hesaplanır.
TURETIM_SURUMU = "2026-11-23-sahte1m"
GAP_MIN_S = 3 * 3600
SPEED_MIN_S = 120          # bundan kısa yolculukta hızdan tür tahmin edilmez
WALK_MAX_S = 2 * 3600      # hızdan 'yürüyüş' en çok bu kadar sürebilir
CYCLE_MAX_M = 25_000.0     # hızdan 'bisiklet' en çok bu kadar uzun
CYCLE_MAX_S = 3 * 3600
GAP_MAX_KMH = 2.0
TELEPORT_MIN_KM = 50.0
TELEPORT_MAX_AWAY = timedelta(hours=48)


def _jump(a: Point, b: Point) -> bool:
    km = haversine_m(a.lat, a.lon, b.lat, b.lon) / 1000
    hours = max((b.ts - a.ts).total_seconds(), 1.0) / 3600
    return km >= TELEPORT_MIN_KM and km / hours > TELEPORT_KMH


def drop_teleports(pts: list[Point]) -> list[Point]:
    """Sıralı noktalarda: i→i+1 ışınlanma, ardından j→j+1 ışınlanmayla i'nin yanına
    dönüş varsa i+1..j atılır. Dönüşü olmayan sıçrama (gerçek uçuş) kalır."""
    out = list(pts)
    i = 0
    while i + 1 < len(out):
        if not _jump(out[i], out[i + 1]):
            i += 1
            continue
        back = None
        for j in range(i + 1, len(out) - 1):
            if out[j].ts - out[i + 1].ts > TELEPORT_MAX_AWAY:
                break
            if _jump(out[j], out[j + 1]) and \
                    haversine_m(out[i].lat, out[i].lon, out[j + 1].lat, out[j + 1].lon) / 1000 < TELEPORT_MIN_KM:
                back = j
                break
        if back is None:
            i += 1
            continue
        del out[i + 1:back + 1]
    # Pencerenin başında ya da sonunda kalan tek hatalı nokta: dönüşü pencere dışında kaldığı için
    # yukarıdaki kural görmez (12 Kas: Google'ın Hazar kıyısındaki noktası günün ilk noktasıydı).
    if len(out) >= 3 and _jump(out[0], out[1]) and not _jump(out[1], out[2]):
        del out[0]
    if len(out) >= 3 and _jump(out[-2], out[-1]) and not _jump(out[-3], out[-2]):
        del out[-1]
    return out


# Fotoğraf noktası başkasının konumu olabilir (AirDrop, kaydedilen görsel: çekenin GPS'i ve
# saati gelir). Aynı yerde art arda çekilmiş fotoğraflar bir grup sayılır ve grup,
# kendinden önceki ve sonraki noktayla (kendi verimiz ya da kabul edilmiş fotoğraf) tartılır:
# - 3 saat içinde tek komşusu varsa ve ona 2 km'den uzak, 300 km/s'ten hızlı gidilmesi
#   gerekiyorsa, ya da
# - iki komşu 24 saat içindeyken gruba uğramak yoldan 100 km/s'ten hızlı sapmayı
#   gerektiriyorsa grup atılır.
# Hızda süre en az 15 dk alınır: Google'ın rota noktaları kabadır, dakikalık farkta yanıltır.
FOREIGN_WINDOW = timedelta(hours=3)
FOREIGN_SPAN = timedelta(hours=24)
FOREIGN_MIN_M = 2000.0
FOREIGN_KMH = 300.0
FOREIGN_ROUND_KMH = 100.0
FOREIGN_MIN_S = 900.0
# Uçak inişte şehir üzerinde tur atar (~35 km sapma); başka şehirden gelen fotoğrafta sapma yüzlerce km.
FOREIGN_DETOUR_M = 50_000.0


def _kmh(a: Point, b: Point) -> float:
    return (haversine_m(a.lat, a.lon, b.lat, b.lon) / 1000) / (max(abs((a.ts - b.ts).total_seconds()), FOREIGN_MIN_S) / 3600)


def _foreign_run(run: list[Point], prev: Point | None, nxt: Point | None) -> bool:
    both = prev is not None and nxt is not None and nxt.ts - prev.ts <= FOREIGN_SPAN
    if not both:
        # Tek yanda komşu var: yalnız hıza bakılabilir.
        for q, p in ((prev, run[0]), (nxt, run[-1])):
            if q is not None and abs(q.ts - p.ts) <= FOREIGN_WINDOW \
                    and haversine_m(p.lat, p.lon, q.lat, q.lon) > FOREIGN_MIN_M and _kmh(p, q) > FOREIGN_KMH:
                return True
        return False
    if prev is None or nxt is None or nxt.ts - prev.ts > FOREIGN_SPAN:
        return False
    # Sapma: önceki → grup → sonraki yolunun, önceki → sonraki doğrusundan fazlası.
    # Yolculukta (uçuş dahil) sapma küçüktür; başka şehirdeki fotoğrafta yüzlerce km.
    p = run[0]
    d1 = haversine_m(p.lat, p.lon, prev.lat, prev.lon)
    d2 = haversine_m(p.lat, p.lon, nxt.lat, nxt.lon)
    excess = d1 + d2 - haversine_m(prev.lat, prev.lon, nxt.lat, nxt.lon)
    if excess <= FOREIGN_DETOUR_M:
        return False
    hours = max((nxt.ts - prev.ts).total_seconds(), FOREIGN_MIN_S) / 3600
    return (excess / 1000) / hours > FOREIGN_ROUND_KMH


def drop_foreign_photos(pts: list[Point]) -> list[Point]:
    """Sıralı noktalardan başkasının çektiği fotoğraf gruplarını atar."""
    if not any(p.source != "photo" for p in pts) and len(pts) < 2:
        return pts
    out: list[Point] = []
    i, n = 0, len(pts)
    while i < n:
        p = pts[i]
        if p.source != "photo":
            out.append(p)
            i += 1
            continue
        j = i
        while j + 1 < n and pts[j + 1].source == "photo" \
                and pts[j + 1].ts - pts[j].ts <= FOREIGN_WINDOW \
                and haversine_m(p.lat, p.lon, pts[j + 1].lat, pts[j + 1].lon) <= FOREIGN_MIN_M:
            j += 1
        run = pts[i:j + 1]
        prev = out[-1] if out else None
        nxt = pts[j + 1] if j + 1 < n else None
        if not _foreign_run(run, prev, nxt):
            out.extend(run)
        i = j + 1
    return out


def usable(points: list[Point]) -> list[Point]:
    """`acc > 1000` olan noktalar kabul edilir ama tespitte kullanılmaz; sahte konum
    (sabit koordinat ya da ışınlanıp geri dönme) hiç kullanılmaz."""
    pts = sorted((p for p in points if (p.acc is None or p.acc <= MAX_ACC_M) and not is_fake(p.lat, p.lon)),
                 key=lambda p: (p.ts, p.id))
    # Önce kendi verimizdeki ışınlanmalar (Google'ın tek hatalı noktası) atılır ki fotoğraflar
    # onunla tartılmasın; sonra başkasının fotoğrafları, sonra birlikte bir kez daha.
    own = drop_teleports([p for p in pts if p.source != "photo"])
    pts = sorted([*own, *(p for p in pts if p.source == "photo")], key=lambda p: (p.ts, p.id))
    return drop_teleports(drop_foreign_photos(pts))


DUP_ARRIVAL = timedelta(seconds=60)


def _dedupe_arrivals(arrivals: list[Point], departures: list[Point]) -> list[Point]:
    """iOS aynı varışı bazen iki kez gönderir (26 Kas: 13:40:03'te 20 m arayla iki varış, yalnız
    birinin ayrılışı var). Kopya eşleştirmeyi bozar: ayrılışsız kopya bir sonraki varışa kadar
    uzar, yandaki durakla üst üste biner. Bir dakika ve 150 m içindeki varışlardan biri kalır;
    ayrılışı aynı koordinatta olan tercih edilir."""
    dep_at = {(round(d.lat, 6), round(d.lon, 6)) for d in departures}
    out: list[Point] = []
    for a in arrivals:
        prev = out[-1] if out else None
        if prev and a.ts - prev.ts <= DUP_ARRIVAL and haversine_m(prev.lat, prev.lon, a.lat, a.lon) <= STAY_RADIUS_M:
            if (round(a.lat, 6), round(a.lon, 6)) in dep_at and (round(prev.lat, 6), round(prev.lon, 6)) not in dep_at:
                out[-1] = a
            continue
        out.append(a)
    return out


def _visit_stays(pts: list[Point], now: datetime | None) -> list[Stay]:
    """`visit_arrival`–`visit_departure` çiftleri. Kapanmamış geliş: ilk uzak
    noktaya ya da `now`'a kadar sürer."""
    stays: list[Stay] = []
    departures = [p for p in pts if p.source == "visit_departure"]
    arrivals = _dedupe_arrivals([p for p in pts if p.source == "visit_arrival"], departures)
    used_dep: set[str] = set()
    for i, arr in enumerate(arrivals):
        next_arr = arrivals[i + 1].ts if i + 1 < len(arrivals) else None
        dep = next((d for d in departures
                    if d.id not in used_dep and d.ts >= arr.ts
                    and (next_arr is None or d.ts <= next_arr)), None)
        if dep is not None:
            used_dep.add(dep.id)
            end = dep.ts
        else:
            far = next((p for p in pts if p.ts > arr.ts and p.source != "visit_arrival"
                        and haversine_m(arr.lat, arr.lon, p.lat, p.lon) > STAY_RADIUS_M), None)
            end = far.ts if far else (max(now, arr.ts) if now else arr.ts)
            if next_arr is not None:
                end = min(end, next_arr)
        stays.append(Stay(id=stable_id("stay", arr.id), start=arr.ts, end=end,
                          lat=arr.lat, lon=arr.lon, from_visit=True))
    return stays


def _cluster_stays(pts: list[Point]) -> list[Stay]:
    """En az 10 dk boyunca 150 m yarıçapında kalan ardışık noktalar."""
    stays: list[Stay] = []
    i, n = 0, len(pts)
    while i < n:
        lat_sum, lon_sum, k = pts[i].lat, pts[i].lon, 1
        j = i
        while j + 1 < n:
            clat, clon = lat_sum / k, lon_sum / k
            q = pts[j + 1]
            if haversine_m(clat, clon, q.lat, q.lon) > STAY_RADIUS_M:
                break
            j += 1
            lat_sum += q.lat
            lon_sum += q.lon
            k += 1
        if pts[j].ts - pts[i].ts >= STAY_MIN:
            stays.append(Stay(id=stable_id("stay", pts[i].id), start=pts[i].ts,
                              end=pts[j].ts, lat=lat_sum / k, lon=lon_sum / k,
                              from_visit=False))
            i = j + 1
        else:
            i += 1
    return stays


def _merge(stays: list[Stay]) -> list[Stay]:
    """Aynı yerdeki ardışık durakları birleştirir; ziyaret durağının kimliği kalır."""
    out: list[Stay] = []
    for s in sorted(stays, key=lambda s: (s.start, s.end)):
        if out:
            prev = out[-1]
            close = haversine_m(prev.lat, prev.lon, s.lat, s.lon) <= STAY_RADIUS_M
            if close and s.start <= prev.end + STAY_MIN:
                keep = prev if (prev.from_visit or not s.from_visit) else s
                out[-1] = replace(keep, start=min(prev.start, s.start),
                                  end=max(prev.end, s.end),
                                  from_visit=prev.from_visit or s.from_visit)
                continue
            if s.start < prev.end:  # çakışma: ziyaret öncelikli
                if prev.from_visit and not s.from_visit:
                    if s.end <= prev.end:
                        continue
                    s = replace(s, start=prev.end)
                elif s.from_visit and not prev.from_visit:
                    out[-1] = replace(prev, end=s.start)
                    if out[-1].end <= out[-1].start:
                        out.pop()
                else:
                    # İki ziyaret (ya da iki küme) üst üste: önceki kalır, sonraki kırpılır;
                    # tamamen içindeyse düşer. Çizelgede aynı anda iki durak olmaz.
                    if s.end <= prev.end:
                        continue
                    s = replace(s, start=prev.end)
        out.append(s)
    return out


VISIT_SPLIT_M = 1000.0


def _split_visits_by_photos(visits: list[Stay], pts: list[Point]) -> list[Stay]:
    """Google'ın ziyareti veri boşluğunu "orada kaldı" diye doldurabilir (19 Eki: 13 saatlik ziyaret,
    arada 8 km ötede 12 fotoğraf). Ziyaret süresinde 1 km'den uzakta en az 2 karelik fotoğraf
    grubu varsa ziyaret orada bölünür, grubun yeri ayrı durak olur. İlk parça ziyaretin kimliğini
    korur (düzeltmeler ona bağlı)."""
    photos = [p for p in pts if p.source == "photo"]
    out: list[Stay] = []
    for v in visits:
        far = [p for p in photos if v.start < p.ts < v.end
               and haversine_m(v.lat, v.lon, p.lat, p.lon) > VISIT_SPLIT_M]
        runs: list[list[Point]] = []
        for p in far:
            r = runs[-1] if runs else None
            if r and p.ts - r[-1].ts <= FOREIGN_WINDOW and haversine_m(r[0].lat, r[0].lon, p.lat, p.lon) <= STAY_RADIUS_M:
                r.append(p)
            else:
                runs.append([p])
        runs = [r for r in runs if len(r) >= 2]
        if not runs:
            out.append(v)
            continue
        cur, first = v.start, True
        for r in runs:
            if r[0].ts > cur:
                out.append(replace(v, id=v.id if first else stable_id("stay", v.id, "ara", r[0].id),
                                   start=cur, end=r[0].ts))
                first = False
            out.append(Stay(id=stable_id("stay", "foto", r[0].id), start=r[0].ts, end=r[-1].ts,
                            lat=sum(p.lat for p in r) / len(r), lon=sum(p.lon for p in r) / len(r),
                            from_visit=False))
            cur = r[-1].ts
        if cur < v.end:
            out.append(replace(v, id=v.id if first else stable_id("stay", v.id, "son", runs[-1][-1].id),
                               start=cur, end=v.end))
    return out


def detect_stays(points: list[Point], now: datetime | None = None) -> list[Stay]:
    pts = usable(points)
    visits = _split_visits_by_photos(_visit_stays(pts, now), pts)
    # Ziyaret aralığına düşen noktalar kümelemeye girmez (ziyaret öncelikli).
    rest = [p for p in pts if p.source not in ("visit_arrival", "visit_departure")
            and not any(v.start <= p.ts <= v.end for v in visits)]
    # Kümeleme bir ziyaretin üzerinden atlamaz (26 Kas: 13:46 ve 16:08'deki iki nokta 150 m içinde
    # diye arada kampüsün öbür ucundaki ziyarete rağmen 2,5 saatlik durak oldu).
    clusters: list[Stay] = []
    seg: list[Point] = []
    for p in rest:
        if seg and any(seg[-1].ts < v.start < p.ts for v in visits):
            clusters += _cluster_stays(seg)
            seg = []
        seg.append(p)
    clusters += _cluster_stays(seg)
    return _merge([*visits, *clusters])


# ---------------------------------------------------------------- hareket modu

def mode_from_speed(kmh: float) -> str:
    if kmh > 25:
        return "automotive"
    if kmh > 8:
        return "cycling"
    if kmh > 2:
        return "walking"
    return "unknown"


def choose_mode(start: datetime, end: datetime, activities: list[Activity],
                distance_m: float, point_speeds: list[float] | None = None) -> str:
    """Aralıkla en çok örtüşen CoreMotion segmenti (hareketsiz hariç); yoksa hız.
    3 saatten uzun ve <2 km/s "hareket" veri boşluğudur: "unknown" (yürüyüş değil)."""
    secs = (end - start).total_seconds()
    if secs > GAP_MIN_S and (distance_m / secs) * 3.6 < GAP_MAX_KMH:
        return "unknown"
    score: dict[str, float] = {}
    for a in activities:
        if a.type not in MOVE_MODES or a.type == "unknown":
            continue
        ov = _overlap(start, end, a.start, a.end).total_seconds()
        if ov > 0:
            score[a.type] = score.get(a.type, 0.0) + ov * CONFIDENCE_WEIGHT.get(a.confidence, 0.75)
    if score:
        return max(sorted(score), key=lambda t: score[t])
    # Hızdan tahmin (23 Kas): süresi belli olmayan ya da veri boşluğu taşıyan yolculukta hız yanıltır.
    if secs < SPEED_MIN_S:
        return "unknown"          # durak bitince diğeri başlıyor: "0 dakikada 11 km"
    speeds = [s for s in (point_speeds or []) if s is not None and s >= 0]
    if speeds:
        speeds.sort()
        kmh = speeds[len(speeds) // 2] * 3.6
    else:
        kmh = (distance_m / secs) * 3.6
    mode = mode_from_speed(kmh)
    if mode == "walking" and secs > WALK_MAX_S:
        return "unknown"          # 8 saatte 22 km yürüyüş değil, kaydı olmayan bir gün
    if mode == "cycling" and (distance_m > CYCLE_MAX_M or secs > CYCLE_MAX_S):
        return "automotive"       # 11,5 saatte 231 km: molalı araç yolculuğu
    return mode


def is_flight(seq: list[tuple[datetime, float, float]]) -> bool:
    for (t1, a1, b1), (t2, a2, b2) in zip(seq, seq[1:]):
        m = haversine_m(a1, b1, a2, b2)
        secs = (t2 - t1).total_seconds()
        if m >= FLIGHT_LEG_M and secs > 0 and (m / 1000) / (secs / 3600) > FLIGHT_KMH:
            return True
    return False


def _flight_or(mode: str, seq: list[tuple[datetime, float, float]]) -> str:
    return "flight" if is_flight(seq) else mode


def build_moves(stays: list[Stay], points: list[Point],
                activities: list[Activity]) -> list[Move]:
    pts = usable(points)
    moves: list[Move] = []
    for a, b in zip(stays, stays[1:]):
        mid = [p for p in pts if a.end < p.ts < b.start]
        path = [(a.lat, a.lon), *[(p.lat, p.lon) for p in mid], (b.lat, b.lon)]
        dist = path_length_m(path)
        mode = choose_mode(a.end, b.start, activities, dist, [p.speed for p in mid if p.speed is not None])
        mode = _flight_or(mode, [(a.end, a.lat, a.lon), *[(p.ts, p.lat, p.lon) for p in mid],
                                 (b.start, b.lat, b.lon)])
        moves.append(Move(id=stable_id("move", a.id, b.id), start=a.end, end=b.start,
                          mode=mode, distance_m=round(dist), path=path))
    # Günün ilk durağından önceki / sonuncudan sonraki serbest iz.
    if stays:
        head = [p for p in pts if p.ts < stays[0].start]
        tail = [p for p in pts if p.ts > stays[-1].end]
        if head:
            path = [*[(p.lat, p.lon) for p in head], (stays[0].lat, stays[0].lon)]
            dist = path_length_m(path)
            moves.append(Move(id=stable_id("move", "head", head[0].id, stays[0].id),
                              start=head[0].ts, end=stays[0].start,
                              mode=choose_mode(head[0].ts, stays[0].start, activities, dist,
                                               [p.speed for p in head if p.speed is not None]),
                              distance_m=round(dist), path=path))
        if tail:
            path = [(stays[-1].lat, stays[-1].lon), *[(p.lat, p.lon) for p in tail]]
            dist = path_length_m(path)
            moves.append(Move(id=stable_id("move", "tail", stays[-1].id, tail[0].id),
                              start=stays[-1].end, end=tail[-1].ts,
                              mode=choose_mode(stays[-1].end, tail[-1].ts, activities, dist,
                                               [p.speed for p in tail if p.speed is not None]),
                              distance_m=round(dist), path=path))
    elif len(pts) >= 2:
        path = [(p.lat, p.lon) for p in pts]
        dist = path_length_m(path)
        moves.append(Move(id=stable_id("move", "free", pts[0].id), start=pts[0].ts,
                          end=pts[-1].ts,
                          mode=choose_mode(pts[0].ts, pts[-1].ts, activities, dist,
                                           [p.speed for p in pts if p.speed is not None]),
                          distance_m=round(dist), path=path))
    return sorted(moves, key=lambda m: m.start)


# ---------------------------------------------------------------- yer bağlama

def nearest_place(lat: float, lon: float, places: list[Place],
                  radius: float = PLACE_BIND_M) -> Place | None:
    """120 m içindeki en yakın yer; Osman'ın adlandırdığı yer önce gelir."""
    near = [(haversine_m(lat, lon, p.lat, p.lon), p) for p in places]
    near = [(d, p) for d, p in near if d <= radius]
    if not near:
        return None
    near.sort(key=lambda dp: (0 if dp[1].named_by == "osman" else 1, dp[0], dp[1].id))
    return near[0][1]


def find_correction(stay: Stay, corrections: list[Correction]) -> Correction | None:
    """Önce aynı kimlik; kimlik değişmişse (ör. daha erken bir nokta geldi)
    durağın en az yarısıyla örtüşen düzeltme."""
    for c in corrections:
        if c.stay_id == stay.id:
            return c
    best, best_ov = None, timedelta(0)
    dur = stay.end - stay.start
    for c in corrections:
        ov = _overlap(stay.start, stay.end, c.start, c.end)
        cdur = c.end - c.start
        if dur <= timedelta(0) or cdur <= timedelta(0):
            hit = c.start <= stay.start <= c.end or stay.start <= c.start <= stay.end
            ov = timedelta(seconds=1) if hit else timedelta(0)
            enough = hit
        else:
            enough = ov * 2 >= min(dur, cdur)
        if enough and ov > best_ov:
            best, best_ov = c, ov
    return best


def bind_places(stays: list[Stay], places: list[Place],
                corrections: list[Correction]) -> tuple[list[Stay], list[Place]]:
    """Her durağa yer atar. Düzeltme her şeyden önce gelir; sonra 120 m kuralı;
    hiçbiri tutmazsa adsız yeni yer açılır (kimliği duraktan türer)."""
    known = {p.id: p for p in places}
    pool = list(places)
    new: list[Place] = []
    out: list[Stay] = []
    for s in stays:
        c = find_correction(s, corrections)
        if c and c.place_id in known:
            out.append(replace(s, place_id=c.place_id))
            continue
        p = nearest_place(s.lat, s.lon, pool)
        if p is None:
            p = Place(id=stable_id("place", s.id), name=None, named_by=None,
                      lat=round(s.lat, 6), lon=round(s.lon, 6))
            pool.append(p)
            known[p.id] = p
            new.append(p)
        out.append(replace(s, place_id=p.id))
    return out, new


# ---------------------------------------------------------------- grid

def build_grid(day: date, stays: list[Stay], moves: list[Move],
               now: datetime | None = None) -> list[Slot]:
    """05:00 → ertesi 05:00, 48 × 30 dk. Hareketsizken son durak devam eder;
    veri olmayan dilim boştur. Gelecekteki dilimler boş kalır."""
    d0, _ = day_bounds(day)
    items = sorted([*stays, *moves], key=lambda x: (x.start, x.end))
    slots: list[Slot] = []
    for k in range(SLOTS_PER_DAY):
        s0 = d0 + k * SLOT
        s1 = s0 + SLOT
        if now is not None and s0 >= now:
            slots.append(Slot(start=s0, place_id=None, moving=False))
            continue
        best, best_ov = None, timedelta(0)
        for it in items:
            ov = _overlap(s0, s1, it.start, it.end)
            if ov > best_ov:
                best, best_ov = it, ov
        if best is None:
            # Ne durak ne hareket örtüşüyor: son biten öğe duraksa o devam eder.
            prev = [it for it in items if it.end <= s0]
            last = max(prev, key=lambda it: (it.end, isinstance(it, Stay))) if prev else None
            if isinstance(last, Stay):
                best = last
        if isinstance(best, Stay):
            slots.append(Slot(start=s0, place_id=best.place_id, moving=False))
        elif isinstance(best, Move):
            slots.append(Slot(start=s0, place_id=None, moving=True))
        else:
            slots.append(Slot(start=s0, place_id=None, moving=False))
    return slots


# ---------------------------------------------------------------- bağlama ve bütün

def attach_entries(stays: list[Stay], moves: list[Move], entries: list[EntryRef]) -> None:
    for e in sorted(entries, key=lambda e: (e.created_at, e.id)):
        hit = next((s for s in stays if s.start <= e.created_at <= s.end), None)
        if hit is not None:
            hit.entry_ids.append(e.id)
            continue
        mv = next((m for m in moves if m.start <= e.created_at <= m.end), None)
        if mv is not None:
            mv.entry_ids.append(e.id)


def derive_day(day: date, points: list[Point], activities: list[Activity],
               places: list[Place], corrections: list[Correction],
               entries: list[EntryRef], now: datetime | None = None) -> DayTimeline:
    """Bir günün zaman çizelgesini ham veriden baştan türetir.

    `points` günün ±12 saat çevresini kapsamalı; geceyi aşan durak doğru uçlarıyla
    bulunur ve kimliği günler arasında aynı kalır.
    """
    d0, d1 = day_bounds(day)
    lo, hi = d0 - WINDOW_MARGIN, d1 + WINDOW_MARGIN
    window = [p for p in points if lo <= p.ts <= hi]
    stays = detect_stays(window, now)
    stays, new_places = bind_places(stays, places, corrections)
    moves = build_moves(stays, window, activities)
    in_day = lambda it: it.end >= d0 and it.start < d1  # noqa: E731
    attach_entries(stays, moves, entries)
    grid = build_grid(day, stays, moves, now)
    all_places = {p.id: p for p in [*places, *new_places]}
    day_stays = [s for s in stays if in_day(s)]
    day_moves = [m for m in moves if in_day(m) and m.end > m.start]
    used = {s.place_id for s in stays}
    return DayTimeline(day=day, stays=day_stays, moves=day_moves, grid=grid,
                       new_places=[p for p in new_places if p.id in used],
                       places=all_places)


def day_place_names(tl: DayTimeline) -> list[str]:
    """`fields.yerler`: günün duraklarından, adı olan yerler, ilk görülme sırasıyla."""
    seen: list[str] = []
    for s in sorted(tl.stays, key=lambda s: s.start):
        p = tl.places.get(s.place_id or "")
        if p and p.name and p.name not in seen:
            seen.append(p.name)
    return seen
