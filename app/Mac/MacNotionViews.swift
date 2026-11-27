import SwiftUI

// Notion'un görünüş kalıpları (Mac, yalnız görünüş; veri aynen): kutu yok — sayfa, tablo ve
// alanlar doğrudan zeminde; kart yalnız pano ve galeride. Kaynak:
// 🏰 300-Projects/Defter/Notion-Inceleme-2026-11-20.

enum NotionMetrics {
    /// Kayıt / not sayfasının sütunu (Notion ~708 px).
    static let pageWidth: CGFloat = 708
    /// Veritabanı sayfasının içerik genişliği (başlık, sekmeler, tablo).
    static let databaseWidth: CGFloat = 1100
    static let titleFont = Font.system(size: 32, weight: .bold)
    static let pageTitleFont = Font.system(size: 30, weight: .bold)
    static let emojiSize: CGFloat = 44
    /// Kapağın alt kenarına binen emoji (Notion ~78 px).
    static let coverEmojiSize: CGFloat = 64
    /// Kenardan kenara kapak (Notion ~30vh; tablo kendi içinde kaydığı için biraz daha alçak).
    static let coverHeight: CGFloat = 220
    static let rowPadV: CGFloat = 7
}

// MARK: - Veritabanı sayfası başı

/// (kapak) → büyük emoji → büyük başlık → açıklama. Kapak ve açıklama yalnız veri varsa.
struct NotionDatabaseHeader: View {
    var cover: String?
    var emoji: String?
    var title: String
    var intro: String?
    /// Kapak üstte, kenardan kenara çiziliyor (`NotionCoverBleed`): emoji onun alt kenarına biner.
    var overCover = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if let cover { CoverBanner(id: cover).padding(.bottom, Theme.Space.s) }
            if let emoji, !emoji.isEmpty {
                let size = overCover ? NotionMetrics.coverEmojiSize : NotionMetrics.emojiSize
                Text(emoji).font(.system(size: size)).accessibilityHidden(true)
                    // Notion: simgenin üst yarısı kapağın üstünde.
                    .padding(.top, overCover ? -size * 0.72 : 0)
                    .padding(.bottom, overCover ? Theme.Space.s : 0)
            }
            Text(title).font(NotionMetrics.titleFont).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let intro, !intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MarkdownView(source: intro, machine: true)
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(maxWidth: NotionMetrics.pageWidth, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Notion kapağı: pencere genişliğinde, köşesiz, kart değil; görsel ortadan kırpılır.
struct NotionCoverBleed: View {
    @Environment(AppModel.self) private var model
    var id: String
    @State private var image: Image?

    var body: some View {
        Rectangle().fill(Theme.sunk)
            .overlay { if let image { image.resizable().scaledToFill() } }
            .frame(maxWidth: .infinity)
            .frame(height: NotionMetrics.coverHeight)
            .clipped()
            .accessibilityHidden(true)
            .task(id: id) {
                guard let api = model.api else { return }
                if let hit = CoverCache.shared.cached(id) { image = hit; return }
                image = await CoverCache.shared.load(id, api: api)
            }
    }
}

// MARK: - Görünüm sekmeleri

/// Notion'daki görünüm sekmeleri: simge + ad; seçili sekmenin altında mürekkep çizgi.
struct NotionViewTabs: View {
    @Binding var mode: CollectionViewMode
    var modes: [CollectionViewMode] = CollectionViewMode.allCases

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            ForEach(modes, id: \.self) { m in
                let on = m == mode
                Button { mode = m } label: {
                    Label(m.title, systemImage: m.symbol)
                        .labelStyle(.titleAndIcon)
                        .font(Theme.ui.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? Theme.ink : Theme.inkSecondary)
                        .padding(.horizontal, Theme.Space.s)
                        .frame(height: 32)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(on ? Theme.ink : Color.clear).frame(height: 2)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

// MARK: - Tablo

/// Kartsız tablo: ince çizgili ızgara, tür simgeli başlıklar, satır başında sayfa simgesi,
/// satır kıran başlık, altta "+ Yeni" satırı ve sayı.
struct NotionTable: View {
    @Environment(MacNav.self) private var nav
    var key: String
    var items: [NoteItem]
    var totalCount: Int
    var layout: CollectionLayout
    var schema: [FieldSchema]
    var editable: Bool
    @Binding var sortColumn: String?
    @Binding var ascending: Bool
    var onNew: (() -> Void)?
    var menu: (NoteItem) -> [TableMenuItem]
    /// Adlı görünümün sütunları (sırasıyla); nil = düzenden (başlık, durum, puan, kalanlar).
    var columnOrder: [String]? = nil

    var columns: [String] {
        if let columnOrder, !columnOrder.isEmpty { return columnOrder }
        let head = [layout.title, layout.status, layout.rating].compactMap { $0 }
        return head + layout.columns.filter { !head.contains($0) }
    }

    func width(_ c: String) -> CGFloat {
        if c == layout.rating || c == layout.yearColumn { return 96 }
        if let f = schema.first(where: { $0.label == c }) {
            switch f.type {
            case .number: return 110
            case .date: return 150
            case .multi: return 210
            default: break
            }
        }
        if c == layout.status { return 140 }
        if layout.tags.contains(c) { return 200 }
        return 160
    }

    /// Gösterilen satır sayısı: ilk 50, "Daha fazla yükle" ile 50'şer artar; koleksiyon ya da
    /// görünüm değişince başa döner.
    @State private var limit = NotionTableView.pageSize

    var body: some View {
        let cols = columns
        // Satır yüksekliği yazı ölçeğinden: gövde ~14 pt'ta Notion'un ~34 pt satırı.
        let rowH = (13 * Theme.zoomScale * 2.45).rounded()
        NotionTableView(
            items: items, totalCount: totalCount, columns: cols,
            widths: Dictionary(cols.map { ($0, width($0) * max(1, Theme.zoomScale)) }, uniquingKeysWith: { a, _ in a }),
            layout: layout, schema: schema, chips: NotionChipColumn.table(schema),
            selected: nav.noteRef, sortColumn: sortColumn, ascending: ascending,
            limit: limit, rowHeight: rowH,
            onOpen: { nav.openNote($0, collection: key) },
            onSort: { c, asc in sortColumn = c; ascending = asc },
            onLoadMore: { limit += NotionTableView.pageSize },
            onNew: onNew, menu: menu)
            .onChange(of: key) { limit = NotionTableView.pageSize }
            .onChange(of: columnOrder) { limit = NotionTableView.pageSize }
    }

}

/// Çoklu seçim değerleri, renk tablosu olmayan alanda: Notion gibi küçük nötr çipler.
struct NotionTagList: View {
    var values: [String]
    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(values, id: \.self) { v in
                Text(v).font(Theme.caption).foregroundStyle(Theme.ink).lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.sunk))
            }
        }
    }
}

/// Satır: üzerine gelince hafif zemin (Notion'un satır vurgusu), basınca biraz koyu.
struct NotionRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        NotionRowBody(configuration: configuration)
    }
    private struct NotionRowBody: View {
        let configuration: Configuration
        @State private var hover = false
        var body: some View {
            configuration.label
                .background(Theme.sunk.opacity(configuration.isPressed ? 0.9 : (hover ? 0.5 : 0)))
                .onHover { hover = $0 }
        }
    }
}

