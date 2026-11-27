from datetime import date, datetime, timedelta

from defter import timeline as tl
from defter.timeline import Activity, Correction, EntryRef, Place, Point

from conftest import ist, uid

DAY = date(2026, 11, 12)
HOME = (40.9876, 29.0290)      # Kadıköy
CAFE = (41.0430, 29.0060)      # Beşiktaş


def visit(lat_lon, t0, t1, tag):
    lat, lon = lat_lon
    return [Point(f"{tag}-a", t0, lat, lon, 20, "visit_arrival"),
            Point(f"{tag}-d", t1, lat, lon, 20, "visit_departure")]


def cluster(lat_lon, t0, minutes, step=2, tag="c"):
    lat, lon = lat_lon
    return [Point(f"{tag}-{i}", t0 + timedelta(minutes=i), lat + 0.0001 * (i % 3), lon, 15, "record")
            for i in range(0, minutes + 1, step)]


# ---- gün sınırı
def test_day_boundary_0459_belongs_to_previous_day():
    assert tl.day_of(ist(2026, 11, 13, 4, 59, 59)) == date(2026, 11, 12)
    assert tl.day_of(ist(2026, 11, 13, 5, 0, 0)) == date(2026, 11, 13)


def test_day_boundary_with_utc_input():
    # 01:59Z = 04:59 İstanbul
    assert tl.day_of(ist(2026, 11, 13, 4, 59).astimezone(tl.UTC)) == date(2026, 11, 12)
    d0, d1 = tl.day_bounds(DAY)
    assert d0 == ist(2026, 11, 12, 5) and d1 == ist(2026, 11, 13, 5)


# ---- durak tespiti
def test_cluster_stay_needs_ten_minutes():
    assert len(tl.detect_stays(cluster(CAFE, ist(2026, 11, 12, 10), 10))) == 1
    assert tl.detect_stays(cluster(CAFE, ist(2026, 11, 12, 10), 8)) == []


def test_cluster_radius_150m():
    t = ist(2026, 11, 12, 10)
    near = [Point(f"n{i}", t + timedelta(minutes=i * 3), CAFE[0] + 0.0008 * (i % 2), CAFE[1], 10)
            for i in range(5)]  # ~89 m sapma → tek durak
    assert len(tl.detect_stays(near)) == 1
    far = [Point(f"f{i}", t + timedelta(minutes=i * 3), CAFE[0] + 0.003 * i, CAFE[1], 10)
           for i in range(5)]  # her adım ~330 m → durak yok
    assert tl.detect_stays(far) == []


def test_inaccurate_points_ignored():
    pts = [Point(f"x{i}", ist(2026, 11, 12, 10, i * 3), *CAFE, 1500) for i in range(6)]
    assert tl.detect_stays(pts) == []


def test_visit_pair_has_priority_and_stable_id():
    t0, t1 = ist(2026, 11, 12, 10), ist(2026, 11, 12, 11)
    pts = visit(CAFE, t0, t1, "v") + cluster(CAFE, ist(2026, 11, 12, 10, 5), 40, tag="in")
    stays = tl.detect_stays(pts)
    assert len(stays) == 1
    s = stays[0]
    assert s.from_visit and s.start == t0 and s.end == t1
    assert s.id == tl.stable_id("stay", "v-a")
    assert tl.detect_stays(list(reversed(pts)))[0].id == s.id


def test_short_visit_still_a_stay():
    # Ziyaret çifti 10 dk kuralından bağımsız önceliklidir.
    stays = tl.detect_stays(visit(CAFE, ist(2026, 11, 12, 10), ist(2026, 11, 12, 10, 6), "s"))
    assert len(stays) == 1


# ---- hareket modu
def test_mode_from_coremotion_overlap():
    a, b = ist(2026, 11, 12, 9), ist(2026, 11, 12, 9, 30)
    acts = [Activity(a, a + timedelta(minutes=8), "walking", "high"),
            Activity(a + timedelta(minutes=8), b, "automotive", "high"),
            Activity(a - timedelta(hours=1), b + timedelta(hours=1), "stationary", "high")]
    assert tl.choose_mode(a, b, acts, 5000) == "automotive"


