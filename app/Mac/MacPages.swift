import SwiftUI
import Observation

// Notion katmanı (Mac): sayfa düzenleme, [[bağlantı]] ve geri bağlantılar, tablo / pano / galeri.
// Sayfalar sunucuda `Koleksiyonlar/Sayfalar/` kayıtlarıdır (koleksiyon kuyruğu, anahtar `sayfalar`).

// MARK: - Sayfa düzenleyici

/// Açık sayfanın düzenleme durumu: yazdıkça (1,2 sn durunca) kaydeder; sunucudaki gövde bu arada
/// değiştiyse (Obsidian, başka cihaz) üzerine yazmaz, iki seçenek sunar.
@MainActor @Observable
final class PageEditor {
    /// Sayfanın kimliği. Notion notu düzenlenirken ilk kayda kadar boş; ilk kayıt sayfayı açar.
    private(set) var ref: String
    /// Henüz sayfaya dönüşmemiş Notion notu (ilk kayıtta `onceki` ile yerine sayfa açılır).
    private(set) var pendingMirror: String?
    /// Dönüşmüş notun eski kimliği: okuma görünümü bu kimlikle açık kalır, düzenleyici korunur.
    private(set) var convertedFrom: String?
    let collection: String
    /// Ders notu (vault dosyası): yalnız gövde, kendi koleksiyonu üzerinden yazılır.
    let vaultNote: Bool
    var titleLocked: Bool { vaultNote }
    private(set) var title: String
    private(set) var body: String
    private(set) var state: DocEditor.State = .clean
    private var baseHash: String
    private var savedTitle: String
    private var saveTask: Task<Void, Never>?
    @ObservationIgnored weak var model: AppModel?
    /// Sunucunun çözdüğü bağlantılar (etiket/hedef → ikarus://not/…): ⌘-tıkla açmak için.
    @ObservationIgnored private var links: [String: URL] = [:]
    let emoji: String?

    init(note: Note, model: AppModel) {
        vaultNote = note.isVaultNote
        ref = (note.isPage || note.isVaultNote) ? note.ref : ""
        pendingMirror = (note.isPage || note.isVaultNote) ? nil : note.ref
        collection = note.collection
        title = note.displayTitle
        savedTitle = note.displayTitle
        body = note.editableBody
        baseHash = note.bodyHash ?? PageLinks.bodyHash(note.editableBody)
        emoji = note.emoji
        self.model = model
        learnLinks(note)
    }

