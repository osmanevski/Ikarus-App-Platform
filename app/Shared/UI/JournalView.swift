import SwiftUI
import MapKit

struct JournalView: View {
    @Environment(AppModel.self) private var model
    /// 21 Kas (Osman, Apple Günlük): açılışta gün kartları; takvim (19 Kas düzeni) üstteki düğmeyle.
    @AppStorage("defter.gunlukTakvim") private var calendarMode = false

    var body: some View {
        @Bindable var model = model
        let key = model.journalDay ?? model.todayKey
        NavigationStack(path: $model.journalPath) {
            Group {
                #if os(iOS)
                if calendarMode { calendar(key) } else { JournalFeed() }
                #else
                calendar(key)
                #endif
            }
            .screenBackground()
            .pageBar("Günlük")
            .toolbar {
                #if os(iOS)
                if calendarMode, key != model.todayKey {
                    ToolbarItem(placement: .navigation) { Button("Bugün") { model.journalDay = nil } }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { model.journalPath.append(Self.statsRoute) } label: { Image(systemName: "chart.bar.xaxis") }
                        .accessibilityLabel("İstatistik")
                    Button { model.journalPath.append(Self.mapRoute) } label: { Image(systemName: "map") }
                        .accessibilityLabel("Yerler haritası")
                    Button { withAnimation(.snappy) { calendarMode.toggle() } } label: {
                        Image(systemName: calendarMode ? "rectangle.stack" : "calendar")
                    }
                    .accessibilityLabel(calendarMode ? "Gün kartları" : "Takvim")
                }
                #else
                ToolbarItem(placement: .primaryAction) { DayMenu(key: key) }
                #endif
            }
            .navigationDestination(for: String.self) { r in
                if r == Self.mapRoute { PhonePlacesMap() }
                else if r == Self.statsRoute { IstatistikView() }
                else { DayPage(key: r) }
            }
            .askContext(calendarMode ? .day(key, title: DefterFormat.dayTitle(key)) : AskContextItem(kind: .home, title: "Günlük"))
        }
    }

    static let mapRoute = "__yerler__"
    static let statsRoute = "__istatistik__"

    /// 19 Kas düzeni: ay takvimi üstte, seçilen gün altında.
    func calendar(_ key: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionGap) {
                PageHeader(title: "Günlük")
                MonthCalendar(selected: key) { d in model.journalDay = d }
                    .padding(Theme.Space.s)
                    .card()
                DayBody(key: key)
                    .id(key)
            }
            .padding(.horizontal, Theme.edge)
            .padding(.bottom, Theme.Space.xxl)
            .readableWidth()
        }
        .refreshable { await model.load(key) }
    }

    struct Month { var title: String; var days: [JournalDay] }

    var months: [Month] {
        var out: [Month] = []
        for d in model.journalDays {
            let t = DefterFormat.monthTitle(d.day)
            if out.last?.title == t { out[out.count - 1].days.append(d) } else { out.append(Month(title: t, days: [d])) }
        }
        return out
    }
}

/// Günlük listesi satırı: tarih, özet, küçük kişi/yer satırı.
struct JournalRow: View {
    var day: JournalDay
    var today: String
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Text(DefterFormat.dayTitle(day.day)).font(Theme.sectionTitle).foregroundStyle(Theme.ink)
                Text(DefterFormat.relativeDay(day.day, today: today) ?? DefterFormat.weekdayName(day.day))
                    .metaText()
            }
            if let line = day.ozet, !line.isEmpty {
                Text(line).journalText().lineLimit(2)
            }
            if !metaLine.isEmpty {
                Text(metaLine).metaText().lineLimit(1)
            }
        }
        .padding(.vertical, Theme.Space.s)
    }
    var metaLine: String {
        var parts: [String] = []
        if !day.kisiler.isEmpty { parts.append(day.kisiler.prefix(3).joined(separator: ", ")) }
        if !day.yerler.isEmpty { parts.append(day.yerler.prefix(3).joined(separator: ", ")) }
        if day.entryCount > 0 { parts.append("\(day.entryCount) kayıt") }
        return parts.joined(separator: " · ")
    }
}