def test_mode_from_speed_when_no_activity():
    a = ist(2026, 11, 12, 9)
    b = a + timedelta(hours=1)
    assert tl.choose_mode(a, b, [], 30_000) == "automotive"   # 30 km/s
    assert tl.choose_mode(a, b, [], 12_000) == "cycling"
    assert tl.choose_mode(a, b, [], 4_000) == "walking"
    assert tl.choose_mode(a, b, [], 1_000) == "unknown"
    assert tl.choose_mode(a, b, [], 0, point_speeds=[1.4, 1.5, 1.3]) == "walking"


# ---- grid
def _two_stays_day():
    pts = (visit(HOME, ist(2026, 11, 12, 1), ist(2026, 11, 12, 8, 10), "home")
           + visit(CAFE, ist(2026, 11, 12, 9), ist(2026, 11, 12, 11), "cafe"))
    return tl.derive_day(DAY, pts, [], [], [], [], now=ist(2026, 11, 20, 0))


def test_grid_48_slots_from_0500():
    t = _two_stays_day()
    assert len(t.grid) == 48
    assert t.grid[0].start == ist(2026, 11, 12, 5)
    assert t.grid[-1].start == ist(2026, 11, 13, 4, 30)


def test_grid_contents_and_carry_forward():
    t = _two_stays_day()
    home = t.stays[0].place_id
    cafe = t.stays[1].place_id
    g = {s.start.astimezone(tl.TZ).strftime("%H:%M"): s for s in t.grid}
    assert g["05:00"].place_id == home and not g["05:00"].moving
    assert g["08:30"].moving and g["08:30"].place_id is None
    assert g["09:30"].place_id == cafe
    # Durak 11:00'de bitti, sonra veri yok: son durak devam eder.
    assert g["15:00"].place_id == cafe and not g["15:00"].moving


def test_grid_empty_before_any_data_and_in_future():
    pts = visit(CAFE, ist(2026, 11, 12, 12), ist(2026, 11, 12, 13), "c")
    t = tl.derive_day(DAY, pts, [], [], [], [], now=ist(2026, 11, 12, 14, 10))
    g = {s.start.astimezone(tl.TZ).strftime("%H:%M"): s for s in t.grid}
    assert g["06:00"].place_id is None and not g["06:00"].moving
    assert g["13:30"].place_id is not None          # devam
    assert g["14:30"].place_id is None              # gelecek


# ---- yer bağlama ve düzeltme
def test_place_binding_within_120m():
    ev = Place(uid(), "Ev", "osman", HOME[0] + 0.0009, HOME[1])   # ~100 m
    t = tl.derive_day(DAY, visit(HOME, ist(2026, 11, 12, 6), ist(2026, 11, 12, 8), "h"),
                      [], [ev], [], [], now=ist(2026, 11, 20, 0))
    assert t.stays[0].place_id == ev.id and t.new_places == []
    far = Place(uid(), "Uzak", "osman", HOME[0] + 0.0013, HOME[1])  # ~145 m
    t2 = tl.derive_day(DAY, visit(HOME, ist(2026, 11, 12, 6), ist(2026, 11, 12, 8), "h"),
                       [], [far], [], [], now=ist(2026, 11, 20, 0))
    assert t2.stays[0].place_id != far.id and len(t2.new_places) == 1
    assert t2.new_places[0].name is None


def test_osman_named_place_preferred():
    auto = Place(uid(), None, None, *CAFE)
    named = Place(uid(), "Kafe", "osman", CAFE[0] + 0.0005, CAFE[1])
    assert tl.nearest_place(*CAFE, [auto, named]).id == named.id


def test_correction_survives_rederivation_and_id_change():
    pts = cluster(CAFE, ist(2026, 11, 12, 10), 30, tag="c")
    first = tl.derive_day(DAY, pts, [], [], [], [], now=ist(2026, 11, 20, 0))
    s = first.stays[0]
    target = Place(uid(), "Yandaki kafe", "osman", CAFE[0] + 0.0015, CAFE[1])
    corr = [Correction(s.id, target.id, s.start, s.end)]
    places = [*first.new_places, target]
    again = tl.derive_day(DAY, pts, [], places, corr, [], now=ist(2026, 11, 20, 0))
    assert again.stays[0].id == s.id and again.stays[0].place_id == target.id
    # Daha erken bir nokta gelir, durak kimliği değişir; düzeltme örtüşmeyle korunur.
    early = [Point("early", ist(2026, 11, 12, 9, 58), *CAFE, 10, "record"), *pts]
    moved = tl.derive_day(DAY, early, [], places, corr, [], now=ist(2026, 11, 20, 0))
    assert moved.stays[0].id != s.id and moved.stays[0].place_id == target.id