// MARK: - Sayfa listesi (sayfa koleksiyonu)

/// Kişisel, Ders, Araştırmalar…: kartsız sayfa satırları; altta "+ Yeni sayfa".
/// Not sürükleme: kenar çubuğundaki bir koleksiyona bırakınca taşınır. Metin olarak taşınır
/// (`ikarus-not|<koleksiyon>|<kimlik>`); başka uygulamaya bırakılırsa zararsız bir satırdır.
enum MacNoteDrag {
    static let prefix = "ikarus-not|"
    static func payload(ref: String, from key: String) -> String { prefix + key + "|" + ref }
    static func parse(_ s: String) -> (from: String, ref: String)? {
        guard s.hasPrefix(prefix) else { return nil }
        let parts = s.dropFirst(prefix.count).split(separator: "|", maxSplits: 1).map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }
}

struct NotionPageList: View {
    @Environment(MacNav.self) private var nav
    var key: String
    var items: [NoteItem]
    var onNew: (() -> Void)?
    var actions: (NoteItem) -> AnyView
    /// false: kendi kaydırması yok (başka bir kaydırılan sayfanın parçası).
    var scrolls = true

    func dragPreview(_ item: NoteItem) -> some View {
        Label(item.displayTitle, systemImage: "doc.text").font(Theme.ui).padding(6)
    }

