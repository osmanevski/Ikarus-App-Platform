import SwiftUI

// MARK: - Notlar (Notion Ana Sayfa'nın karşılığı)

struct NotesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.notesPath) {
            NotesHome()
                .navigationDestination(for: NotesRoute.self) { NotesRouteView(route: $0) }
        }
    }
}

struct NotesRouteView: View {
    var route: NotesRoute
    var body: some View {
        switch route {
        case .collection(let key, let status): CollectionScreen(key: key, initialStatus: status).askToolbar()
        case .note(let ref): NoteScreen(ref: ref).askToolbar()
        case .day(let key): DayPage(key: key)
        case .pdf(let pdf): CoursePdfScreen(pdf: pdf)
        }
    }
}

struct NotesHome: View {
    @Environment(AppModel.self) private var model
    @State private var archiveOpen = false
    #if os(iOS)
    static let searchPlacement = SearchFieldPlacement.navigationBarDrawer(displayMode: .always)
    #else
    static let searchPlacement = SearchFieldPlacement.automatic
    #endif

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionGap) {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    PageHeader(eyebrow: model.home.map { "\($0.collections.reduce(0) { $0 + $1.count }) not" }, title: "Notlar")
                    #if os(iOS)
                    SearchField(text: $model.notesQuery, prompt: "Notlarda ara")
                    #endif
                }
                if !model.notesQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                    SearchResultsView(query: model.notesQuery)
                } else if let home = model.home {
                    content(home)
                } else if let err = model.homeError {
                    NoticeView(title: "Notlar yüklenemedi", message: err, isError: true,
                               actionTitle: "Ayarlar") { model.showSettings = true }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, Theme.Space.xxl)
                }
            }
            .padding(.horizontal, Theme.edge)
            .padding(.bottom, Theme.Space.xxl)
            .frame(maxWidth: Theme.notesMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .screenBackground()
        .pageBar("Notlar")
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { model.showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Ayarlar")
            }
        }
        #else
        .searchable(text: $model.notesQuery, placement: Self.searchPlacement, prompt: "Notlarda ara")
        // Mac'te Ayarlar uygulama menüsünde (⌘,); pencere araç çubuğunda dişli yok (HIG settings).
        #endif
        .refreshable { await model.loadHome() }
        .task { if model.home == nil { await model.loadHome() } }
        .askContext(.home)
    }

    @ViewBuilder func content(_ home: HomeResponse) -> some View {
        SplitRow(ratio: 0.58, spacing: Theme.sectionGap) {
            TodayPanel(today: home.today, todayKey: model.todayKey)
            ContinuePanel(items: home.continue, cards: home.collections + home.links + home.archive)
        }

        PageSection("Notlarım") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.m), count: 3),
                      spacing: Theme.Space.m) {
                ForEach(home.collections) { c in
                    NavigationLink(value: NotesRoute.collection(c.key, status: nil)) { CollectionTile(card: c) }
                        .buttonStyle(.plain)
                }
            }
            if !home.links.isEmpty {
                CardRows(cards: home.links).padding(.top, Theme.Space.xs)
            }
        }

        if !home.archive.isEmpty {
            // Kapalı başlar; başlığa dokununca açılır.
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Button { withAnimation(.snappy(duration: 0.2)) { archiveOpen.toggle() } } label: {
                    SectionHeading(title: "Geçmiş ve arşiv") {
                        Image(systemName: "chevron.right").font(Theme.f(.footnote).weight(.semibold))
                            .foregroundStyle(Theme.free)
                            .rotationEffect(.degrees(archiveOpen ? 90 : 0))
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(archiveOpen ? "açık" : "kapalı")
                if archiveOpen { CardRows(cards: home.archive) }
            }
        }

        if Theme.showsExplanations, let d = home.mirrorExported {
            Text("Notion aynası: \(d.formatted(date: .abbreviated, time: .shortened))")
                .font(Theme.meta).foregroundStyle(Theme.free)
        }
    }
}