def test_entries_attach_to_stay_or_move():
    t0 = ist(2026, 11, 12, 10)
    pts = visit(HOME, ist(2026, 11, 12, 6), ist(2026, 11, 12, 8), "h") + visit(CAFE, t0, t0 + timedelta(hours=1), "c")
    es = [EntryRef("e-stay", ist(2026, 11, 12, 10, 20)), EntryRef("e-move", ist(2026, 11, 12, 9))]
    t = tl.derive_day(DAY, pts, [], [], [], es, now=ist(2026, 11, 20, 0))
    cafe = next(s for s in t.stays if s.start == t0)
    assert cafe.entry_ids == ["e-stay"]
    assert t.moves[0].entry_ids == ["e-move"]


def test_derivation_is_deterministic():
    pts = (visit(HOME, ist(2026, 11, 12, 6), ist(2026, 11, 12, 8), "h")
           + cluster(CAFE, ist(2026, 11, 12, 9), 40))
    a = tl.derive_day(DAY, pts, [], [], [], [], now=ist(2026, 11, 20, 0))
    b = tl.derive_day(DAY, list(reversed(pts)), [], [], [], [], now=ist(2026, 11, 20, 0))
    assert [s.id for s in a.stays] == [s.id for s in b.stays]
    assert [m.id for m in a.moves] == [m.id for m in b.moves]
    assert [p.id for p in a.new_places] == [p.id for p in b.new_places]


FAKE = (41.028559, 29.009861)   # DEFTER_SAHTE_KONUM'un testteki yerine geçen yapay sahte konum


def test_fake_location_is_never_used(monkeypatch):
    from defter import timeline as tl
    monkeypatch.setattr(tl, "FAKE_LOCATIONS", {FAKE})
    t0 = datetime(2026, 11, 15, 9, 0, tzinfo=tl.UTC)
    fake = [tl.Point(id=f"f{i}", ts=t0 + timedelta(minutes=i), lat=FAKE[0], lon=FAKE[1]) for i in range(30)]
    near = [tl.Point(id=f"n{i}", ts=t0 + timedelta(minutes=i), lat=41.02855, lon=29.00987) for i in range(30)]
    assert tl.usable(fake) == []
    assert len(tl.usable(near)) == 30          # 1,3 m ötesi gerçek konumdur
    assert tl.detect_stays(fake) == []


def test_teleport_spike_and_cluster_dropped_but_real_flight_kept():
    from defter import timeline as tl
    t0 = datetime(2026, 11, 12, 6, 0, tzinfo=tl.UTC)
    P = lambda i, m, la, lo: tl.Point(id=f"p{i}", ts=t0 + timedelta(minutes=m), lat=la, lon=lo)  # noqa: E731
    ev, uzak = (41.02, 29.00), (40.41, 49.87)
    spike = [P(0, 0, *ev), P(1, 10, *uzak), P(2, 20, *ev)]
    assert [p.id for p in tl.usable(spike)] == ["p0", "p2"]
    cluster = [P(0, 0, *ev), P(1, 5, *uzak), P(2, 30, *uzak), P(3, 60, *uzak), P(4, 65, *ev)]
    assert [p.id for p in tl.usable(cluster)] == ["p0", "p4"]
    flight = [P(0, 0, *ev), P(1, 180, *uzak), P(2, 240, *uzak)]   # ~1.770 km / 3 sa: gerçek
    assert len(tl.usable(flight)) == 3


def test_long_slow_gap_is_not_walking():
    from defter import timeline as tl
    t0 = datetime(2026, 11, 18, 6, 0, tzinfo=tl.UTC)
    assert tl.choose_mode(t0, t0 + timedelta(hours=10), [], 1500.0) == "unknown"
    assert tl.choose_mode(t0, t0 + timedelta(minutes=20), [], 1500.0) == "walking"


