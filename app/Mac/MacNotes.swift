import SwiftUI

/// Notlar çalışma alanı. Koleksiyonlar kenar çubuğunda durur; burada genel bakış ya da seçili
/// koleksiyon vardır. Not hiçbir zaman ayrı sayfaya itilmez: listenin yanında okuma bölmesinde açılır.
struct MacNotesView: View {
    @Environment(MacNav.self) private var nav

    var body: some View {
        if let key = nav.collection {
            MacCollectionView(key: key).id(key)
        } else if let ref = nav.noteRef {
            // Koleksiyonu henüz bilinmeyen not (arama, İkarus kaynağı): yüklenince listesi de açılır.
            MacNoteReader(ref: ref).id(ref)
                .frame(maxWidth: Theme.contentMaxWidth)
                .padding(.horizontal, Theme.edge)
        } else {
            MacNotesHome()
        }
    }
}

// MARK: - Genel bakış

struct MacNotesHome: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionGap) {
                if let home = model.home {
                    if !home.continue.isEmpty {
                        PageSection("Devam et") {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: Theme.Space.m)], alignment: .leading, spacing: Theme.Space.m) {
                                ForEach(home.continue) { item in continueCard(item, home) }
                            }
                        }
                    }
                    PageSection("Notlarım") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: Theme.Space.m)], alignment: .leading, spacing: Theme.Space.m) {
                            ForEach(home.collections + home.links + home.archive) { c in
                                Button { nav.openCollection(c.key) } label: { CollectionTile(card: c) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    if let d = home.mirrorExported {
                        Text("Notion aynası: \(d.formatted(date: .abbreviated, time: .shortened))")
                            .font(Theme.meta).foregroundStyle(Theme.free)
                    }
                } else if let err = model.homeError {
                    NoticeView(title: "Notlar yüklenemedi", message: err, isError: true, actionTitle: "Ayarlar") { model.showSettings = true }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, Theme.Space.xxl)
                }
            }
            .padding(.horizontal, Theme.edge)
            .padding(.top, 2)
            .padding(.bottom, Theme.Space.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { if model.home == nil { await model.loadHome() } }
    }

    func continueCard(_ item: ContinueItem, _ home: HomeResponse) -> some View {
        let card = (home.collections + home.links + home.archive).first { $0.key == item.collection }
        return Button {
            if let ref = item.ref { nav.openNote(ref, collection: item.collection) }
            else { nav.openCollection(item.collection ?? "kitaplar") }
        } label: {
            HStack(spacing: Theme.Space.m) {
                PageIcon(emoji: item.emoji ?? card?.emoji, symbol: card?.icon ?? "bookmark", color: card?.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(NoteIcon.strip(item.title, item.emoji)).font(Theme.noteTitle).foregroundStyle(Theme.ink).lineLimit(2)
                    if let l = card?.label { Text(l).metaText() }
                }
                Spacer(minLength: 0)
            }
            .cardPadded()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Koleksiyon

/// Tablo koleksiyonu (Kitaplar, Filmler): bütün sütunlarıyla sıralanabilir tablo + yanda kayıt bölmesi.
/// Sayfa koleksiyonu (Ders Notları, Kişisel): solda sayfa listesi + yanda okuma bölmesi.
struct MacCollectionView: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    var key: String

    @State private var response: CollectionResponse?
    @State private var error: String?
    @State private var status: String?
    @State private var filter = ""
    @State private var sortColumn: String?
    @State private var ascending = true
    @State private var tagFilter: [String: Set<String>] = [:]
    @State private var editing: ItemEditTarget?
    @State private var toDelete: NoteItem?
    @State private var mode: CollectionViewMode = .table
    /// Adlı görünümü olan koleksiyonda seçili sekme (şema dosyasının görünümü ya da genel kip).
    @State private var selection: MacViewSelection?
    /// Geliştirme argümanıyla seçilen görünüm Osman'ın ayarına yazılmaz (yalnız o açılış).
    @State private var persistView = true
    /// Açık kayıt yandan değil tam sayfa (⌘↩).
    @State private var fullPage = false

    var editable: Bool { response?.editable ?? false }

    var layout: CollectionLayout? {
        guard let r = response, r.kind == .table, !r.columns.isEmpty else { return nil }
        return CollectionLayout(columns: r.columns)
    }

    /// Adlı görünümler varsa etkin olan (seçim yoksa ilki); genel kip seçiliyse nil.
    var namedView: NamedView? {
        guard let r = response, !r.views.isEmpty else { return nil }
        switch selection {
        case .generic?: return nil
        case .named(let id)?: return r.views.first { $0.id == id } ?? r.views.first
        case nil: return r.views.first
        }
    }

    var engine: NamedViewEngine? {
        guard let r = response, let l = layout, let t = l.title else { return nil }
        return NamedViewEngine(schema: r.schema, titleLabel: t)
    }

    var genericMode: CollectionViewMode {
        if response?.views.isEmpty == false {
            if case .generic(let m)? = selection { return m }
            return .table
        }
        return mode
    }

    var tabSelection: Binding<MacViewSelection> {
        Binding(get: { namedView.map { .named($0.id) } ?? .generic(genericMode) },
                set: { selection = $0; if persistView { $0.save(key) } })
    }

    var shown: [NoteItem] {
        guard let r = response else { return [] }
        var items = r.items
        if let v = namedView, let engine { items = engine.apply(v, to: items) }
        if let status, let col = layout?.status ?? Optional("Durum") { items = items.filter { $0.fields[col] == status } }
        if let layout { for (col, wanted) in tagFilter { items = layout.filter(items, column: col, anyOf: wanted) } }
        let q = filter.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            items = items.filter { i in
                TurkishText.contains(i.title, q) || i.fields.values.values.contains { TurkishText.contains($0, q) }
                    || TurkishText.contains(i.subtitle ?? "", q) || TurkishText.contains(i.snippet ?? "", q)
            }
        }
        if let layout, let sortColumn {
            items = MacTableSort.sorted(items, column: sortColumn, isTitle: sortColumn == layout.title, ascending: ascending)
        }
        return items
    }

    var body: some View {
        GeometryReader { g in
            // Kayıt yandan açılır (Notion "peek"); dar pencerede ya da ⌘↩ ile tam sayfa.
            let narrow = g.size.width < 900
            let full = nav.noteRef != nil && (fullPage || narrow)
            let peekW = min(600, max(400, g.size.width * 0.45))
            HStack(alignment: .top, spacing: 0) {
                if !full {
                    database
                        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .clipped()
                }
                if let ref = nav.noteRef {
                    if !full { Rectangle().fill(Theme.rule).frame(width: Theme.hairline) }
                    reader(ref, expanded: full, canCollapse: !narrow)
                        .frame(width: full ? nil : peekW)
                        .frame(maxWidth: full ? .infinity : nil, maxHeight: .infinity)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .task {
            mode = MacViewModes.load(key)
            selection = MacViewSelection.load(key)
            #if DEBUG
            if let v = AppModel.arg("-macView").flatMap(CollectionViewMode.init(rawValue:)) {
                mode = v; selection = .generic(v); persistView = false
            }
            if let n = AppModel.arg("-macViewName") { selection = .named(n); persistView = false }
            #endif
            await load()
        }
        .onChange(of: mode) { _, m in if persistView { MacViewModes.save(m, key) } }
        .onChange(of: selection) { sortColumn = nil; ascending = true }
        .onChange(of: model.collectionsVersion) { Task { await load() } }
        .sheet(item: $editing) { t in
            CollectionItemEditor(key: key, label: response?.label ?? key, schema: response?.schema ?? [], ref: t.ref)
        }
        .confirmationDialog("\(toDelete?.title ?? "") silinsin mi?", isPresented: Binding(
            get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible) {
            Button("Kaydı sil", role: .destructive) {
                if let item = toDelete {
                    if nav.noteRef == item.ref { nav.closeNote() }
                    Task { await model.deleteItem(key, item) }
                }
                toDelete = nil
            }
            Button("Vazgeç", role: .cancel) { toDelete = nil }
        } message: {
            Text("Vault'taki dosyası da silinir. Hemen \"Geri al\" diyebilirsin; sonra git geçmişinden döner.")
        }
    }

    func load() async {
        guard let api = model.api else { error = APIError.notConfigured.localizedDescription; return }
        do {
            let r = try await api.collection(key, q: nil, status: nil)
            response = r
            model.columnsByCollection[key] = r.columns
            error = nil
            #if DEBUG
            // Ekran görüntüsü: başlığıyla bir not aç (`-macEditPage` ile düzenleme kipinde).
            if let t = AppModel.arg("-macOpenTitle"), nav.noteRef == nil, let it = r.items.first(where: { $0.title == t }) {
                if AppModel.arg("-macEditPage") != nil { MacPageRequests.pendingEdit = it.ref }
                nav.openNote(it.ref, collection: key)
            }
            #endif
            if AppModel.arg("-macNote") != nil, nav.noteRef == nil, let first = r.items.first(where: { $0.hasBody }) ?? r.items.first {
                nav.openNote(first.ref, collection: key)
            }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: Veritabanı sayfası

    /// Notion veritabanı sayfası: emoji + büyük başlık (+ açıklama, kapak) → görünüm sekmeleri
    /// ve süzgeçler → kartsız tablo / sayfa listesi. İçerik ortalı.
    @ViewBuilder var database: some View {
        VStack(spacing: 0) {
            // Notion gibi: kapak içerik sütununda değil, pencerenin bir kenarından öbürüne.
            if let cover = response?.cover { NotionCoverBleed(id: cover) }
            databaseColumn
        }
    }

    @ViewBuilder var databaseColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let response {
                NotionDatabaseHeader(cover: nil, emoji: response.emoji,
                                     title: response.label, intro: response.intro,
                                     overCover: response.cover != nil)
                    .padding(.bottom, Theme.Space.l)
                controls(response)
                Rectangle().fill(Theme.rule).frame(height: Theme.hairline)
                Group {
                    if let layout { view(layout, response) }
                    else if key == "yer-imleri" {
                        MacBookmarksView(key: key, items: shown, actions: { AnyView(itemMenu($0)) })
                    } else if key == "ders", filter.isEmpty {
                        MacCourseGrid(key: key, items: shown, actions: { AnyView(itemMenu($0)) })
                    } else {
                        NotionPageList(key: key, items: shown,
                                       onNew: response.pages ? { Task { await MacPageActions.newPage(in: key, model: model, nav: nav) } } : nil,
                                       actions: { AnyView(itemMenu($0)) })
                    }
                }
                .padding(.top, Theme.Space.xs)
            } else if let error {
                NoticeView(title: "Yüklenemedi", message: error, isError: true)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, Theme.edge + Theme.Space.m)
        .padding(.top, Theme.Space.s)
        .frame(maxWidth: NotionMetrics.databaseWidth, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    /// Sekmeler solda; süzgeç, arama ve "Yeni" sağda (Notion'un görünüm çubuğu).
    func controls(_ r: CollectionResponse) -> some View {
        HStack(spacing: Theme.Space.s) {
            if layout != nil {
                if r.views.isEmpty { NotionViewTabs(mode: $mode).fixedSize() }
                else { NotionNamedTabs(views: r.views, selection: tabSelection).fixedSize() }
            }
            Spacer(minLength: Theme.Space.s)
            // Yan panel açıkken yer daralır: süzgeçler tek menüde toplanır, sekmeler sıkışmaz.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.s) {
                    if namedView == nil { statusMenu(r) }
                    if let layout { ForEach(layout.tags, id: \.self) { col in tagMenu(layout, col, r.items) } }
                    searchField(width: 150)
                    newButton(r)
                }
                HStack(spacing: Theme.Space.s) {
                    compactFilterMenu(r)
                    searchField(width: 110)
                    newButton(r)
                }
                HStack(spacing: Theme.Space.s) { compactFilterMenu(r); newButton(r) }
            }
        }
        .frame(height: 36)
        .padding(.bottom, 2)
    }

    @ViewBuilder func statusMenu(_ r: CollectionResponse) -> some View {
        let facets = r.statusFacet
        if !facets.isEmpty {
            Menu { statusItems(facets) } label: {
                MacPill(text: status ?? "Durum", selected: status != nil, symbol: "chevron.down")
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Durum filtresi")
        }
    }

    @ViewBuilder func statusItems(_ facets: [String]) -> some View {
        Button { status = nil } label: { if status == nil { Label("Tümü", systemImage: "checkmark") } else { Text("Tümü") } }
        ForEach(facets, id: \.self) { f in
            Button { status = (status == f ? nil : f) } label: {
                if status == f { Label(f, systemImage: "checkmark") } else { Text(f) }
            }
        }
    }

    /// Dar alanda bütün süzgeçler tek menüde (Durum ve etiket sütunları alt menü olarak).
    @ViewBuilder func compactFilterMenu(_ r: CollectionResponse) -> some View {
        let facets = r.statusFacet
        let tags = layout?.tags ?? []
        if !facets.isEmpty || !tags.isEmpty {
            let active = status != nil || tagFilter.values.contains { !$0.isEmpty }
            Menu {
                if !facets.isEmpty { Menu("Durum") { statusItems(facets) } }
                if let layout {
                    ForEach(tags, id: \.self) { col in
                        let chosen = tagFilter[col] ?? []
                        Menu(col) {
                            if !chosen.isEmpty { Button("Filtreyi kaldır", systemImage: "xmark") { tagFilter[col] = nil } }
                            ForEach(layout.values(of: col, in: r.items), id: \.self) { v in
                                Button {
                                    var s = chosen
                                    if s.contains(v) { s.remove(v) } else { s.insert(v) }
                                    tagFilter[col] = s.isEmpty ? nil : s
                                } label: { if chosen.contains(v) { Label(v, systemImage: "checkmark") } else { Text(v) } }
                            }
                        }
                    }
                }
            } label: {
                MacPill(text: "Filtre", selected: active, symbol: "line.3.horizontal.decrease")
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Filtre")
        }
    }

    func searchField(width: CGFloat) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(Theme.f(.caption)).foregroundStyle(Theme.inkFaint)
            TextField("Ara", text: $filter).textFieldStyle(.plain).font(Theme.ui).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, Theme.Space.s)
        .frame(width: width, height: 28)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.sunk.opacity(0.6)))
    }

    @ViewBuilder func newButton(_ r: CollectionResponse) -> some View {
        if editable {
            Button("Yeni") { editing = ItemEditTarget(ref: nil) }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .help("Yeni kayıt")
        } else if r.pages {
            Button("Yeni") { Task { await MacPageActions.newPage(in: key, model: model, nav: nav) } }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .help("Bu koleksiyonda yeni sayfa")
        }
    }

    @ViewBuilder func itemMenu(_ item: NoteItem) -> some View {
        if editable { itemActions(item) }
        else if response?.pages == true || PageLinks.pageCollections.contains(key) { pageMenu(item) }
    }

    /// Tablonun (AppKit) sağ tık menüsü: `itemMenu` ile aynı eylemler, düz tarif olarak.
    func tableMenu(_ item: NoteItem) -> [TableMenuItem] {
        if editable {
            return [TableMenuItem(title: "Düzenle", symbol: "pencil") { editing = ItemEditTarget(ref: item.ref) },
                    TableMenuItem(title: "Sil", symbol: "trash", destructive: true) { toDelete = item }]
        }
        guard response?.pages == true || PageLinks.pageCollections.contains(key) else { return [] }
        var out = [TableMenuItem(title: "Aç", symbol: "doc.text") { nav.openNote(item.ref, collection: key) },
                   TableMenuItem(title: "Yeni sayfa", symbol: "square.and.pencil") {
                       Task { await MacPageActions.newPage(in: key, model: model, nav: nav) } }]
        if key != "ders" {
            out.append(.divider)
            out.append(TableMenuItem(title: "Taşı", symbol: "folder", children: MacPageActions.targets(except: key, nav: nav).map { t in
                TableMenuItem(title: t.label) { Task { await MacPageActions.move(item.ref, to: t.key, model: model, nav: nav) } }
            }))
        }
        if item.ref.hasPrefix(PageLinks.pagesKey + ":") {
            out.append(.divider)
            out.append(TableMenuItem(title: "Sil", symbol: "trash", destructive: true) {
                Task { await MacPageActions.delete(ref: item.ref, model: model, nav: nav) } })
        }
        return out
    }

    /// Sayfa koleksiyonunda not satırının sağ tık menüsü: aç, yeni sayfa, taşı, sil.
    @ViewBuilder func pageMenu(_ item: NoteItem) -> some View {
        Button { nav.openNote(item.ref, collection: key) } label: { Label("Aç", systemImage: "doc.text") }
        Button { Task { await MacPageActions.newPage(in: key, model: model, nav: nav) } } label: {
            Label("Yeni sayfa", systemImage: "square.and.pencil")
        }
        if key != "ders" {   // ders notu dosyası Okul-EEM'de durur; koleksiyonlar arası taşınmaz
        Divider()
        Menu {
            ForEach(MacPageActions.targets(except: key, nav: nav), id: \.key) { t in
                Button(t.label) { Task { await MacPageActions.move(item.ref, to: t.key, model: model, nav: nav) } }
            }
        } label: { Label("Taşı", systemImage: "folder") }
        }
        if item.ref.hasPrefix(PageLinks.pagesKey + ":") {
            Divider()
            Button(role: .destructive) { Task { await MacPageActions.delete(ref: item.ref, model: model, nav: nav) } } label: {
                Label("Sil", systemImage: "trash")
            }
        }
    }

    func pill(_ text: String, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { MacPill(text: text, selected: selected) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// "Platformlar içerir" süzgeci: birden çok değer seçilebilir, herhangi biri yeter.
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
            MacPill(text: label, selected: !chosen.isEmpty, symbol: "chevron.down")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(col) filtresi")
    }

    // MARK: Görünüm

    @ViewBuilder func view(_ l: CollectionLayout, _ r: CollectionResponse) -> some View {
        if let v = namedView, let engine { named(v, engine, l, r) } else { generic(l, r) }
    }

    /// Şema dosyasının adlı görünümü: kendi sütunlarıyla tablo, alana göre gruplu pano ya da
    /// zaman çizelgesi. Sayı, görünüm süzgecinden geçenlere göre.
    @ViewBuilder func named(_ v: NamedView, _ engine: NamedViewEngine, _ l: CollectionLayout, _ r: CollectionResponse) -> some View {
        switch v.layout {
        case .table:
            NotionTable(key: key, items: shown, totalCount: engine.filter(r.items, v.filter).count, layout: l, schema: r.schema,
                        editable: editable, sortColumn: $sortColumn, ascending: $ascending,
                        onNew: editable ? { editing = ItemEditTarget(ref: nil) } : nil,
                        menu: { tableMenu($0) }, columnOrder: engine.columns(v))
        case .board:
            NotionGroupBoard(key: key, groups: engine.groups(shown, by: v.groupBy ?? "", hideEmpty: v.hideEmptyGroups),
                             view: v, engine: engine, layout: l, schema: r.schema)
        case .timeline:
            let t = engine.bars(shown, v.timeline ?? NamedViewTimeline(start: ""))
            NotionTimeline(key: key, bars: t.bars, undated: t.undated)
        }
    }

    @ViewBuilder func generic(_ l: CollectionLayout, _ r: CollectionResponse) -> some View {
        switch genericMode {
        case .table:
            NotionTable(key: key, items: shown, totalCount: r.items.count, layout: l, schema: r.schema,
                        editable: editable, sortColumn: $sortColumn, ascending: $ascending,
                        onNew: editable ? { editing = ItemEditTarget(ref: nil) } : nil,
                        menu: { tableMenu($0) })
        case .board: MacBoardView(key: key, items: shown, layout: l, schema: r.schema, editable: editable)
        case .gallery: MacGalleryView(key: key, items: shown, layout: l)
        }
    }

    @ViewBuilder func itemActions(_ item: NoteItem) -> some View {
        Button { editing = ItemEditTarget(ref: item.ref) } label: { Label("Düzenle", systemImage: "pencil") }
        Button(role: .destructive) { toDelete = item } label: { Label("Sil", systemImage: "trash") }
    }

    func reader(_ ref: String, expanded: Bool, canCollapse: Bool) -> some View {
        let item = response?.items.first { $0.ref == ref }
        return MacNoteReader(ref: ref, item: item,
                             onEdit: editable ? { editing = ItemEditTarget(ref: ref) } : nil,
                             onDelete: editable && item != nil ? { toDelete = item } : nil,
                             closable: true,
                             layout: layout, schema: response?.schema ?? [],
                             expanded: expanded,
                             onToggleExpand: canCollapse ? { withAnimation(.snappy(duration: 0.2)) { fullPage.toggle() } } : nil)
            .id(ref)
    }
}

/// Süzgeç hapı, Mac ölçüsünde (32 pt): seçiliyken mürekkep dolgu, değilken kart yüzeyi.
struct MacPill: View {
    var text: String
    var selected = false
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            Text(text).lineLimit(1)
            if let symbol { Image(systemName: symbol).font(Theme.f(.caption2).weight(.semibold)) }
        }
        .font(Theme.button)
        .foregroundStyle(selected ? Theme.onInk : Theme.ink)
        .padding(.horizontal, Theme.Space.m)
        .frame(height: 30)
        .modifier(MacPillBack(selected: selected))
        .contentShape(Capsule())
    }
}

private struct MacPillBack: ViewModifier {
    let selected: Bool
    func body(content: Content) -> some View {
        if selected { content.background(Theme.ink, in: Capsule()) } else { content.cardSurface(Capsule()) }
    }
}

// MARK: - Okuma bölmesi

/// Not, listenin yanında: yol, başlık, alanlar, PDF'ler, gövde. PDF de aynı bölmede açılır.
struct MacNoteReader: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    var ref: String
    /// Listeden bilinen satır: not inene kadar başlık ve alanlar buradan gösterilir.
    var item: NoteItem? = nil
    var onEdit: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    var closable = true
    /// Tablo koleksiyonunun düzeni ve şeması (alan satırları için).
    var layout: CollectionLayout? = nil
    var schema: [FieldSchema] = []
    var expanded = false
    var onToggleExpand: (() -> Void)? = nil

    @State private var note: Note?
    @State private var error: String?
    /// Sayfa düzenleniyorsa düzenleyicisi.
    @State private var editor: PageEditor?
    @State private var confirmDelete = false
    /// Yeni açılan sayfa: başlığa odaklanır.
    @State private var focusNew = false

    var body: some View {
        if let pdf = nav.pdf {
            MacPdfPane(pdf: pdf)
        } else {
            VStack(spacing: 0) {
                // Üst şerit: yol solda; düzenle, sil, tam sayfa / yana al, kapat sağda.
                HStack(spacing: Theme.Space.m) {
                    Text(path).font(Theme.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                    pageActions
                    if let onEdit { Button("Düzenle", action: onEdit).buttonStyle(.inlineLink) }
                    if let onDelete {
                        Button(action: onDelete) { Image(systemName: "trash") }
                            .buttonStyle(.plain).foregroundStyle(Theme.free)
                            .help("Kaydı sil").accessibilityLabel("Kaydı sil")
                    }
                    if let onToggleExpand {
                        Button(action: onToggleExpand) {
                            Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        }
                        .buttonStyle(.plain).foregroundStyle(Theme.free)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help(expanded ? "Yana al (⌘↩)" : "Tam sayfa aç (⌘↩)")
                        .accessibilityLabel(expanded ? "Yana al" : "Tam sayfa aç")
                    }
                    if closable {
                        Button { nav.closeNote() } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).foregroundStyle(Theme.free)
                            .keyboardShortcut(.escape, modifiers: [])
                            .help("Kapat (Esc)").accessibilityLabel("Kapat")
                    }
                }
                .padding(.horizontal, Theme.Space.l)
                .frame(height: 40)
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.l) {
                        content
                    }
                    .frame(maxWidth: NotionMetrics.pageWidth, alignment: .leading)
                    .padding(.horizontal, Theme.Space.xl)
                    .padding(.top, Theme.Space.m)
                    .padding(.bottom, Theme.Space.xxl)
                    .frame(maxWidth: .infinity)
                }
            }
            .task(id: "\(ref)|\(model.collectionsVersion)") { await load() }
            .noteLinks()
            .confirmationDialog("“\(note?.displayTitle ?? "")” silinsin mi?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Sayfayı sil", role: .destructive) {
                    if let note { Task { await MacPageActions.delete(note, model: model, nav: nav) } }
                }
                Button("Vazgeç", role: .cancel) {}
            } message: {
                Text("Vault'taki dosyası da silinir. Hemen \"Geri al\" diyebilirsin; sonra git geçmişinden döner.")
            }
        }
    }

    /// Sayfa: Düzenle / Bitti ve sil. Notion aynasındaki not: Düzenle, yerine sayfa açar.
    @ViewBuilder var pageActions: some View {
        if let note, note.isPage {
            // Sayfa yerinde düzenlenir: ayrı Düzenle / Bitti kipi yok; yazdıkça kaydolur.
            if let editor { SaveStateLabel(state: editor.state) }
            Button { confirmDelete = true } label: { Image(systemName: "trash") }
                .buttonStyle(.plain).foregroundStyle(Theme.free)
                .help("Sayfayı sil").accessibilityLabel("Sayfayı sil")
        } else if let editor, editor.pendingMirror != nil {
            // Notion notu: yazmaya başlayınca sayfaya dönüşür; kaydı ondan sonra görünür.
            SaveStateLabel(state: editor.state)
        }
    }


    var path: String {
        if let n = note, !n.parentPath.isEmpty { return n.parentPath.joined(separator: " › ") }
        return nav.label(for: note?.collection ?? nav.collection ?? "") ?? "Not"
    }

    var title: String {
        if let n = note { return [n.emoji, n.displayTitle].compactMap { $0 }.joined(separator: " ") }
        if let i = item { return [i.emoji, i.displayTitle].compactMap { $0 }.joined(separator: " ") }
        return ""
    }

    @ViewBuilder var content: some View {
        if let editor {
            MacPageEditorView(editor: editor, startFocused: focusNew)
        } else {
            readContent
        }
        if let note, !note.backlinks.isEmpty { MacBacklinks(links: note.backlinks) }
    }

    @ViewBuilder var readContent: some View {
        if let cover = note?.cover { CoverBanner(id: cover) }
        if let e = note?.emoji ?? item?.emoji, !e.isEmpty {
            Text(e).font(.system(size: NotionMetrics.emojiSize)).accessibilityHidden(true)
        }
        if !plainTitle.isEmpty {
            Text(plainTitle).font(NotionMetrics.pageTitleFont).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        properties
        if let note {
            if !note.pdfs.isEmpty { pdfs(note.pdfs) }
            if !propertyColumns.isEmpty || !note.pdfs.isEmpty {
                Rectangle().fill(Theme.rule).frame(height: Theme.hairline)
            }
            if !note.bodyMd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MarkdownView(source: note.bodyMd)
            } else if propertyColumns.isEmpty, note.pdfs.isEmpty {
                Text("Bu notun gövdesi yok.").font(Theme.ui).foregroundStyle(Theme.free)
            }
        } else if let error {
            NoticeView(title: "Not açılamadı", message: error, isError: true)
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    var plainTitle: String { note?.displayTitle ?? item?.displayTitle ?? "" }

    /// Tablo kaydının alanları: koleksiyonun bütün sütunları (başlık hariç), boşlar "Boş".
    var propertyColumns: [String] {
        let cols = model.columnsByCollection[note?.collection ?? nav.collection ?? ""] ?? layout?.columns ?? []
        return Array(cols.dropFirst())
    }

    @ViewBuilder var properties: some View {
        let cols = propertyColumns
        if !cols.isEmpty {
            let l = layout ?? CollectionLayout(columns: [""] + cols)
            NotionPropertyRows(columns: cols, fields: note?.fields ?? item?.fields ?? NoteFields(),
                               layout: l, schema: schema, onEdit: onEdit)
                .padding(.horizontal, -6)
        }
    }

    func pdfs(_ list: [CoursePdf]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list) { pdf in
                Button { nav.pdf = pdf } label: { CoursePdfRow(pdf: pdf) }
                    .buttonStyle(NotionRowStyle())
            }
        }
        .padding(.horizontal, -Theme.cardPad)
    }

    func load() async {
        guard let api = model.api else { error = APIError.notConfigured.localizedDescription; return }
        do {
            let n = try await api.note(ref: ref)
            // Not sayfaya dönüştüyse okuma görünümü eski kimlikle açık kalır; düzenleyici korunur
            // (imleç yerinde, yazı kesilmez).
            if let editor, editor.convertedFrom == ref { note = n; error = nil; return }
            note = n
            error = nil
            // Sayfalar ve sayfa koleksiyonlarındaki Notion notları yerinde düzenlenir (Notion gibi):
            // nota tıklayıp yazmak yeter; Notion notu ilk kayıtta düzenlenebilir sayfaya dönüşür.
            let editableMirror = n.isMirror && PageLinks.pageCollections.contains(n.collection)
            if n.isPage || editableMirror || (n.isVaultNote && n.editable) {
                let same = editor.map { $0.ref == ref || $0.pendingMirror == ref } ?? false
                if !same { editor = PageEditor(note: n, model: model) } else { editor?.learnLinks(n) }
                if MacPageRequests.pendingEdit == ref { MacPageRequests.pendingEdit = nil; focusNew = true }
            }
            guard nav.noteRef == ref else { return }
            nav.noteTitle = n.displayTitle
            // Aramadan ya da İkarus kaynağından gelindiyse notun listesi de açılır.
            if nav.collection == nil, !n.collection.isEmpty { nav.collection = n.collection }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// Ders PDF'i okuma bölmesinde: indirir (önbellekte varsa oradan), PDFKit ile gösterir.
struct MacPdfPane: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    var pdf: CoursePdf
    @State private var url: URL?
    @State private var error: String?
    @State private var page = 1
    @State private var pageCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.s) {
                Button { nav.pdf = nil } label: { Label("Not", systemImage: "chevron.left").labelStyle(.titleAndIcon) }
                    .buttonStyle(.inlineLink)
                    .keyboardShortcut(.escape, modifiers: [])
                Text(pdf.title).font(Theme.sectionTitle).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: 0)
                if pageCount > 1 { Text("\(page) / \(pageCount)").font(Theme.meta).foregroundStyle(Theme.free) }
                if let url {
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                        .buttonStyle(.plain).foregroundStyle(Theme.free)
                        .help("Paylaş").accessibilityLabel("Paylaş")
                }
            }
            .frame(height: 28)
            Group {
                if let url {
                    PDFKitView(url: url, page: $page, pageCount: $pageCount)
                } else if let error {
                    NoticeView(title: "PDF açılamadı", message: error, isError: true, actionTitle: "Yeniden dene") { Task { await load() } }
                        .padding(Theme.cardPad)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    VStack(spacing: Theme.Space.m) {
                        ProgressView()
                        Text("İndiriliyor · \(pdf.sizeText)").font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .card()
            .padding(.bottom, Theme.Space.l)
        }
        .task(id: pdf.id) { await load() }
    }

    func load() async {
        error = nil
        guard let api = model.api else { error = APIError.notConfigured.localizedDescription; return }
        do { url = try await CoursePdfCache().file(for: pdf, api: api) }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }
}