    var body: some View {
        if scrolls { ScrollView { list } } else { list }
    }

    var list: some View {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    Button { nav.openNote(item.ref, collection: key) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                            Group {
                                if let e = item.emoji, !e.isEmpty { Text(e) }
                                else { Image(systemName: "doc.text").foregroundStyle(Theme.inkFaint) }
                            }
                            .font(Theme.f(.callout)).frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.displayTitle).font(Theme.ui.weight(.medium)).foregroundStyle(Theme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let s = item.subtitle, !s.isEmpty {
                                    Text(s).font(Theme.meta).foregroundStyle(Theme.inkFaint).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Theme.Space.s)
                        .padding(.vertical, NotionMetrics.rowPadV)
                        .background(nav.noteRef == item.ref ? Theme.accentSoft.opacity(0.6) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NotionRowStyle())
                    .contextMenu { actions(item) }
                    .draggable(MacNoteDrag.payload(ref: item.ref, from: key)) { dragPreview(item) }
                }
                if let onNew {
                    Button(action: onNew) {
                        Label("Yeni sayfa", systemImage: "plus").labelStyle(.titleAndIcon)
                            .font(Theme.ui).foregroundStyle(Theme.inkSecondary)
                            .padding(.horizontal, Theme.Space.s)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(NotionRowStyle())
                }
                if items.isEmpty {
                    Text("Henüz sayfa yok").font(Theme.ui).foregroundStyle(Theme.inkFaint)
                        .padding(Theme.Space.s)
                }
            }
            .padding(.bottom, scrolls ? Theme.Space.xl : 0)
    }
}

// MARK: - Kayıt sayfası: alan satırları

/// Gri simge + alan adı solda, değer sağda; boşsa soluk "Boş". Düzenlenebilir kayıtta satıra
/// tıklamak düzenleyiciyi açar.
struct NotionPropertyRows: View {
    var columns: [String]
    var fields: NoteFields
    var layout: CollectionLayout
    var schema: [FieldSchema]
    var onEdit: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(columns, id: \.self) { c in
                Button { onEdit?() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                        Label {
                            Text(c).lineLimit(1)
                        } icon: {
                            Image(systemName: FieldGlyph.symbol(column: c, layout: layout, schema: schema))
                        }
                        .labelStyle(.titleAndIcon)
                        .font(Theme.ui)
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(width: 168, alignment: .leading)
                        value(c)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NotionRowStyle())
                .disabled(onEdit == nil)
            }
        }
    }

    @ViewBuilder func value(_ c: String) -> some View {
        let v = fields[c] ?? ""
        if v.isEmpty {
            Text("Boş").font(Theme.ui).foregroundStyle(Theme.inkFaint)
        } else if schema.contains(where: { $0.label == c && !$0.colors.isEmpty }) {
            NotionFieldValue(column: c, fields: fields, layout: layout, schema: schema)
        } else if c == layout.status {
            StatusChip(text: v)
        } else if c == layout.rating, let r = layout.ratingValue(fields) {
            RatingBadge(value: r)
        } else if layout.tags.contains(c) {
            NotionTagList(values: layout.tagValues(NoteFields([c: v])))
        } else {
            Text(v).font(Theme.ui).foregroundStyle(Theme.ink).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