def test_foreign_photo_runs_dropped():
    """Başkasının fotoğrafı (AirDrop): kendi konumumuz evdeyken ~330 km ötede çekilmiş
    fotoğraf grubu atılır; aynı gün yolda çekilmiş gerçek fotoğraf kalır."""
    from defter.timeline import Point, usable
    from datetime import datetime, timezone
    T = lambda h, m=0: datetime(2026, 5, 5, h, m, tzinfo=timezone.utc)
    ev, uzak, yol = (40.9488, 29.0260), (39.5613, 25.4838), (40.99, 29.0313)
    pts = [Point(id="a", ts=T(14), lat=ev[0], lon=ev[1], acc=50, source="visit_arrival"),
           Point(id="f1", ts=T(16, 32), lat=uzak[0], lon=uzak[1], acc=4, source="photo"),
           Point(id="f2", ts=T(16, 33), lat=uzak[0], lon=uzak[1], acc=4, source="photo"),
           Point(id="d", ts=T(17), lat=ev[0], lon=ev[1], acc=50, source="visit_departure"),
           Point(id="y", ts=T(17, 30), lat=yol[0], lon=yol[1], acc=5, source="photo")]
    assert [p.id for p in usable(pts)] == ["a", "d", "y"]


def test_flight_photos_kept():
    """Uçakta çekilen ardışık fotoğraflar hızlı ilerler ama birbirini izler: atılmaz."""
    from defter.timeline import Point, usable
    from datetime import datetime, timezone
    T = lambda h, m=0: datetime(2026, 5, 6, h, m, tzinfo=timezone.utc)
    seq = [(7, 34, 40.11, 12.99), (8, 34, 39.92, 12.96), (8, 58, 37.54, 11.17), (9, 2, 37.13, 10.92),
           (9, 8, 36.87, 10.33), (9, 21, 36.41, 8.98), (9, 48, 36.77, 8.83)]
    pts = [Point(id=f"p{i}", ts=T(h, m), lat=a, lon=b, acc=5, source="photo") for i, (h, m, a, b) in enumerate(seq)]
    pts.insert(0, Point(id="d", ts=T(5, 9), lat=39.94, lon=12.81, acc=50, source="visit_departure"))
    pts.append(Point(id="a", ts=T(9, 59), lat=36.71, lon=8.79, acc=50, source="visit_arrival"))
    assert len(usable(pts)) == len(pts)


def test_flight_mode_from_photos():
    """A → B (~470 km): uçuşta çekilen fotoğraflar yolculuğu "flight" yapar (araç değil)."""
    from defter.timeline import Point, detect_stays, build_moves
    from datetime import datetime, timezone
    T = lambda h, m=0: datetime(2026, 5, 6, h, m, tzinfo=timezone.utc)
    kalkis, varis = (39.94, 12.81), (36.71, 8.79)
    pts = [Point(id=f"a{i}", ts=T(4, i * 5), lat=kalkis[0], lon=kalkis[1], acc=20, source="record") for i in range(4)]
    pts += [Point(id="f1", ts=T(8, 34), lat=39.92, lon=12.96, acc=5, source="photo"),
            Point(id="f2", ts=T(8, 58), lat=37.54, lon=11.17, acc=5, source="photo"),
            Point(id="f3", ts=T(9, 21), lat=36.41, lon=8.98, acc=5, source="photo")]
    pts += [Point(id=f"d{i}", ts=T(10, i * 5), lat=varis[0], lon=varis[1], acc=20, source="record") for i in range(4)]
    stays = detect_stays(pts)
    moves = build_moves(stays, pts, [])
    assert [m.mode for m in moves if m.start >= stays[0].end and m.end <= stays[-1].start] == ["flight"]


def test_visit_split_by_far_photos():
    """Google'ın 13 saatlik tek ziyareti; arada 8 km ötede fotoğraf grubu → ziyaret bölünür."""
    from defter.timeline import Point, detect_stays
    from datetime import datetime, timezone
    T = lambda h, m=0: datetime(2026, 10, 19, h, m, tzinfo=timezone.utc)
    ev, okul = (40.9341, 29.0117), (41.009, 29.0222)
    pts = [Point(id="a", ts=T(5, 58), lat=ev[0], lon=ev[1], acc=50, source="visit_arrival"),
           Point(id="d", ts=T(18, 59), lat=ev[0], lon=ev[1], acc=50, source="visit_departure")]
    pts += [Point(id=f"f{i}", ts=T(11, 39 + i), lat=okul[0], lon=okul[1], acc=5, source="photo") for i in range(4)]
    stays = detect_stays(pts)
    assert len(stays) == 3
    assert stays[0].id and stays[0].end == T(11, 39) and stays[1].lat > 41 and stays[2].start == T(11, 42)