    private static let resolved = try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\((ikarus://not/[^)\s]+)\)"#)

    /// Okuma gövdesindeki `[etiket](ikarus://not/…)` bağlantılarından etiket → adres sözlüğü.
    func learnLinks(_ note: Note) {
        let ns = note.bodyMd as NSString
        for m in Self.resolved.matches(in: note.bodyMd, range: NSRange(location: 0, length: ns.length)) {
            if let u = URL(string: ns.substring(with: m.range(at: 2))) {
                links[TurkishText.fold(ns.substring(with: m.range(at: 1)))] = u
            }
        }
    }

    /// Düzenleyicide ⌘-tıklanan bağlantının adresi: URL ise kendisi, wiki ise çözülmüş hâli.
    func url(target: String, label: String) -> URL? {
        if target.contains("://") { return URL(string: target) }
        let last = String(target.split(separator: "/").last ?? Substring(target))
        return links[TurkishText.fold(label)] ?? links[TurkishText.fold(last)]
    }

    func edit(title new: String) { guard !titleLocked, new != title else { return }; title = new; schedule() }
    func edit(body new: String) { guard new != body else { return }; body = new; schedule() }

    private func schedule() {
        if case .conflict = state { return }          // çakışmada otomatik yazma yok
        state = .dirty
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            await self?.save(force: false)
        }
    }

    /// Bekleyen yazımı hemen gönderir (Bitti, sayfadan çıkış).
    func flush() async {
        saveTask?.cancel()
        if state == .dirty { await save(force: false) }
    }

    /// `force`: çakışmada "Benimki kalsın" — özet gönderilmez, sunucudaki gövdenin üzerine yazılır.
    func save(force: Bool) async {
        guard let api = model?.api else { state = .failed(APIError.notConfigured.localizedDescription); return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        state = .saving
        if let mirror = pendingMirror {
            // İlk kayıt: Notion notunun yerine düzenlenebilir sayfa (ayna notu listeden çekilir).
            do {
                let n = try await api.createItem(PageLinks.pagesKey, CollectionItemEdit(
                    title: t.isEmpty ? savedTitle : t,
                    data: ["koleksiyon": .text(collection), "onceki": .text(mirror)], bodyMd: body))
                ref = n.ref
                pendingMirror = nil
                convertedFrom = mirror
                baseHash = n.bodyHash ?? PageLinks.bodyHash(n.editableBody)
                savedTitle = n.displayTitle
                state = .saved
                model?.collectionsVersion += 1
            } catch {
                state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            return
        }
        do {
            let edit = CollectionItemEdit(title: vaultNote || t.isEmpty || t == savedTitle ? nil : t, bodyMd: body,
                                          baseHash: force ? nil : baseHash)
            // Ders notu kendi koleksiyonuna (sunucu dosyanın gövdesine yazar); sayfa `sayfalar`a.
            let n = try await api.patchItem(vaultNote ? collection : PageLinks.pagesKey, ref: ref, edit)
            baseHash = n.bodyHash ?? PageLinks.bodyHash(n.editableBody)
            savedTitle = n.displayTitle
            state = .saved
            model?.collectionsVersion += 1
        } catch let e as APIError where e.isConflict {
            state = .conflict("Bu sayfa sen yazarken başka yerde değişti.")
        } catch {
            state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// Çakışmada "Sunucudakini al": yerel değişiklik atılır.
    func reload() async {
        guard pendingMirror == nil, let api = model?.api, let n = try? await api.note(ref: ref) else { return }
        title = n.displayTitle; savedTitle = n.displayTitle
        body = n.editableBody
        baseHash = n.bodyHash ?? PageLinks.bodyHash(n.editableBody)
        state = .clean
    }
}

/// Sayfa: okurken ve yazarken aynı görünüm (yerinde düzenleme). Gövde canlı önizlemeli
/// Markdown düzenleyicisinde; işaretler yalnız imlecin olduğu satırda görünür.
struct MacPageEditorView: View {
    @Bindable var editor: PageEditor
    var startFocused = false
    @Environment(MacNav.self) private var nav
    @Environment(\.openURL) private var openURL
    @FocusState private var titleFocused: Bool
    @State private var bodyFocus = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m + 2) {
            // Notion sayfası: büyük emoji, büyük başlık, altında kutusuz gövde.
            if let e = editor.emoji, !e.isEmpty {
                Text(e).font(.system(size: NotionMetrics.emojiSize)).accessibilityHidden(true)
            }
            TextField("Başlıksız", text: Binding(get: { editor.title }, set: { editor.edit(title: $0) }), axis: .vertical)
                .textFieldStyle(.plain)
                .font(NotionMetrics.pageTitleFont)
                .foregroundStyle(Theme.ink)
                .focused($titleFocused)
                .onSubmit { bodyFocus += 1 }
                .disabled(editor.titleLocked)   // ders notunun başlığı dosyanın başlığıdır
            MacLiveMarkdownEditor(
                text: Binding(get: { editor.body }, set: { editor.edit(body: $0) }),
                onOpenLink: { target, label in
                    if let u = editor.url(target: target, label: label) { openURL(u) }
                },
                focusRequest: bodyFocus)
                .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                .overlay(alignment: .topLeading) {
                    if editor.body.isEmpty {
                        Text(verbatim: "Yazmaya başla… # başlık, **kalın**, - madde, - [ ] görev, [[Not adı]] bağlantı")
                            .font(Theme.journal).foregroundStyle(Theme.inkFaint).allowsHitTesting(false)
                    }
                }
            if case .conflict(let m) = editor.state {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Label(m, systemImage: "exclamationmark.triangle").font(Theme.meta).foregroundStyle(Theme.ink)
                    HStack {
                        Button("Benimki kalsın") { Task { await editor.save(force: true) } }
                        Button("Sunucudakini al") { Task { await editor.reload() } }
                    }
                    .buttonStyle(.bordered)
                }
                .cardPadded()
            }
        }
        .onAppear { if startFocused { titleFocused = true } }
        .onDisappear { Task { await editor.flush() } }
    }
}

// MARK: - Sayfa eylemleri

/// Yeni açılan sayfanın okuyucusu düzenleme kipinde açılsın diye bekleyen istek.
@MainActor enum MacPageRequests {
    static var pendingEdit: String?
}

@MainActor enum MacPageActions {
    /// Sayfa koleksiyonunda yeni, boş sayfa açar ve düzenlemeye başlar.
    static func newPage(in key: String, model: AppModel, nav: MacNav) async {
        await create(CollectionItemEdit(title: "Yeni sayfa", data: ["koleksiyon": .text(key)], bodyMd: ""),
                     key: key, model: model, nav: nav)
    }

    /// Notion aynasındaki notun yerine düzenlenebilir sayfa açar (ayna notu listeden çekilir).
    static func editMirror(_ note: Note, model: AppModel, nav: MacNav) async {
        await create(CollectionItemEdit(title: note.displayTitle,
                                        data: ["koleksiyon": .text(note.collection), "onceki": .text(note.ref)],
                                        bodyMd: note.editableBody),
                     key: note.collection, model: model, nav: nav)
    }

    private static func create(_ edit: CollectionItemEdit, key: String, model: AppModel, nav: MacNav) async {
        guard let api = model.api else { model.banner = APIError.notConfigured.localizedDescription; return }
        do {
            let n = try await api.createItem(PageLinks.pagesKey, edit)
            MacPageRequests.pendingEdit = n.ref
            model.collectionsVersion += 1
            nav.openNote(n.ref, collection: key)
        } catch {
            model.banner = "Sayfa açılamadı: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }

    /// Taşıma hedefleri: sayfa açılabilen koleksiyonlar (kenar çubuğu sırasıyla), bulunduğu hariç.
    static func targets(except key: String, nav: MacNav) -> [(key: String, label: String)] {
        guard let h = nav.model?.home else { return [] }
        return (h.collections + h.links + h.archive)
            .filter { PageLinks.pageCollections.contains($0.key) && $0.key != key }
            .map { ($0.key, $0.label) }
    }

    /// Notu başka sayfa koleksiyonuna taşır. Sayfa: `koleksiyon` alanı değişir. Notion notu:
    /// hedef koleksiyonda yerine sayfa açılır (ayna notu listeden çekilir).
    static func move(_ ref: String, to target: String, model: AppModel, nav: MacNav) async {
        guard let api = model.api else { model.banner = APIError.notConfigured.localizedDescription; return }
        do {
            if ref.hasPrefix(PageLinks.pagesKey + ":") {
                _ = try await api.patchItem(PageLinks.pagesKey, ref: ref, CollectionItemEdit(data: ["koleksiyon": .text(target)]))
            } else {
                let n = try await api.note(ref: ref)
                _ = try await api.createItem(PageLinks.pagesKey, CollectionItemEdit(
                    title: n.displayTitle, data: ["koleksiyon": .text(target), "onceki": .text(ref)], bodyMd: n.editableBody))
            }
            if nav.noteRef == ref { nav.closeNote() }
            model.collectionsVersion += 1
            model.banner = "“\(nav.label(for: target) ?? target)” koleksiyonuna taşındı"
        } catch {
            model.banner = "Taşınamadı: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }

    /// Kimlikle sayfa siler (liste menüsünden); Geri al bandı sunar.
    static func delete(ref: String, model: AppModel, nav: MacNav) async {
        guard let api = model.api else { return }
        do {
            try await api.deleteItem(PageLinks.pagesKey, ref: ref)
            if nav.noteRef == ref { nav.closeNote() }
            model.collectionsVersion += 1
            model.banner = "Sayfa silindi"
            model.bannerUndo = {
                _ = try? await api.restoreItem(PageLinks.pagesKey, ref: ref)
                model.collectionsVersion += 1
            }
        } catch {
            model.banner = "Silinemedi: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }

    static func delete(_ note: Note, model: AppModel, nav: MacNav) async {
        guard let api = model.api else { return }
        do {
            try await api.deleteItem(PageLinks.pagesKey, ref: note.ref)
            nav.closeNote()
            model.collectionsVersion += 1
            model.banner = "“\(note.displayTitle)” silindi."
            model.bannerUndo = {
                _ = try? await api.restoreItem(PageLinks.pagesKey, ref: note.ref)
                model.collectionsVersion += 1
            }
        } catch {
            model.banner = "Sayfa silinemedi: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }
}

// MARK: - Bağlantılar

/// Okuyucudaki `ikarus://not/…` bağlantıları uygulama içinde açılır; öteki bağlantılar tarayıcıda.
struct NoteLinkHandler: ViewModifier {
    @Environment(MacNav.self) private var nav
    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            guard let t = PageLinks.target(from: url) else { return .systemAction }
            nav.openNote(t.ref, collection: t.collection)
            return .handled
        })
    }
}

extension View {
    func noteLinks() -> some View { modifier(NoteLinkHandler()) }
}

/// Notun altında: bu nota [[bağlanan]] notlar (Notion'un "backlinks"i).
struct MacBacklinks: View {
    @Environment(MacNav.self) private var nav
    var links: [NoteLink]

    var body: some View {
        if !links.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Rectangle().fill(Theme.rule).frame(height: Theme.hairline).padding(.bottom, Theme.Space.s)
                Label("\(links.count) bağlantı buraya geliyor", systemImage: "arrow.turn.down.left")
                    .labelStyle(.titleAndIcon)
                    .font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                    .padding(.bottom, Theme.Space.xs)
                ForEach(links) { l in
                    Button { nav.openNote(l.ref, collection: l.collection) } label: {
                        HStack(spacing: Theme.Space.s) {
                            Image(systemName: "doc.text").foregroundStyle(Theme.inkSecondary)
                            Text(l.title).foregroundStyle(Theme.ink).lineLimit(1)
                            if let c = nav.label(for: l.collection) {
                                Text(c).font(Theme.meta).foregroundStyle(Theme.free).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .font(Theme.ui)
                        .padding(.horizontal, Theme.Space.s)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NotionRowStyle())
                }
            }
            .padding(.top, Theme.Space.m)
        }
    }
}

// MARK: - Görünüm seçici (Tablo · Pano · Galeri)

enum MacViewModes {
    static func key(_ collection: String) -> String { "mac.view.\(collection)" }
    static func load(_ collection: String) -> CollectionViewMode {
        UserDefaults.standard.string(forKey: key(collection)).flatMap(CollectionViewMode.init(rawValue:)) ?? .table
    }
    static func save(_ m: CollectionViewMode, _ collection: String) {
        UserDefaults.standard.set(m.rawValue, forKey: key(collection))
    }
}

struct MacViewModePicker: View {
    @Binding var mode: CollectionViewMode
    var body: some View {
        Picker("Görünüm", selection: $mode) {
            ForEach(CollectionViewMode.allCases, id: \.self) { m in
                Label(m.title, systemImage: m.symbol).tag(m)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Görünüm: tablo, pano, galeri")
    }
}

// MARK: - Pano

/// Durum sütunlarına ayrılmış kartlar; düzenlenebilir koleksiyonda kart başka sütuna
/// sürüklenince durumu değişir (Notion panosu).
struct MacBoardView: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    var key: String
    var items: [NoteItem]
    var layout: CollectionLayout
    var schema: [FieldSchema]
    var editable: Bool
    @State private var target: String?

    var statusField: FieldSchema? { schema.first { $0.label == layout.status } }

    var body: some View {
        let column = layout.status ?? ""
        let lanes = CollectionBoard.lanes(items, column: column, options: statusField?.options ?? [])
        // Az sütun varsa genişliği paylaşırlar (sola yığılmasınlar); çoksa 260'ta kalıp kayar.
        GeometryReader { g in
            let n = CGFloat(max(1, lanes.count))
            let fit = (g.size.width - 4 - Theme.Space.m * (n - 1)) / n
            let w = min(560, max(260, fit))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Theme.Space.m) {
                    ForEach(lanes) { lane in laneView(lane, width: w) }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, Theme.Space.l)
            }
        }
    }

    func laneView(_ lane: CollectionBoard.Lane, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.s) {
                if lane.value != nil { StatusChip(text: lane.title) } else {
                    Text(lane.title).font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                }
                Text("\(lane.items.count)").font(Theme.meta).foregroundStyle(Theme.free)
                Spacer(minLength: 0)
            }
            .frame(height: 28)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.s) {
                    ForEach(lane.items) { item in
                        Button { nav.openNote(item.ref, collection: key) } label: { MacItemCard(item: item, layout: layout, showStatus: false) }
                            .buttonStyle(.plain)
                            .draggable(item.ref)
                    }
                }
                .padding(2)
                .padding(.bottom, Theme.Space.xl)
            }
        }
        .padding(Theme.Space.s)
        .frame(width: width)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .fill(target == lane.id ? Theme.accentSoft : Theme.sunk.opacity(0.55)))
        .dropDestination(for: String.self) { refs, _ in
            guard editable, let field = statusField, let ref = refs.first,
                  let item = items.first(where: { $0.ref == ref }), item.fields[layout.status ?? ""] != lane.value else { return false }
            Task { await move(ref, to: lane.value, field: field) }
            return true
        } isTargeted: { on in target = on && editable ? lane.id : (target == lane.id ? nil : target) }
    }

    func move(_ ref: String, to value: String?, field: FieldSchema) async {
        guard let api = model.api else { return }
        do {
            _ = try await api.patchItem(key, ref: ref, CollectionItemEdit(data: [field.key: value.map { .text($0) } ?? .null]))
            model.collectionsVersion += 1
        } catch {
            model.banner = "Durum değişmedi: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }
}

// MARK: - Galeri

struct MacGalleryView: View {
    @Environment(MacNav.self) private var nav
    var key: String
    var items: [NoteItem]
    var layout: CollectionLayout?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 300), spacing: Theme.Space.m, alignment: .top)],
                      alignment: .leading, spacing: Theme.Space.m) {
                ForEach(items) { item in
                    Button { nav.openNote(item.ref, collection: key) } label: {
                        MacItemCard(item: item, layout: layout, showStatus: true, large: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .padding(.bottom, Theme.Space.xl)
        }
    }
}

/// Pano ve galeri kartı: simge, başlık, puan, durum, kısa alanlar, etiketler.
struct MacItemCard: View {
    @Environment(MacNav.self) private var nav
    var item: NoteItem
    var layout: CollectionLayout?
    var showStatus: Bool
    var large = false
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if large {
                HStack(alignment: .top) {
                    PageIcon(emoji: item.emoji, symbol: item.hasBody ? "doc.text" : "doc")
                    Spacer(minLength: 0)
                    if let l = layout, let r = l.ratingValue(item.fields) { RatingBadge(value: r) }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Text(item.displayTitle).font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(large ? 3 : 2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if !large, let l = layout, let r = l.ratingValue(item.fields) { RatingBadge(value: r) }
            }
            if let l = layout {
                let meta = l.metaLine(item.fields)
                if !meta.isEmpty { Text(meta).font(Theme.meta).foregroundStyle(Theme.inkSecondary).lineLimit(2) }
                if showStatus, let s = l.status, let v = item.fields[s], !v.isEmpty { StatusChip(text: v) }
                let tags = l.tagValues(item.fields)
                if !tags.isEmpty {
                    Text(tags.prefix(4).joined(separator: " · ")).font(Theme.caption).foregroundStyle(Theme.free).lineLimit(1)
                }
            } else if let s = item.subtitle ?? item.snippet, !s.isEmpty {
                Text(s).font(Theme.meta).foregroundStyle(Theme.inkSecondary).lineLimit(3)
            }
        }
        .padding(Theme.cardPad)
        .frame(maxWidth: .infinity, minHeight: large ? 132 : nil, alignment: .topLeading)
        .card()
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .strokeBorder(nav.noteRef == item.ref ? Theme.accent : Color.clear, lineWidth: 1.5)
        }
        .opacity(hover ? 0.88 : 1)
        .onHover { hover = $0 }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
