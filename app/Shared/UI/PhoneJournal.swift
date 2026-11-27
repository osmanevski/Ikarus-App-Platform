import SwiftUI
import MapKit

// Telefonda Günlük (21 Kas, Apple Günlük mobil): her gün bir kart — üstte yer çipi, başlık
// (özet), gövdeden kısa parça, altta tarih ve kişiler; ay başlıkları; aşağı kaydırdıkça eski
// günler. Üst çubukta takvim (eski görünüm: ay takvimi + seçili gün) ve yerler haritası.

/// Gün kartı (Apple Günlük girişi gibi).
struct JournalCard: View {
    var day: JournalDay
    var today: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            // Ev dışında bir yer varsa o öne çıkar (Ev her günde var, ayırt etmez).
            if let yer = day.yerler.first(where: { PlaceKind.of($0) != .home }) ?? day.yerler.first {
                HStack(spacing: 5) {
                    Image(systemName: PlaceKind.of(yer).symbol).font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(PlaceKind.of(yer).tint))
                    Text(yer).lineLimit(1)
                    if day.yerler.count > 1 { Text("+\(day.yerler.count - 1)").foregroundStyle(Theme.inkFaint) }
                }
                .font(Theme.caption.weight(.medium))
                .foregroundStyle(Theme.ink2)
                .padding(.vertical, 3).padding(.leading, 3).padding(.trailing, Theme.Space.s)
                .background(Capsule().fill(Theme.sunk))
            }
            if let ozet = day.ozet, !ozet.isEmpty {
                Text(ozet).font(Theme.noteTitle.weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            if let body = day.onizleme, !body.isEmpty, body != day.ozet {
                Text(body).font(Theme.f(.subheadline)).foregroundStyle(Theme.ink2)
                    .lineLimit(5).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Theme.Space.s) {
                Text(dateLine).font(Theme.meta).foregroundStyle(Theme.inkFaint)
                Spacer(minLength: 0)
                if !day.kisiler.isEmpty {
                    Label(day.kisiler.prefix(2).joined(separator: ", "), systemImage: "person.2")
                        .font(Theme.meta).foregroundStyle(Theme.inkFaint).lineLimit(1)
                }
                if day.entryCount > 0 {
                    Label("\(day.entryCount)", systemImage: "waveform").font(Theme.meta).foregroundStyle(Theme.inkFaint)
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardPadded()
        .contentShape(Rectangle())
    }

    var dateLine: String {
        [DefterFormat.relativeDay(day.day, today: today), DefterFormat.dayTitle(day.day), DefterFormat.weekdayName(day.day)]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// Bütün günlerin kart akışı.
struct JournalFeed: View {
    @Environment(AppModel.self) private var model

    struct Month: Identifiable { var title: String; var days: [JournalDay]; var id: String { title } }

    var months: [Month] {
        var out: [Month] = []
        for d in model.journalDays {
            let t = DefterFormat.monthTitle(d.day)
            if out.last?.title == t { out[out.count - 1].days.append(d) } else { out.append(Month(title: t, days: [d])) }
        }
        return out
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.m) {
                PageHeader(eyebrow: model.journalDays.isEmpty ? nil : "\(model.journalDays.count) gün", title: "Günlük")
                ForEach(months) { m in
                    Text(m.title).font(Theme.sectionTitle).foregroundStyle(Theme.ink)
                        .padding(.top, Theme.Space.m).padding(.leading, 2)
                    ForEach(m.days) { d in
                        NavigationLink(value: d.day) { JournalCard(day: d, today: model.todayKey) }
                            .buttonStyle(.plain)
                    }
                }
                if let err = model.journalError, model.journalDays.isEmpty {
                    NoticeView(title: "Günlük yüklenemedi", message: err, isError: true)
                } else if !model.journalExhausted {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.Space.l)
                        .task(id: model.journalDays.count) { await model.loadMoreJournal() }
                }
            }
            .padding(.horizontal, Theme.edge)
            .padding(.bottom, Theme.Space.xxl)
            .readableWidth()
        }
        .task { if model.journalDays.isEmpty { await model.refreshJournalHead() } }
        .refreshable { await model.refreshJournalHead() }
    }
}

// MARK: - Yerler haritası (telefon)

/// Bütün günlerin haritası: uzakta kümeler, yakında türünün simgesiyle pinler. Altta Apple Haritalar
/// gibi bir sayfa: görünen alandaki günler ya da seçili yerin günleri; güne dokununca o gün açılır.
struct PhonePlacesMap: View {
    @Environment(AppModel.self) private var model
    @State private var camera: MapCameraPosition = .automatic
    @State private var box: GeoBox?
    @State private var selectedID: String?
    @State private var sheet = true
    @State private var detent: PresentationDetent = .height(240)
    /// Kümeler ve alttaki gün listesi: gövdede değil, harita durunca arka planda bir kez hesaplanır
    /// (Apple Günlük'ün Yerler haritası gibi: liste kaydırırken değil, durunca güncellenir).
    @State private var clusters: [PlaceCluster] = []
    @State private var rows: [PlaceDayRow] = []

    var body: some View {
        Group {
            if let places = model.placeMap {
                map(places)
                    .sheet(isPresented: $sheet) {
                        PlaceDaysSheet(rows: rows, place: selected(places), onClose: { selectedID = nil }) { day in
                            sheet = false
                            model.journalPath.append(day)
                        }
                        .presentationDetents([.height(240), .medium, .large], selection: $detent)
                        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                        .interactiveDismissDisabled()
                    }
            } else if let err = model.placeMapError {
                NoticeView(title: "Yerler yüklenemedi", message: err, isError: true,
                           actionTitle: "Yeniden dene") { Task { await model.loadPlaceMap(force: true) } }
            } else {
                ProgressView("Yerler yükleniyor").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Yerler")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear { sheet = true }
        .onDisappear { sheet = false }
        .task { await model.loadPlaceMap() }
        .task(id: Recalc(box: box, selected: selectedID, count: model.placeMap?.count ?? -1)) {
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
    }

    struct Recalc: Equatable { var box: GeoBox?; var selected: String?; var count: Int }

    func map(_ places: [PlaceDays]) -> some View {
        Map(position: $camera) {
            ForEach(clusters) { c in
                let coord = CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon)
                if let p = c.single {
                    Annotation(p.name ?? "Adsız yer", coordinate: coord, anchor: .center) {
                        Button { withAnimation(.snappy) { selectedID = p.id; detent = .medium } } label: {
                            MacPlacePin(place: p, selected: p.id == selectedID).padding(6).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(p.name ?? "Adsız yer"), \(p.days.count) gün")
                    }
                    .annotationTitles(.hidden)
                } else {
                    Annotation("\(c.places.count) yer", coordinate: coord, anchor: .center) {
                        Button { zoom(to: c) } label: {
                            MacPlaceClusterBubble(count: c.places.count).padding(4).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(c.places.count) yer, yakınlaştır")
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .safeAreaPadding(.bottom, 240)
        .onMapCameraChange(frequency: .onEnd) { ctx in box = GeoBox(ctx.region) }
        .onAppear {
            if box == nil, let all = GeoBox.all(places) { box = all; camera = .region(all.region) }
        }
        .ignoresSafeArea(edges: .bottom)
    }

    func zoom(to c: PlaceCluster) {
        guard let b = GeoBox.around(c.places.map { ($0.lat, $0.lon) }, pad: 0.25, minSpan: 0.01) else { return }
        withAnimation(.easeInOut(duration: 0.45)) { camera = .region(b.region) }
    }

    func selected(_ places: [PlaceDays]) -> PlaceDays? { selectedID.flatMap { id in places.first { $0.id == id } } }
}

/// Haritanın altındaki sayfa: başlık (yer ya da "Bu alanda") ve gün kartları.
struct PlaceDaysSheet: View {
    @Environment(AppModel.self) private var model
    var rows: [PlaceDayRow]
    var place: PlaceDays?
    var onClose: () -> Void
    var onOpen: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Space.s) {
                if let place {
                    let kind = PlaceKind.of(place.name)
                    Image(systemName: kind.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 26, height: 26).background(Circle().fill(kind.tint))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(place.name ?? "Adsız yer").font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("\(place.days.count) gün").font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                    }
                    Spacer()
                    Button(action: onClose) { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(Theme.inkFaint) }
                        .buttonStyle(.plain).accessibilityLabel("Seçimi kaldır")
                } else {
                    Text("Bu alanda").font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("\(rows.count) gün").font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                    Spacer()
                }
            }
            .padding(.horizontal, Theme.edge)
            .padding(.top, Theme.Space.l)
            .padding(.bottom, Theme.Space.s)
            if rows.isEmpty {
                Text("Haritayı kaydır ya da uzaklaş.").font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                    .padding(.horizontal, Theme.edge)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.Space.s) {
                        ForEach(rows) { r in
                            Button { onOpen(r.day) } label: {
                                if let j = model.journalIndex[r.day] {
                                    JournalCard(day: j, today: model.todayKey)
                                } else {
                                    JournalCard(day: JournalDay(day: r.day, yerler: r.places), today: model.todayKey)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Theme.edge)
                    .padding(.bottom, Theme.Space.l)
                }
            }
        }
        .sheetBackground()
    }
}