/// Koleksiyon satırları tek kartta (yer imleri, arşiv). Günlükler Günlük sekmesine gider.
struct CardRows: View {
    @Environment(AppModel.self) private var model
    var cards: [CollectionCard]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(cards.enumerated()), id: \.element.id) { i, c in
                if i > 0 { RowDivider(inset: Theme.cardPad + Theme.iconSize + Theme.Space.m) }
                Group {
                    if c.key == "gunluk" {
                        Button { model.tab = .journal } label: { ArchiveRow(card: c) }
                    } else {
                        NavigationLink(value: NotesRoute.collection(c.key, status: nil)) { ArchiveRow(card: c) }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }
}

/// Telefonda üst üste, geniş ekranda yan yana (oran `ratio` / 1 - ratio); yan yana iken eşit yükseklik.
struct SplitRow: Layout {
    var ratio: CGFloat = 0.58
    var spacing: CGFloat = Theme.Space.m
    var threshold: CGFloat = 560

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 375
        if w >= threshold, subviews.count == 2 {
            let (a, b) = widths(w)
            let h = max(subviews[0].sizeThatFits(.init(width: a, height: nil)).height,
                        subviews[1].sizeThatFits(.init(width: b, height: nil)).height)
            return CGSize(width: w, height: h)
        }
        let hs = subviews.map { $0.sizeThatFits(.init(width: w, height: nil)).height }
        return CGSize(width: w, height: hs.reduce(0, +) + spacing * CGFloat(max(0, hs.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let w = bounds.width
        if w >= threshold, subviews.count == 2 {
            let (a, b) = widths(w)
            let h = bounds.height
            subviews[0].place(at: bounds.origin, proposal: .init(width: a, height: h))
            subviews[1].place(at: CGPoint(x: bounds.minX + a + spacing, y: bounds.minY), proposal: .init(width: b, height: h))
            return
        }
        var y = bounds.minY
        for s in subviews {
            let h = s.sizeThatFits(.init(width: w, height: nil)).height
            s.place(at: CGPoint(x: bounds.minX, y: y), proposal: .init(width: w, height: h))
            y += h + spacing
        }
    }

    private func widths(_ w: CGFloat) -> (CGFloat, CGFloat) {
        let a = ((w - spacing) * ratio).rounded()
        return (a, w - spacing - a)
    }
}

/// Bugün paneli: günün günlüğüne gider.
struct TodayPanel: View {
    var today: HomeToday?
    var todayKey: String
    var body: some View {
        let key = today?.day ?? todayKey
        NavigationLink(value: NotesRoute.day(key)) {
            Panel(title: "Bugün") {
                Text(DefterFormat.dayTitle(key) + " · " + DefterFormat.weekdayName(key))
                    .font(Theme.noteTitle).foregroundStyle(Theme.ink)
                if let line = today?.firstLine, !line.isEmpty {
                    Text(line).journalText().lineLimit(3).multilineTextAlignment(.leading)
                } else {
                    Text("Henüz kayıt yok.").font(Theme.ui).foregroundStyle(Theme.inkSecondary)
                }
                Text(meta).metaText()
            }
        }
        .buttonStyle(.plain)
    }
    var meta: String {
        var parts = ["\(today?.entryCount ?? 0) kayıt"]
        if today?.hasJournal == true { parts.append("günlük var") }
        return parts.joined(separator: " · ")
    }
}

/// Devam et paneli: şu an okunan kitap vb.
struct ContinuePanel: View {
    var items: [ContinueItem]
    var cards: [CollectionCard]
    var body: some View {
        Panel(title: "Devam et") {
            if items.isEmpty {
                Text("—").foregroundStyle(Theme.inkSecondary)
            }
            ForEach(items) { item in
                NavigationLink(value: route(item)) {
                    HStack(spacing: Theme.Space.s) {
                        let card = cards.first { $0.key == item.collection }
                        PageIcon(emoji: item.emoji ?? card?.emoji, symbol: icon(item), color: card?.color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(NoteIcon.strip(item.title, item.emoji)).font(Theme.noteTitle).foregroundStyle(Theme.ink).lineLimit(2)
                            if let label = cards.first(where: { $0.key == item.collection })?.label {
                                Text(label).metaText()
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(Theme.f(.footnote).weight(.semibold))
                            .foregroundStyle(Theme.inkFaint).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
    func route(_ i: ContinueItem) -> NotesRoute {
        if let ref = i.ref { return .note(ref) }
        return .collection(i.collection ?? "kitaplar", status: nil)
    }
    func icon(_ i: ContinueItem) -> String { cards.first { $0.key == i.collection }?.icon ?? "bookmark" }
}

/// Etiketli kart: Bugün ve Devam et.
struct Panel<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(title).font(Theme.caption).foregroundStyle(Theme.inkSecondary)
            content
            Spacer(minLength: 0)
        }
        .padding(Theme.cardPad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
        .contentShape(Rectangle())
    }
}

/// Koleksiyon kutucuğu: sayfa simgesi + ad + sade sayı. Açıklama yok.
struct CollectionTile: View {
    var card: CollectionCard
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            PageIcon(emoji: card.emoji, symbol: card.icon, color: card.color, size: 38)
            Spacer(minLength: Theme.Space.s)
            Text(card.label)
                .font(Theme.tileTitle)
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.leading)
            Text("\(card.count)").metaText()
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, minHeight: Theme.tileHeight, alignment: .topLeading)
        .card()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(card.label), \(card.count)")
    }
}

struct ArchiveRow: View {
    var card: CollectionCard
    var body: some View {
        HStack(spacing: Theme.Space.m) {
            PageIcon(emoji: card.emoji, symbol: card.icon, color: card.color)
            Text(card.label).font(Theme.noteTitle).foregroundStyle(Theme.ink)
            Spacer()
            Text("\(card.count)").metaText()
            Image(systemName: "chevron.right").font(Theme.f(.footnote)).foregroundStyle(Theme.inkFaint).accessibilityHidden(true)
        }
        .padding(.horizontal, Theme.cardPad)
        .padding(.vertical, Theme.Space.s + 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Arama

struct SearchResultsView: View {
    @Environment(AppModel.self) private var model
    var query: String
    @State private var results: [SearchResult]? = nil
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.sectionGap) {
            if let error {
                NoticeView(title: "Arama yapılamadı", message: error, isError: true)
            } else if let results {
                if results.isEmpty {
                    NoticeView(title: "Sonuç yok", message: "“\(query)” hiçbir notta geçmiyor.")
                }
                group("Notlar", results.filter { $0.kind == .note })
                group("Günlük", results.filter { $0.kind == .day })
                group("Kayıtlar", results.filter { $0.kind == .entry })
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, Theme.Space.xl)
            }
        }
        .task(id: query) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let api = model.api else { return }
            do {
                let r = try await api.search(query)
                if !Task.isCancelled { results = r; error = nil }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
            }
        }
    }

    @ViewBuilder func group(_ title: String, _ items: [SearchResult]) -> some View {
        if !items.isEmpty {
            PageSection(title) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, r in
                        if i > 0 { RowDivider() }
                        NavigationLink(value: route(r)) { SearchRow(result: r, collectionLabel: label(r.collection)) }
                            .buttonStyle(.plain)
                    }
                }
                .card()
            }
        }
    }

    func route(_ r: SearchResult) -> NotesRoute {
        switch r.kind {
        case .note: .note(r.ref)
        case .day: .day(r.day ?? String(r.ref.dropFirst(4)))
        case .entry: .day(r.day ?? model.todayKey)
        }
    }

    func label(_ key: String?) -> String? {
        guard let key, let h = model.home else { return nil }
        return (h.collections + h.links + h.archive).first { $0.key == key }?.label
    }
}

struct SearchRow: View {
    var result: SearchResult
    var collectionLabel: String?
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text([result.emoji, result.displayTitle].compactMap { $0 }.joined(separator: " "))
                    .font(Theme.noteTitle).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: Theme.Space.s)
                if let collectionLabel { Text(collectionLabel).metaText() }
            }
            if let s = result.snippet, !s.isEmpty {
                Text(s).font(Theme.f(.subheadline)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
            }
        }
        .padding(.horizontal, Theme.cardPad)
        .padding(.vertical, Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Koleksiyon

struct CollectionScreen: View {
    @Environment(AppModel.self) private var model
    var key: String
    var initialStatus: String?

    @State private var response: CollectionResponse?
    @State private var facets: [String] = []
    @State private var status: String?
    @State private var query = ""
    @State private var error: String?
    @State private var started = false
    @State private var sort: CollectionLayout.Sort = .natural
    /// Etiket süzgeçleri: sütun → seçili değerler (Platformlar, Tür). Liste zaten bütün, süzme yerelde.
    @State private var tagFilter: [String: Set<String>] = [:]
    /// Tablo satırı sayfa değil kayıttır: dokununca kart açılır (Osman, 19 Kas).
    @State private var card: NoteItem?
    @State private var afterCard: (() -> Void)?
    @State private var editing: ItemEditTarget?
    @State private var toDelete: NoteItem?
    @AppStorage("defter.tabloGorunumu") private var tableMode = false
    /// Adlı Notion görünümü (İzlenecek, Platformlara Göre…); seçim koleksiyon başına saklanır.
    @State private var viewID: String?

    var editable: Bool { response?.editable ?? false }

    var layout: CollectionLayout? {
        guard let r = response, r.kind == .table, !r.columns.isEmpty else { return nil }
        return CollectionLayout(columns: r.columns)
    }

    var engine: NamedViewEngine? {
        guard let r = response, let t = layout?.title else { return nil }
        return NamedViewEngine(schema: r.schema, titleLabel: t)
    }

    /// Etkin adlı görünüm: seçilen ya da ilki. Görünümü olmayan koleksiyonda nil.
    var activeView: NamedView? {
        guard let r = response, !r.views.isEmpty else { return nil }
        return r.views.first { $0.id == viewID } ?? r.views.first
    }

    var chipColumns: [String: NotionChipColumn] { NotionChipColumn.table(response?.schema ?? []) }

    var shownItems: [NoteItem] {
        guard let r = response else { return [] }
        guard let layout else { return r.items }
        var items = r.items
        if let v = activeView, let engine { items = engine.apply(v, to: items) }
        for (col, wanted) in tagFilter { items = layout.filter(items, column: col, anyOf: wanted) }
        return activeView == nil || sort != .natural ? layout.sorted(items, by: sort) : items
    }

    var body: some View {
        Group {
            if tableMode, activeView?.layout ?? .table == .table, let layout, let response, !response.items.isEmpty {
                VStack(spacing: Theme.Space.m) {
                    header.padding(.horizontal, Theme.edge)
                    if filtersActive { activeFilters }
                    CollectionTable(layout: layout, items: shownItems,
                                    menu: editable ? { AnyView(itemActions($0)) } : nil) { card = $0 }
                }
            } else {
                list
            }
        }
        .screenBackground()
        .pageBar(label)
        // 21 Kas (Osman, Notion mobil): üst çubuk işlevsel — görünüm seçici ortada, süzgeç,
        // sıralama ve yeni kayıt sağda. Ayrı sekme ve süzgeç satırları yok.
        // Not: araçlar gezinme çubuğunda değil, başlığın altındaki veritabanı satırında (`dbBar`).
        // Kart kapanınca sıradaki sayfa açılır: iki sayfa aynı anda istenince ikincisi yutuluyordu.
        .sheet(item: $card, onDismiss: {
            if let next = afterCard { afterCard = nil; next() }
        }) { item in
            if let layout {
                RecordCard(item: item, layout: layout, onEdit: editable ? {
                    afterCard = { editing = ItemEditTarget(ref: item.ref) }
                    card = nil
                } : nil, onDelete: editable ? {
                    afterCard = { toDelete = item }
                    card = nil
                } : nil) {
                    card = nil
                    model.notesPath.append(.note(item.ref))
                }
            }
        }
        .sheet(item: $editing) { t in
            CollectionItemEditor(key: key, label: response?.label ?? key, schema: response?.schema ?? [], ref: t.ref)
        }
        .confirmationDialog("\(toDelete?.title ?? "") silinsin mi?", isPresented: Binding(
            get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible) {
            Button("Kaydı sil", role: .destructive) {
                if let item = toDelete { Task { await model.deleteItem(key, item) } }
                toDelete = nil
            }
            Button("Vazgeç", role: .cancel) { toDelete = nil }
        } message: {
            Text("Vault'taki dosyası da silinir. Hemen \"Geri al\" diyebilirsin; sonra git geçmişinden döner.")
        }
        .searchable(text: $query, placement: .automatic, prompt: "Bu koleksiyonda ara")
        .compactSearch()
        .askContext(.collection(key, title: response?.label ?? model.home?.collections.first { $0.key == key }?.label ?? key))
        .onChange(of: model.collectionsVersion) { Task { await load() } }
        .task(id: "\(status ?? "")|\(query)") {
            if !started { started = true; status = initialStatus; if initialStatus != nil { return } }
            else { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard !Task.isCancelled else { return }
            await load()
        }
        .refreshable { await load() }
    }

    /// Notlar ana ekranındaki kart: cevap gelmeden de ad ve simge bilinir.
    var homeCard: CollectionCard? {
        guard let h = model.home else { return nil }
        return (h.collections + h.links + h.archive).first { $0.key == key }
    }
    var label: String { response?.label ?? homeCard?.label ?? "" }
    var color: String? { response?.color ?? homeCard?.color }

    /// Sayfa başı: (kapak) · kayıt sayısı → simge + ad.
    var coverID: String? { response?.cover ?? homeCard?.cover }

    @ViewBuilder var header: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            PageHeader(eyebrow: response != nil ? "\(shownItems.count) kayıt" : nil,
                       title: [response?.emoji ?? homeCard?.emoji, label].compactMap { $0 }.joined(separator: " "))
            if response != nil, hasTools { dbBar }
            if let intro = response?.intro, !intro.isEmpty, query.isEmpty {
                Text((try? AttributedString(markdown: intro, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(intro))
                    .font(Theme.f(.subheadline)).foregroundStyle(Theme.free)
            }
        }
    }

    var list: some View {
        List {
            // Notion gibi: kapak ekranın bir kenarından öbürüne.
            if let coverID {
                CoverBanner(id: coverID, bleed: true)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: Theme.Space.s, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            header
                .listRowInsets(EdgeInsets(top: 0, leading: Theme.edge, bottom: Theme.Space.s, trailing: Theme.edge))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            if filtersActive {
                activeFilters
                .listRowInsets(EdgeInsets(top: Theme.Space.xs, leading: 0, bottom: Theme.Space.m, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if response != nil, key == "yer-imleri" {
                BookmarkRows(items: shownItems)
            } else if response != nil, key == "ders", query.isEmpty {
                CourseRows(items: shownItems)
            } else if response != nil, let v = activeView, v.layout == .board, let engine {
                boardRows(engine.groups(shownItems, by: v.groupBy ?? "", hideEmpty: v.hideEmptyGroups), engine: engine, field: v.groupBy ?? "")
            } else if response != nil, let v = activeView, v.layout == .timeline, let engine {
                timelineRows(engine.bars(shownItems, v.timeline ?? NamedViewTimeline(start: "")))
            } else if response != nil {
                let items = shownItems
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    rowLink(item)
                        .listRowInsets(EdgeInsets(top: Theme.Space.s + 2, leading: Theme.edge + Theme.cardPad,
                                                  bottom: Theme.Space.s + 2, trailing: Theme.edge + Theme.cardPad))
                        .listRowBackground(CardRowBackground(first: i == 0, last: i == items.count - 1))
                        .listRowSeparator(.hidden)
                }
                if items.isEmpty {
                    NoticeView(title: query.isEmpty && status == nil && tagFilter.isEmpty ? "Henüz not yok" : "Sonuç yok")
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } else if let error {
                NoticeView(title: "Yüklenemedi", message: error, isError: true)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
    }

    func load() async {
        guard let api = model.api else { error = APIError.notConfigured.localizedDescription; return }
        do {
            let r = try await api.collection(key, q: query.isEmpty ? nil : query, status: status)
            if Task.isCancelled { return }
            response = r
            if facets.isEmpty { facets = r.statusFacet }
            model.columnsByCollection[key] = r.columns
            error = nil
            if AppModel.arg("-openCard") != nil, card == nil, r.kind == .table { card = r.items.first }
        } catch is CancellationError {
        } catch {
            if Task.isCancelled { return }
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    @ViewBuilder func rowLink(_ item: NoteItem) -> some View {
        if layout != nil {
            Button { card = item } label: {
                HStack { CollectionRow(item: item, layout: layout, chips: chipColumns); Image(systemName: "chevron.right").font(Theme.f(.footnote).weight(.semibold)).foregroundStyle(Theme.inkFaint) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { if editable { itemActions(item) } }
        } else {
            NavigationLink(value: NotesRoute.note(item.ref)) { CollectionRow(item: item, layout: layout, color: color) }
        }
    }

    /// Uzun basış: düzenle / sil (Osman görünür "…" istemiyor).
    @ViewBuilder func itemActions(_ item: NoteItem) -> some View {
        Button { editing = ItemEditTarget(ref: item.ref) } label: { Label("Düzenle", systemImage: "pencil") }
        Button(role: .destructive) { toDelete = item } label: { Label("Sil", systemImage: "trash") }
    }

    var hasFilterRow: Bool { (!facets.isEmpty && (response?.views.isEmpty ?? true)) || !(layout?.tags.isEmpty ?? true) }

    // MARK: Üst çubuk menüleri (telefon)

    var filtersActive: Bool { status != nil || !tagFilter.isEmpty }

    var hasTools: Bool { !(response?.views.isEmpty ?? true) || hasFilterRow || layout != nil || editable }

    /// Notion'un veritabanı satırı: solda görünüm seçici, sağda süzgeç, sıralama, yeni kayıt.
    var dbBar: some View {
        HStack(spacing: Theme.Space.l) {
            if let r = response, !r.views.isEmpty { viewMenu(r.views) }
            Spacer(minLength: 0)
            Group {
                if hasFilterRow { filterMenu }
                if let layout { sortMenu(layout) }
                if editable {
                    Button { editing = ItemEditTarget(ref: nil) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Kayıt ekle")
                }
            }
            .font(Theme.ui.weight(.medium))
            .foregroundStyle(Theme.accent)
            .frame(minWidth: 32, minHeight: 32)
        }
        .buttonStyle(.plain)
        .padding(.top, Theme.Space.xs)
    }

    /// Görünüm seçici: "İzlenecek ⌄" (Notion'un "Günlük Ak ⌄"u).
    func viewMenu(_ views: [NamedView]) -> some View {
        Menu {
            ForEach(views) { v in
                Button {
                    viewID = v.id
                    UserDefaults.standard.set(v.id, forKey: "defter.gorunum.\(key)")
                } label: {
                    if v.id == activeView?.id { Label(v.name, systemImage: "checkmark") }
                    else { Label(v.name, systemImage: v.layout.symbol) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: activeView?.layout.symbol ?? "tablecells").font(Theme.meta)
                Text(activeView?.name ?? "Görünüm").font(Theme.ui.weight(.semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(Theme.f(.caption2).weight(.bold))
            }
            .foregroundStyle(Theme.ink)
        }
        .onAppear { if viewID == nil { viewID = UserDefaults.standard.string(forKey: "defter.gorunum.\(key)") } }
        .accessibilityLabel("Görünüm: \(activeView?.name ?? "")")
    }

    /// Süzgeç: durum ve etiket sütunları alt menülerde, birden çok değer seçilebilir.
    var filterMenu: some View {
        Menu {
            if filtersActive {
                Button("Filtreleri kaldır", systemImage: "xmark") { status = nil; tagFilter = [:] }
            }
            if !facets.isEmpty, response?.views.isEmpty ?? true {
                Picker("Durum", selection: $status) {
                    Text("Tümü").tag(String?.none)
                    ForEach(facets, id: \.self) { Text($0).tag(Optional($0)) }
                }
                .pickerStyle(.menu)
            }
            if let layout, let response {
                ForEach(layout.tags, id: \.self) { col in
                    Menu(col) {
                        let chosen = tagFilter[col] ?? []
                        ForEach(layout.values(of: col, in: response.items), id: \.self) { v in
                            Button {
                                var s = chosen
                                if s.contains(v) { s.remove(v) } else { s.insert(v) }
                                tagFilter[col] = s.isEmpty ? nil : s
                            } label: {
                                if chosen.contains(v) { Label(v, systemImage: "checkmark") } else { Text(v) }
                            }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: filtersActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
        #if os(iOS)
        .menuActionDismissBehavior(.disabled)
        #endif
        .accessibilityLabel("Filtre")
    }

    /// Sıralama ve kart/tablo.
    func sortMenu(_ layout: CollectionLayout) -> some View {
        Menu {
            Picker("Sırala", selection: $sort) {
                ForEach(layout.sorts) { Text($0.label).tag($0) }
            }
            Picker("Görünüş", selection: $tableMode) {
                Label("Kartlar", systemImage: "list.bullet.rectangle").tag(false)
                Label("Tablo", systemImage: "tablecells").tag(true)
            }
        } label: { Image(systemName: "arrow.up.arrow.down") }
        .accessibilityLabel("Sıralama ve görünüş")
    }

    /// Etkin süzgeçler: başlığın altında kaldırılabilir haplar.
    var activeFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.s) {
                if let status { chip(status + "  ✕", selected: true) { self.status = nil } }
                ForEach(tagFilter.keys.sorted(), id: \.self) { col in
                    let vals = (tagFilter[col] ?? []).sorted().joined(separator: ", ")
                    chip("\(col): \(vals)  ✕", selected: true) { tagFilter[col] = nil }
                }
            }
            .padding(.horizontal, Theme.edge)
        }
    }

    // MARK: Adlı görünümler (telefon)

    func viewTabs(_ views: [NamedView]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.s) {
                ForEach(views) { v in
                    let on = v.id == activeView?.id
                    Button {
                        viewID = v.id
                        UserDefaults.standard.set(v.id, forKey: "defter.gorunum.\(key)")
                    } label: {
                        Label(v.name, systemImage: v.layout.symbol)
                            .font(Theme.ui.weight(on ? .semibold : .regular))
                            .foregroundStyle(on ? Theme.ink : Theme.inkSecondary)
                            .padding(.vertical, 6)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(on ? Theme.ink : Color.clear).frame(height: 2).offset(y: 4)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.edge)
            .padding(.bottom, 4)
        }
        .onAppear { if viewID == nil { viewID = UserDefaults.standard.string(forKey: "defter.gorunum.\(key)") } }
    }

    /// Pano telefonda: her grup bir kart, başında grubun renkli çipi ve sayısı.
    @ViewBuilder func boardRows(_ groups: [NamedViewEngine.Group], engine: NamedViewEngine, field: String) -> some View {
        let schemaField = engine.field(field)
        ForEach(groups) { g in
            HStack(spacing: Theme.Space.s) {
                if let v = g.value, let c = schemaField?.color(of: v) { OptionChip(text: g.title, color: c) }
                else { Text(g.title).font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink) }
                Text("\(g.items.count)").font(Theme.meta).foregroundStyle(Theme.inkFaint)
            }
            .listRowInsets(EdgeInsets(top: Theme.Space.l, leading: Theme.edge + 2, bottom: Theme.Space.s, trailing: Theme.edge))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            ForEach(Array(g.items.enumerated()), id: \.element.id) { i, item in
                rowLink(item)
                    .listRowInsets(EdgeInsets(top: Theme.Space.s + 2, leading: Theme.edge + Theme.cardPad,
                                              bottom: Theme.Space.s + 2, trailing: Theme.edge + Theme.cardPad))
                    .listRowBackground(CardRowBackground(first: i == 0, last: i == g.items.count - 1))
                    .listRowSeparator(.hidden)
            }
        }
    }

    /// Zaman çizelgesi telefonda: aylara göre, her kaydın yanında tarih aralığı.
    @ViewBuilder func timelineRows(_ t: (bars: [NamedViewEngine.Bar], undated: Int)) -> some View {
        let sorted = t.bars.sorted { $0.start < $1.start }
        let months = Dictionary(grouping: sorted) { DefterFormat.monthTitle($0.start) }
        let order = sorted.map { DefterFormat.monthTitle($0.start) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        ForEach(order, id: \.self) { m in
            let bars = months[m] ?? []
            Text(m).font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                .listRowInsets(EdgeInsets(top: Theme.Space.l, leading: Theme.edge + 2, bottom: Theme.Space.s, trailing: Theme.edge))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            ForEach(Array(bars.enumerated()), id: \.element.id) { i, b in
                VStack(alignment: .leading, spacing: 4) {
                    Text(DefterFormat.dateRange(b.start, b.end)).font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                    rowLink(b.item)
                }
                .listRowInsets(EdgeInsets(top: Theme.Space.s + 2, leading: Theme.edge + Theme.cardPad,
                                          bottom: Theme.Space.s + 2, trailing: Theme.edge + Theme.cardPad))
                .listRowBackground(CardRowBackground(first: i == 0, last: i == bars.count - 1))
                .listRowSeparator(.hidden)
            }
        }
        if t.undated > 0 {
            Text("\(t.undated) kayıt tarihsiz").font(Theme.meta).foregroundStyle(Theme.inkFaint)
                .listRowInsets(EdgeInsets(top: Theme.Space.m, leading: Theme.edge + 2, bottom: 0, trailing: Theme.edge))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }

    var facetRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.s) {
                if !facets.isEmpty, response?.views.isEmpty ?? true {
                    chip("Tümü", selected: status == nil) { status = nil }
                    ForEach(facets, id: \.self) { f in
                        chip(f, selected: status == f) { status = (status == f ? nil : f) }
                    }
                }
                if let layout, let response {
                    ForEach(layout.tags, id: \.self) { col in tagMenu(layout, col, response.items) }
                }
            }
            .padding(.horizontal, Theme.edge)
        }
    }

    /// Notion'daki "Platformlar içerir" süzgeci: birden çok değer seçilebilir, herhangi biri yeter.
    func tagMenu(_ layout: CollectionLayout, _ col: String, _ items: [NoteItem]) -> some View {
        let chosen = tagFilter[col] ?? []
        let label = chosen.isEmpty ? col : (chosen.count == 1 ? chosen.first! : "\(col) · \(chosen.count)")
        return Menu {
            if !chosen.isEmpty {
                Button("Filtreyi kaldır", systemImage: "xmark") { tagFilter[col] = nil }
            }
            ForEach(layout.values(of: col, in: items), id: \.self) { v in
                Button {
                    var s = chosen
                    if s.contains(v) { s.remove(v) } else { s.insert(v) }
                    tagFilter[col] = s.isEmpty ? nil : s
                } label: {
                    if chosen.contains(v) { Label(v, systemImage: "checkmark") } else { Text(v) }
                }
            }
        } label: {
            Pill(text: label, selected: !chosen.isEmpty, symbol: "chevron.down")
        }
        #if os(iOS)
        .menuActionDismissBehavior(.disabled)
        #endif
        .accessibilityLabel("\(col) filtresi")
    }

    func chip(_ text: String, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Pill(text: text, selected: selected) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct CollectionRow: View {
    var item: NoteItem
    var layout: CollectionLayout? = nil
    /// Koleksiyonun Notion tonu: sayfa simgesinin zemini.
    var color: String? = nil
    /// Seçenek renkleri olan sütunlar (şema): durum ve etiketler kendi renginde.
    var chips: [String: NotionChipColumn] = [:]

    var body: some View {
        if let layout { tableRow(layout) } else { plainRow }
    }

    /// Sayfa satırı (Notion'daki gibi): sayfa simgesi + ad.
    var plainRow: some View {
        HStack(alignment: .center, spacing: Theme.Space.m) {
            PageIcon(emoji: item.emoji, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayTitle).font(Theme.noteTitle).foregroundStyle(Theme.ink).lineLimit(2)
                if let s = item.subtitle ?? item.snippet, !s.isEmpty {
                    Text(s).font(Theme.meta).foregroundStyle(Theme.inkSecondary).lineLimit(2)
                }
                if let n = item.pdfCount, n > 0 {
                    Label("\(n) PDF", systemImage: "doc.richtext")
                        .font(Theme.meta).foregroundStyle(Theme.inkSecondary).labelStyle(.titleAndIcon)
                }
            }
        }
    }

    /// Etiket değerleri, sütunun seçenek rengi varsa onunla.
    func coloredTags(_ l: CollectionLayout) -> [(String, NotionColorName?)] {
        l.tags.flatMap { col in
            (item.fields[col] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.map { v in (v, chips[col].map { $0.color(v) }) }
        }
    }

    /// Notion satırı gibi: başlık, kısa alanlar, durum + etiketler, sağda puan.
    func tableRow(_ l: CollectionLayout) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(item.title).font(Theme.noteTitle).foregroundStyle(Theme.ink).lineLimit(2)
                let meta = l.metaLine(item.fields)
                if !meta.isEmpty { Text(meta).font(Theme.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1) }
                let tags = l.tagValues(item.fields)
                let st = l.status.flatMap { item.fields[$0] }
                if st != nil || !tags.isEmpty {
                    FlowLayout(spacing: Theme.Space.xs) {
                        if let st {
                            if let c = l.status.flatMap({ chips[$0] }) { OptionChip(text: st, color: c.color(st)) }
                            else { StatusChip(text: st) }
                        }
                        ForEach(Array(coloredTags(l).prefix(6).enumerated()), id: \.offset) { _, t in
                            if let c = t.1 { OptionChip(text: t.0, color: c) } else { Chip(text: t.0) }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if let r = l.ratingValue(item.fields) { RatingBadge(value: r) }
        }
    }
}

/// Durum çipi: bitmiş / sürüyor / bekliyor simgeyle ayrılır.
struct StatusChip: View {
    var text: String
    /// Durum renkle değil simgeyle söylenir (TASARIM §1); metin `ink`.
    var symbol: String {
        let f = CollectionLayout.fold(text)
        if f.hasPrefix("izlendi") || f.hasPrefix("okundu") || f.hasPrefix("bitti") { return "checkmark" }
        if f.hasPrefix("okunuyor") || f.hasPrefix("izleniyor") || f.contains("devam") { return "book" }
        return "clock"
    }
    var body: some View {
        Label(text, systemImage: symbol).labelStyle(.titleAndIcon).lineLimit(1)
            .font(Theme.caption)
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, Theme.Space.s + 2)
            .padding(.vertical, Theme.Space.xs + 1)
            .background(Capsule().fill(Theme.sunk))
    }
}

struct RatingBadge: View {
    var value: Double
    var body: some View {
        let t = value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
        HStack(spacing: 2) {
            Image(systemName: "star.fill").font(Theme.f(.caption2))
            Text(t).font(Theme.f(.callout).weight(.semibold).monospacedDigit())
        }
        .foregroundStyle(value >= 8 ? Theme.ink : Theme.inkSecondary)
        .accessibilityLabel("Puan \(t)")
    }
}

/// Tablo kaydının kartı: bütün alanlar bir bakışta; gövdesi olan kayıtta "Sayfayı aç".
struct RecordCard: View {
    var item: NoteItem
    var layout: CollectionLayout
    var onEdit: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    var openPage: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.title).font(Theme.noteHeading).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Theme.Space.m)
                        if let r = layout.ratingValue(item.fields) { RatingBadge(value: r).font(Theme.f(.title3)) }
                    }
                    let meta = layout.metaLine(item.fields)
                    if !meta.isEmpty { Text(meta).font(Theme.ui).foregroundStyle(Theme.inkSecondary) }
                    if let st = layout.status.flatMap({ item.fields[$0] }) { StatusChip(text: st) }
                    ForEach(layout.tags, id: \.self) { col in
                        let vals = (item.fields[col] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        if !vals.isEmpty { ChipsField(label: col, values: vals) }
                    }
                    // Satırda gösterilmeyen uzun alanlar (Kaynak, Tarihler…)
                    let shown = Set([layout.title, layout.rating, layout.status].compactMap { $0 } + layout.tags + layout.meta)
                    ForEach(item.fields.ordered(by: layout.columns, excluding: shown), id: \.key) { f in
                        FieldRow(label: f.key) { Text(f.value).journalText().fixedSize(horizontal: false, vertical: true) }
                    }
                    if item.hasBody {
                        Button { openPage() } label: { Label("Sayfayı aç", systemImage: "doc.text") }
                            .buttonStyle(.bordered)
                    }
                }
                .cardPadded()
                .padding(Theme.edge)
            }
            .sheetBackground()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } }
                if let onEdit {
                    ToolbarItem(placement: .primaryAction) { Button("Düzenle") { onEdit() } }
                }
                if let onDelete {
                    ToolbarItem(placement: .primaryAction) {
                        Button(role: .destructive) { onDelete() } label: { Image(systemName: "trash") }
                            .accessibilityLabel("Kaydı sil")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
        .sheetChrome()
    }
}

/// Notion'un tablo görünümü: bütün sütunlar, yatay kaydırılır; satıra dokununca not açılır.
struct CollectionTable: View {
    var layout: CollectionLayout
    var items: [NoteItem]
    var menu: ((NoteItem) -> AnyView)? = nil
    var onOpen: (NoteItem) -> Void
    /// Sütunlar yazı boyuyla birlikte genişler (Dynamic Type).
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    /// Telefonda ilk ekrana sığanlar en önemlileri olsun: başlık, puan, durum; kalanı kaydırınca.
    var columns: [String] {
        let head = [layout.title, layout.rating, layout.status].compactMap { $0 }
        return head + layout.columns.filter { !head.contains($0) }
    }

    func width(_ c: String) -> CGFloat {
        let base: CGFloat
        if c == layout.title { base = 180 }
        else if c == layout.rating || c == layout.yearColumn { base = 64 }
        else if c == layout.status { base = 110 }
        else if layout.tags.contains(c) { base = 200 }
        else { base = 150 }
        return base * scale
    }

    var body: some View {
        ScrollView(.vertical) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    row(columns.map { ($0, Text($0).font(Theme.caption).foregroundStyle(Theme.inkSecondary)) })
                        .padding(.vertical, Theme.Space.s + 2)
                    Divider().overlay(Theme.rule)
                    ForEach(items) { item in
                        Button { onOpen(item) } label: {
                            row(columns.map { c in (c, cell(c, item)) })
                                .padding(.vertical, Theme.Space.s)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu { if let menu { menu(item) } }
                        if item.id != items.last?.id { Divider().overlay(Theme.rule) }
                    }
                }
                .padding(.horizontal, Theme.cardPad)
                .card()
                .padding(.horizontal, Theme.edge)
                .padding(.bottom, Theme.Space.l)
            }
        }
    }

    func row(_ cells: [(String, Text)]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, c in
                c.1.lineLimit(2).frame(width: width(c.0), alignment: .leading)
            }
        }
    }

    func cell(_ c: String, _ item: NoteItem) -> Text {
        if c == layout.title { return Text(item.title).font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink) }
        let v = item.fields[c] ?? ""
        if c == layout.rating, !v.isEmpty { return Text("★ \(v)").font(Theme.ui.monospacedDigit()).foregroundStyle(Theme.ink) }
        return Text(v).font(Theme.meta).foregroundStyle(c == layout.status ? Theme.ink : Theme.inkSecondary)
    }
}

// MARK: - Not sayfası

struct NoteScreen: View {
    @Environment(AppModel.self) private var model
    var ref: String
    @State private var note: Note?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionGap) {
                if let note {
                    header(note)
                    fields(note)
                    if !note.pdfs.isEmpty { CoursePdfList(pdfs: note.pdfs) }
                    if !note.bodyMd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        MarkdownView(source: note.bodyMd).cardPadded()
                    } else if note.fields.isEmpty {
                        Text("Bu notun gövdesi yok.").font(Theme.ui).foregroundStyle(Theme.free)
                    }
                } else if let error {
                    NoticeView(title: "Not açılamadı", message: error, isError: true)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, Theme.edge)
            .padding(.bottom, Theme.Space.l)
            .readableWidth()
        }
        .screenBackground()
        .pageBar(note?.displayTitle ?? "")
        .askContext(.note(ref, title: note?.title ?? "Not"))
        .task {
            guard note == nil, let api = model.api else { return }
            do { note = try await api.note(ref: ref) }
            catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        }
    }

    /// Sayfa başı: (kapak) · konum yolu → simge + ad.
    @ViewBuilder func header(_ n: Note) -> some View {
        let path = n.parentPath.isEmpty ? [collectionLabel(n.collection)].compactMap { $0 } : n.parentPath
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if let cover = n.cover { CoverBanner(id: cover) }
            PageHeader(eyebrow: path.joined(separator: " › "),
                       title: [n.emoji, n.displayTitle].compactMap { $0 }.joined(separator: " "))
                .textSelection(.enabled)
        }
    }

    @ViewBuilder func fields(_ n: Note) -> some View {
        let cols = model.columnsByCollection[n.collection] ?? []
        let pairs = n.fields.ordered(by: cols, excluding: Set([cols.first].compactMap { $0 }))
        if !pairs.isEmpty {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Theme.Space.l, verticalSpacing: Theme.Space.s) {
                ForEach(pairs, id: \.key) { p in
                    GridRow {
                        Text(p.key).font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                            .gridColumnAlignment(.leading)
                        Text(p.value).font(Theme.ui).foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            }
            .cardPadded()
        }
    }

    func collectionLabel(_ key: String) -> String? {
        guard let h = model.home else { return nil }
        return (h.collections + h.links + h.archive).first { $0.key == key }?.label
    }
}

// MARK: - Markdown gövde

/// Not ve günlük gövdesi. Bloklar `MarkdownBlocks`'tan; satır içi biçim `AttributedString`.
/// Her zaman bir kartın içinde durur.
struct MarkdownView: View {
    var source: String
    /// İkarus'un cevabı: makine sözü → SF (TASARIM §2).
    var machine = false

    private var bodyFont: Font { machine ? Theme.ui : Theme.journal }
    private var headFont: Font { machine ? Theme.f(.title3).weight(.semibold) : Theme.mdH3 }

    /// İkarus'un cevabında (21 Kas, Osman: "Notion'unki tatlı, bizimki sert"): yalnız kalın satır
    /// başlık olur, kod yazısı düz metne döner, bloklar arası nefes artar.
    private var blocks: [MDBlock] {
        let parsed = MarkdownBlocks.parse(source)
        guard machine else { return parsed }
        func plain(_ t: String) -> String { t.replacingOccurrences(of: "`", with: "") }
        return parsed.map { b in
            switch b {
            case .paragraph(let t):
                let x = plain(t).trimmingCharacters(in: .whitespaces)
                if x.hasPrefix("**"), x.hasSuffix("**"), x.count > 4, x.count < 70,
                   !x.dropFirst(2).dropLast(2).contains("**") {
                    return .heading(level: 3, text: String(x.dropFirst(2).dropLast(2)))
                }
                return .paragraph(plain(t))
            case .listItem(let i, let m, let t, let c):
                return .listItem(indent: i, marker: m, text: plain(t), checked: c)
            case .heading(let l, let t):
                return .heading(level: l, text: plain(t))
            default:
                return b
            }
        }
    }

    var body: some View {
        let groups = Self.group(blocks)
        VStack(alignment: .leading, spacing: machine ? Theme.Space.l : Theme.Space.m) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                if g.count > 1 || (g.first.map(Self.isList) ?? false) {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        ForEach(Array(g.enumerated()), id: \.offset) { _, b in block(b) }
                    }
                } else if let b = g.first {
                    block(b)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func isList(_ b: MDBlock) -> Bool { if case .listItem = b { true } else { false } }

    /// Ardışık liste maddeleri tek grupta (daha sık aralık).
    static func group(_ blocks: [MDBlock]) -> [[MDBlock]] {
        var out: [[MDBlock]] = []
        for b in blocks {
            if isList(b), let last = out.last?.last, isList(last) { out[out.count - 1].append(b) }
            else { out.append([b]) }
        }
        return out
    }

    static func inline(_ s: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
    }

    @ViewBuilder func block(_ b: MDBlock) -> some View {
        switch b {
        case .heading(let level, let text):
            Text(Self.inline(text))
                .font(machine ? headFont : level == 1 ? Theme.mdH1 : level == 2 ? Theme.mdH2 : Theme.mdH3)
                .foregroundStyle(Theme.ink)
                .padding(.top, machine ? Theme.Space.xs : level <= 2 ? Theme.Space.s : 0)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(Self.inline(text)).font(bodyFont).lineSpacing(Theme.journalLineSpacing).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        case .listItem(let indent, let marker, let text, let checked):
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Group {
                    if let checked {
                        Image(systemName: checked ? "checkmark.square" : "square")
                    } else {
                        Text(marker ?? (indent == 0 ? "•" : "◦"))
                    }
                }
                .font(bodyFont)
                .foregroundStyle(Theme.inkSecondary)
                .frame(minWidth: 16, alignment: .trailing)
                Text(Self.inline(text)).font(bodyFont).lineSpacing(Theme.journalLineSpacing).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    .strikethrough(checked == true, color: Theme.inkSecondary)
            }
            .padding(.leading, CGFloat(min(indent, 4)) * Theme.Space.l)
        case .quote(let text):
            HStack(alignment: .top, spacing: Theme.Space.m) {
                Rectangle().fill(Theme.inkFaint).frame(width: 2)
                Text(Self.inline(text)).font(bodyFont).italic()
                    .lineSpacing(Theme.journalLineSpacing)
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .table(let header, let rows):
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Theme.Space.l, verticalSpacing: Theme.Space.s) {
                    if let header {
                        GridRow { ForEach(Array(header.enumerated()), id: \.offset) { _, c in
                            Text(Self.inline(c)).font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                        } }
                        Rectangle().fill(Theme.rule).frame(height: Theme.hairline).gridCellUnsizedAxes(.horizontal)
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                        GridRow { ForEach(Array(r.enumerated()), id: \.offset) { _, c in
                            Text(Self.inline(c)).font(Theme.ui).foregroundStyle(Theme.ink)
                        } }
                    }
                }
                .padding(.vertical, Theme.Space.xs)
            }
        case .code(let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text).font(Theme.code).foregroundStyle(Theme.ink)
                    .padding(Theme.Space.m)
            }
            .background(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous).fill(Theme.sunk))
        case .rule:
            Rectangle().fill(Theme.rule).frame(height: Theme.hairline)
        }
    }
}

extension View {
    /// Notion'un üst çubuğu gibi: arama sürekli bir çubuk değil, üstte küçük bir düğme (iOS 26+).
    @ViewBuilder func compactSearch() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) { self.searchToolbarBehavior(.minimize) } else { self }
        #else
        self
        #endif
    }
}