def test_edge_teleport_dropped():
    """Pencerenin ilk noktası 1.600 km ötede hatalı Google noktası: atılır."""
    from defter.timeline import Point, usable
    from datetime import datetime, timezone
    T = lambda h, m=0: datetime(2026, 11, 12, h, m, tzinfo=timezone.utc)
    pts = [Point(id="x", ts=T(6, 14), lat=44.3, lon=50.36, acc=100, source="google"),
           Point(id="a", ts=T(7, 14), lat=41.009, lon=29.0219, acc=50, source="visit_arrival"),
           Point(id="b", ts=T(9, 10), lat=41.009, lon=29.0219, acc=100, source="google")]
    assert [p.id for p in usable(pts)] == ["a", "b"]


def test_speed_fallback_limits():
    """Hızdan tahminin sınırları: sıfır süre, uzun 'yürüyüş', uzun 'bisiklet'."""
    from defter.timeline import choose_mode
    from datetime import datetime, timedelta, timezone
    t0 = datetime(2026, 1, 15, 0, 53, tzinfo=timezone.utc)
    assert choose_mode(t0, t0, [], 11_100) == "unknown"
    assert choose_mode(t0, t0 + timedelta(minutes=688), [], 231_500) == "automotive"
    assert choose_mode(t0, t0 + timedelta(minutes=482), [], 21_900) == "unknown"
    assert choose_mode(t0, t0 + timedelta(minutes=40), [], 8_000) == "cycling"
    assert choose_mode(t0, t0 + timedelta(minutes=60), [], 4_000) == "walking"


def test_fake_location_tolerance(monkeypatch):
    """Sahte konum 1 m içinde: sahte konumdayken çekilen fotoğraf (0,25 m) düşer; gerçek olabilecekler kalır."""
    from defter.timeline import is_fake
    monkeypatch.setattr(tl, "FAKE_LOCATIONS", {FAKE})
    assert is_fake(*FAKE)
    assert is_fake(41.0285612, 29.009862)      # sahteyken çekilen fotoğraf, 0,25 m
    assert not is_fake(41.0286, 29.0098)        # 4 ondalık yuvarlanmış fotoğraf, ~7 m: gerçek sayılır
    assert not is_fake(41.0285634, 29.0099885)  # 11 m ötedeki ziyaret
    assert not is_fake(40.8828, 29.0091)


def test_duplicate_arrival_and_cluster_across_visit_dont_overlap():
    """iOS 13:40'taki varışı iki kez gönderdi (yalnız birinin ayrılışı var) ve 13:46 ile
    16:08'deki iki nokta 150 m içindeydi; arada 700 m ötedeki kampüs ziyareti varken çizelgede
    13:40–16:08 ile 13:48–16:02 üst üste çıktı. Beklenen: 13:40–13:45 giriş, 13:48–16:02 kampüs."""
    GATE, CAMPUS = (41.02227, 29.01287), (41.02834, 29.00972)
    pts = [Point("dup-a", ist(2026, 11, 12, 13, 40, 3), 41.02246, 29.01294, 45, "visit_arrival"),
           *visit(GATE, ist(2026, 11, 12, 13, 40, 3), ist(2026, 11, 12, 13, 45, 56), "gate"),
           Point("sig1", ist(2026, 11, 12, 13, 46, 14), 41.02349, 29.01209, 10, "significant"),
           *visit(CAMPUS, ist(2026, 11, 12, 13, 48, 41), ist(2026, 11, 12, 16, 2, 14), "campus"),
           Point("sig2", ist(2026, 11, 12, 16, 8, 7), 41.02255, 29.01253, 10, "significant")]
    stays = tl.detect_stays(pts)
    got = [(s.start.astimezone(tl.TZ).strftime("%H:%M"), s.end.astimezone(tl.TZ).strftime("%H:%M")) for s in stays]
    assert got == [("13:40", "13:45"), ("13:48", "16:02")]
    assert all(b.start >= a.end for a, b in zip(stays, stays[1:]))