/// Bir günün sayfası: alanlar, kayıtlar (Osman'ın sözü), yerler.
/// Tek başına açılan gün sayfası (arama sonucu, Notlar'daki gün bağlantısı).
struct DayPage: View {
    @Environment(AppModel.self) private var model
    var key: String

    var body: some View {
        ScrollView {
            DayBody(key: key, pageTitle: true)
                .padding(.horizontal, Theme.edge)
                .padding(.bottom, Theme.Space.l)
                .readableWidth()
        }
        .screenBackground()
        .pageBar(DefterFormat.dayTitle(key))
        .askContext(.day(key, title: DefterFormat.dayTitle(key)))
        .toolbar {
            #if os(iOS)
            ToolbarItemGroup(placement: .topBarTrailing) {
                DayMenu(key: key)
            }
            #else
            ToolbarItem(placement: .primaryAction) { DayMenu(key: key) }
            #endif
        }
    }
}

/// Bir günün içeriği: alanlar, günlük belgesi, kayıt kartları, çizelge. Hem ayrı sayfada hem
/// Günlük sekmesinde takvimin altında kullanılır.
struct DayBody: View {
    @Environment(AppModel.self) private var model
    var key: String
    /// Tek başına gün sayfası: gün, sayfa başlığıdır. Günlük sekmesinde takvimin altındaki bölüm başlığıdır.
    var pageTitle = false
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.sectionGap) {
            if pageTitle {
                PageHeader(eyebrow: [DefterFormat.relativeDay(key, today: model.todayKey), DefterFormat.weekdayName(key)]
                                .compactMap { $0 }.joined(separator: " · "),
                           title: DefterFormat.dayTitle(key))
            } else {
                DayHeading(key: key, today: model.todayKey).padding(.horizontal, 2)
            }
            if let day = model.days[key] {
                fields(day.fields)
                DayDocSection(key: key, editing: $editing)
                #if os(iOS)
                DayPhotosSection(key: key)
                #endif
                entries(day)
                timeline(day)
            } else if let err = model.dayErrors[key] {
                NoticeView(title: "Gün yüklenemedi", message: err, isError: true)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task(id: key) { await model.load(key) }
    }

    @ViewBuilder func fields(_ f: DayFields) -> some View {
        let hasOzet = f.ozet?.isEmpty == false
        if hasOzet || !f.kisiler.isEmpty || !f.yerler.isEmpty || !f.etiketler.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                if let ozet = f.ozet, hasOzet {
                    FieldRow(label: "Özet") {
                        Text(ozet).journalText().fixedSize(horizontal: false, vertical: true)
                    }
                }
                ChipsField(label: "Kişiler", values: f.kisiler)
                ChipsField(label: "Yerler", values: f.yerler)
                ChipsField(label: "Etiketler", values: f.etiketler)
            }
            .cardPadded()
        }
    }

    /// Günün günlük blokları (Notion / Mesajlar); kaynak etiketi + Markdown gövde.
    @ViewBuilder func journal(_ day: Day) -> some View {
        let blocks = day.journal.filter { !$0.bodyMd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !blocks.isEmpty {
            PageSection("Günlük") {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            Chip(text: b.sourceLabel, accent: true)
                            MarkdownView(source: b.bodyMd)
                        }
                    }
                }
                .cardPadded()
            }
        }
    }

    @ViewBuilder func entries(_ day: Day) -> some View {
        let flow = DayFlow.build(day: day, extra: model.localEntries.filter { $0.day == key })
        let pairs: [(Entry, String?)] = flow.rows.flatMap { row in
            row.entries.map { e -> (Entry, String?) in
                if case .stay(let s) = row.item { return (e, s.place.name) }
                if case .move(let m) = row.item { return (e, DefterFormat.modeName(m.mode)) }
                return (e, nil)
            }
        } + flow.loose.map { ($0, nil) }
        // Geçmiş günlükte Defter kaydı yoksa bölüm hiç görünmez.
        if !pairs.isEmpty {
            PageSection("Kayıtlar") {
                VStack(alignment: .leading, spacing: 0) {
                    let sorted = pairs.sorted { $0.0.createdAt < $1.0.createdAt }
                    ForEach(Array(sorted.enumerated()), id: \.element.0.id) { i, pair in
                        if i > 0 { RowDivider(inset: 0).padding(.top, Theme.Space.m).padding(.bottom, Theme.Space.xs) }
                        EntryWithPhotos(entry: pair.0, photos: day.photos, placeLabel: pair.1)
                    }
                }
                .padding(.top, -Theme.Space.s)   // EntryRow'un kendi üst boşluğu
                .cardPadded()
            }
        }
    }

    @ViewBuilder func timeline(_ day: Day) -> some View {
        let hasGrid = day.grid.contains { $0.placeId != nil || $0.label != nil || $0.moving }
        if !day.stays.isEmpty || hasGrid {
            PageSection(title: "Çizelge") {
                Button {
                    model.timelineDay = key
                    model.tab = .timeline
                } label: { Label("Haritada aç", systemImage: "map") }
                    .buttonStyle(.inlineLink)
            } content: {
                // Günün haritası günlüğün yanında (Osman, 19 Kas): kartın başı harita, altı duraklar.
                VStack(alignment: .leading, spacing: 0) {
                    MiniDayMap(day: day).frame(height: 180)
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        if !day.grid.isEmpty { DayStrip(grid: day.grid).padding(.bottom, Theme.Space.xs) }
                        let mesaj = MesajYerlesim.maddeler(day)
                        ForEach(day.stays) { s in
                            HStack(alignment: .firstTextBaseline) {
                                Text(s.place.name ?? "Adsız yer").font(Theme.ui).foregroundStyle(Theme.ink)
                                Spacer()
                                Text(DefterFormat.range(s.start, s.end)).metaText()
                            }
                            // Mesajlardan günlük maddeleri o durakta (22 Kas, Osman: çizelge–akış eşlemesi).
                            ForEach(MesajYerlesim.durakta(mesaj, s, gun: day.day, tum: day.stays)) {
                                MesajMaddeRow(madde: $0).padding(.leading, Theme.Space.m)
                            }
                            ForEach(HarcamaYerlesim.durakta(day, s)) { HarcamaRow(h: $0).padding(.leading, Theme.Space.m) }
                            #if os(iOS)
                            StayLibraryPhotos(stay: s, height: 60).padding(.leading, Theme.Space.m)
                            #endif
                        }
                        let kalan = MesajYerlesim.duraksiz(mesaj, day)
                        if !kalan.isEmpty {
                            Text("Mesajlardan").font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                                .padding(.top, Theme.Space.xs)
                            ForEach(kalan) { MesajMaddeRow(madde: $0) }
                        }
                        if !day.harcamalar.isEmpty { HarcamaOzeti(day: day) }
                    }
                    .padding(Theme.cardPad)
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .card()
            }
        } else if !day.harcamalar.isEmpty {
            // Konum verisi olmayan gün: harcamalar yine görünsün (22 Kas).
            PageSection("Harcamalar") { HarcamaOzeti(day: day).cardPadded() }
        }
    }
}

/// Günlük'teki küçük harita: dokununca Çizelge'ye gitmek için ayrı düğme var, burada yalnız bakılır.
struct MiniDayMap: View {
    var day: Day
    @State private var camera: MapCameraPosition = .automatic
    var body: some View {
        DayMap(day: day, camera: $camera, onStay: { _ in })
            .allowsHitTesting(false)   // gün değişince kadrajı DayMap kurar
    }
}
