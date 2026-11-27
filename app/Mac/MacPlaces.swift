import SwiftUI
import MapKit

// v1.9 Yerler (Apple Günlük kalıbı): kenar sütununda harita önizlemeli kart; tıklayınca bütün
// günlerin tek haritası. Uzakta kümeler (sayı = yer sayısı), yakında türünün simgesiyle pinler;
// altta yüzen kart haritada görünen alandaki günleri, bir pin seçiliyse o yerin günlerini listeler.

/// Kenar sütunundaki Yerler kartı: bütün yerlerin küçük haritası, üstünde başlık ve sayı.
/// Tıklayınca Günlük'ün içerik alanında tam harita açılır (tekrar tıklamak gün akışına döner).
struct MacPlacesCard: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    @State private var hover = false

    var body: some View {
        let on = nav.journalMap
        Button { nav.journalMap.toggle() } label: {
            preview
                .frame(height: 124)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topLeading) { title }
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(on ? Theme.accent : .white.opacity(0.14), lineWidth: on ? 2.5 : 1))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                .opacity(hover && !on ? 0.9 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(on ? "Gün akışına dön" : "Yerler haritasını aç")
        .accessibilityLabel("Yerler, \(count) yer")
        .accessibilityAddTraits(on ? .isSelected : [])
        .task { await model.loadPlaceMap() }
    }

    var count: Int { model.placeMap?.count ?? model.insights?.places ?? 0 }

    var title: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("Yerler", systemImage: "map.fill")
                .labelStyle(.titleAndIcon)
                .font(Theme.f(.caption).weight(.semibold))
            Text(count > 0 ? MacJournalStats.number(count) : "—")
                .font(Theme.f(.title3, design: .rounded).weight(.bold).monospacedDigit())
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
        .padding(.horizontal, Theme.Space.m - 2)
        .padding(.vertical, Theme.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom))
    }

    @ViewBuilder var preview: some View {
        if let places = model.placeMap, let box = GeoBox.all(places) {
            // Etkileşimsiz: kart bir düğmedir. Kümeler büyük haritadakiyle aynı kuralla, küçük.
            Map(initialPosition: .region(box.region), interactionModes: []) {
                ForEach(PlaceMapLogic.clusters(places, in: box, cells: 3)) { c in
                    Annotation("", coordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon), anchor: .center) {
                        MacPlaceClusterBubble(count: c.places.count, small: true)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            // Kümeler başlığın altında kalmasın.
            .safeAreaPadding(.top, 40)
            .allowsHitTesting(false)
        } else {
            ZStack {
                MacCardTint.sea.gradient
                if model.placeMap == nil && model.placeMapError == nil { ProgressView().controlSize(.small).tint(.white) }
            }
        }
    }
}

/// Bütün günlerin haritası (Günlük'ün içerik alanı).
struct MacPlacesMap: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    @State private var camera: MapCameraPosition = .automatic
    @State private var box: GeoBox?
    @State private var selectedID: String?
    @Namespace private var mapScope
    /// Kümeler ve gün listesi gövdede değil, harita durunca arka planda bir kez hesaplanır
    /// (23 Kas: telefondakiyle aynı kasma; Apple Günlük gibi liste durunca güncellenir).
    @State private var clusters: [PlaceCluster] = []
    @State private var rows: [PlaceDayRow] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeading(title: "Yerler") {
                Button("Bütün günler") { nav.journalMap = false }.buttonStyle(.inlineLink)
            }
            .frame(height: 28)
            ZStack(alignment: .bottomTrailing) {
                if let places = model.placeMap {
                    map(places)
                    MacPlacesPanel(rows: rows, place: selected(places),
                                   onClose: { selectedID = nil })
                        .padding(Theme.Space.m)
                } else if let err = model.placeMapError {
                    NoticeView(title: "Yerler yüklenemedi", message: err, isError: true,
                               actionTitle: "Yeniden dene") { Task { await model.loadPlaceMap(force: true) } }
                        .frame(maxWidth: 420)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView("Yerler yükleniyor").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .strokeBorder(Theme.inkFaint.opacity(0.25), lineWidth: 1))
            .padding(.bottom, Theme.edge)
        }
        .task { await model.loadPlaceMap() }
        .task(id: PhonePlacesMap.Recalc(box: box, selected: selectedID, count: model.placeMap?.count ?? -1)) {
            guard let places = model.placeMap else { return }
            let b = box ?? GeoBox.all(places), sel = selectedID
            let (c, r) = await Task.detached(priority: .userInitiated) {
                let c = b.map { PlaceMapLogic.clusters(places, in: $0) } ?? []
                let r: [PlaceDayRow]
                if let id = sel, let p = places.first(where: { $0.id == id }) { r = PlaceMapLogic.days(of: [p]) }
                else { r = b.map { PlaceMapLogic.visibleDays(places, in: $0) } ?? [] }
                return (c, r)
            }.value
            guard !Task.isCancelled else { return }
            clusters = c
            rows = r
        }
        .onExitCommand { if selectedID != nil { selectedID = nil } else { nav.journalMap = false } }
    }

    func map(_ places: [PlaceDays]) -> some View {
        Map(position: $camera, scope: mapScope) {
            ForEach(clusters) { c in
                let coord = CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon)
                if let p = c.single {
                    Annotation(p.name ?? "Adsız yer", coordinate: coord, anchor: .center) {
                        Button { withAnimation(.snappy) { selectedID = p.id } } label: {
                            MacPlacePin(place: p, selected: p.id == selectedID)
                                .padding(6).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(p.name ?? "Adsız yer")
                        .accessibilityLabel("\(p.name ?? "Adsız yer"), \(p.days.count) gün")
                    }
                    .annotationTitles(.hidden)
                } else {
                    Annotation("\(c.places.count) yer", coordinate: coord, anchor: .center) {
                        Button { zoom(to: c) } label: {
                            MacPlaceClusterBubble(count: c.places.count).padding(4).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("\(c.places.count) yer · yakınlaş")
                        .accessibilityLabel("\(c.places.count) yer, yakınlaştır")
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        // Denetimler sağ üstte (Apple Günlük gibi): sağ alttaki gün kartı onları örtmesin.
        .mapControls { MapScaleView() }
        .overlay(alignment: .topTrailing) {
            VStack(spacing: Theme.Space.s) {
                MapZoomStepper(scope: mapScope)
                MapCompass(scope: mapScope)
            }
            .padding(Theme.Space.m)
        }
        .mapScope(mapScope)
        // Alttaki kart haritanın alt yarısını örter: kamera yerleri üst kısma sığdırır.
        .safeAreaPadding(.bottom, 260)
        .onMapCameraChange(frequency: .onEnd) { ctx in box = GeoBox(ctx.region) }
        .onAppear { start(places) }
    }

    /// Açılış: bütün yerler görünsün. Geliştirme argümanları ekran görüntüsü içindir.
    func start(_ places: [PlaceDays]) {
        guard box == nil else { return }
        var initial = GeoBox.all(places)
        #if DEBUG
        if let c = AppModel.arg("-macMapCenter")?.split(separator: ",").compactMap({ Double($0) }), c.count == 3 {
            initial = GeoBox(centerLat: c[0], centerLon: c[1], latSpan: c[2], lonSpan: c[2] * 1.4)
        }
        if let q = AppModel.arg("-macMapPlace") {
            selectedID = places.first { ($0.name ?? "").localizedCaseInsensitiveContains(q) }?.id
        }
        #endif
        if let initial { box = initial; camera = .region(initial.region) }
    }

    func zoom(to c: PlaceCluster) {
        guard let b = GeoBox.around(c.places.map { ($0.lat, $0.lon) }, pad: 0.25, minSpan: 0.01) else { return }
        withAnimation(.easeInOut(duration: 0.45)) { camera = .region(b.region) }
    }

    func selected(_ places: [PlaceDays]) -> PlaceDays? {
        selectedID.flatMap { id in places.first { $0.id == id } }
    }

}

/// Haritanın üstünde yüzen kart: görünen alandaki günler ya da seçili yerin günleri.
struct MacPlacesPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    var rows: [PlaceDayRow]
    var place: PlaceDays?
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, Theme.Space.m)
                .padding(.top, Theme.Space.m - 2)
                .padding(.bottom, Theme.Space.s)
            Divider().opacity(0.6)
            if rows.isEmpty {
                VStack(spacing: Theme.Space.xs) {
                    Text("Bu alanda gün yok").font(Theme.button).foregroundStyle(.primary)
                    Text("Haritayı kaydır ya da uzaklaş.").font(Theme.f(.caption)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Space.l)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(rows) { r in MacPlaceDayRowView(row: r, journal: model.journalIndex[r.day], showPlace: place == nil) }
                    }
                    .padding(Theme.Space.xs + 2)
                }
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: rows.count < 4)
            }
        }
        .frame(width: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 14, y: 4)
    }

    @ViewBuilder var header: some View {
        HStack(alignment: .center, spacing: Theme.Space.s) {
            if let place {
                let kind = PlaceKind.of(place.name)
                Image(systemName: kind.symbol)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 24, height: 24).background(Circle().fill(kind.tint))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(place.name ?? "Adsız yer").font(Theme.button).foregroundStyle(.primary).lineLimit(1)
                    Text("\(place.days.count) gün").font(Theme.f(.caption)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Seçimi kaldır (Esc)")
                .accessibilityLabel("Seçimi kaldır")
            } else {
                Text("Bu alanda").font(Theme.button).foregroundStyle(.primary)
                Spacer(minLength: 0)
                Text(rows.isEmpty ? "" : "\(rows.count) gün").font(Theme.f(.caption).monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Kartın satırı: tarih, günün ilk satırı (özet), yer. Tıklayınca gün açılır.
struct MacPlaceDayRowView: View {
    @Environment(MacNav.self) private var nav
    var row: PlaceDayRow
    var journal: JournalDay?
    var showPlace: Bool
    @State private var hover = false

    var body: some View {
        Button { nav.openDay(row.day) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(DefterFormat.dayTitleWithYear(row.day) + " · " + DefterFormat.weekdayName(row.day))
                    .font(Theme.f(.caption).weight(.medium)).foregroundStyle(.secondary)
                if let o = journal?.ozet, !o.isEmpty {
                    Text(o).font(Theme.f(.callout)).foregroundStyle(.primary)
                        .lineLimit(2).multilineTextAlignment(.leading)
                } else {
                    Text("Yazı yok").font(Theme.f(.callout)).foregroundStyle(.tertiary)
                }
                if showPlace, let first = row.places.first {
                    Label(first + (row.places.count > 1 ? "  +\(row.places.count - 1)" : ""),
                          systemImage: PlaceKind.of(first).symbol)
                        .labelStyle(.titleAndIcon)
                        .font(Theme.f(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, Theme.Space.s)
            .padding(.vertical, Theme.Space.s - 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                .fill(hover ? Color.primary.opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityHint("Günü açar")
    }
}
