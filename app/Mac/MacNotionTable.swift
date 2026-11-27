import AppKit
import SwiftUI

// MARK: - Notion tablosu, AppKit üstünde
//
// Osman, 20 Kas: "Kaydırırken hâlâ kasıyor; Notion'da bu iş nasıl çözülüyor?" Notion yalnız
// görünen satırları tutar ve satır boyu sabittir. Mac'te bunun yerel karşılığı NSTableView:
// satır kutuları yeniden kullanılır, yükseklik sabit (yazı ölçeğinden), kaydırma hesap yapmaz.
// Görünüş Notion'daki gibi kalır: ince ızgara, tür simgeli başlık, renkli çipler tek satırda.
// İlk 50 satır gösterilir; altta "Daha fazla yükle" (Notion'un "Load more"u).

/// Satırın sağ tık menüsü: SwiftUI menüsü AppKit tablosuna taşınamadığı için düz tarif.
struct TableMenuItem {
    var title: String
    var symbol: String? = nil
    var destructive = false
    var children: [TableMenuItem] = []
    var action: (() -> Void)? = nil
    static let divider = TableMenuItem(title: "-")
}

/// Satır başına tek satırlık hücre içeriği (yükseklik sabit; uzun metin kırpılır).
struct NotionTableCellContent: View {
    var item: NoteItem
    var column: String
    var layout: CollectionLayout
    var chip: NotionChipColumn?

    var body: some View {
        let v = item.fields[column] ?? ""
        Group {
            if column == layout.title {
                HStack(spacing: Theme.Space.s) {
                    Group {
                        if let e = item.emoji, !e.isEmpty { Text(e) }
                        else { Image(systemName: item.hasBody ? "doc.text" : "doc").foregroundStyle(Theme.inkFaint) }
                    }
                    .font(Theme.f(.callout))
                    .frame(width: 18)
                    Text(item.displayTitle).font(Theme.ui.weight(.medium)).foregroundStyle(Theme.ink)
                        .lineLimit(1).truncationMode(.tail)
                }
            } else if let chip, !v.isEmpty {
                chipRow(chip.values(v).map { ($0, chip.color($0)) })
            } else if column == layout.rating, let r = layout.ratingValue(item.fields) {
                RatingBadge(value: r)
            } else if column == layout.status, !v.isEmpty {
                StatusChip(text: v)
            } else if layout.tags.contains(column), !v.isEmpty {
                chipRow(layout.tagValues(NoteFields([column: v])).map { ($0, NotionColorName.default) })
            } else {
                Text(v).font(Theme.ui).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.tail)
            }
        }
        .padding(.horizontal, Theme.Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .clipped()
    }

    /// Çipler tek satırda; sığmayan kısım hücre kenarında kesilir (Notion da öyle).
    func chipRow(_ values: [(String, NotionColorName)]) -> some View {
        HStack(spacing: 4) {
            ForEach(values, id: \.0) { OptionChip(text: $0.0, color: $0.1) }
        }
        .fixedSize()
    }
}

struct NotionTableView: NSViewRepresentable {
    var items: [NoteItem]
    var totalCount: Int
    var columns: [String]
    var widths: [String: CGFloat]
    var layout: CollectionLayout
    var schema: [FieldSchema]
    var chips: [String: NotionChipColumn]
    var selected: String?
    var sortColumn: String?
    var ascending: Bool
    var limit: Int
    var rowHeight: CGFloat
    var onOpen: (String) -> Void
    var onSort: (String?, Bool) -> Void
    var onLoadMore: () -> Void
    var onNew: (() -> Void)?
    var menu: (NoteItem) -> [TableMenuItem]

    static let pageSize = 50

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NotionNSTable()
        table.style = .plain
        table.headerView = NotionHeaderView()
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        table.gridStyleMask = [.solidHorizontalGridLineMask, .solidVerticalGridLineMask]
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.allowsColumnReordering = false
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = false
        table.floatsGroupRows = false
        table.selectionHighlightStyle = .regular
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.target = context.coordinator
        table.action = #selector(Coordinator.clicked(_:))
        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        context.coordinator.table = table
        context.coordinator.update(self)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }

    // MARK: Koordinatör

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        weak var table: NSTableView?
        var spec: NotionTableView?
        private var shownRefs: [String] = []
        private var columnKey: [String] = []
        private var programmatic = false

        var shown: [NoteItem] { Array((spec?.items ?? []).prefix(spec?.limit ?? 0)) }

        func update(_ s: NotionTableView) {
            guard let table else { return }
            let old = spec
            spec = s
            let gridColor = NSColor(Theme.rule)
            if table.gridColor != gridColor { table.gridColor = gridColor }
            if table.rowHeight != s.rowHeight { table.rowHeight = s.rowHeight }

            if columnKey != s.columns || old?.rowHeight != s.rowHeight {
                rebuildColumns(s)
                columnKey = s.columns
                shownRefs = []
            }
            let refs = shown.map(\.ref)
            if refs != shownRefs || old?.items != s.items || old?.totalCount != s.totalCount || old?.chips != s.chips {
                shownRefs = refs
                table.reloadData()
            }
            syncSort(s)
            syncSelection(s)
        }

        private func rebuildColumns(_ s: NotionTableView) {
            guard let table else { return }
            for c in table.tableColumns { table.removeTableColumn(c) }
            for (i, name) in s.columns.enumerated() {
                let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c\(i)"))
                col.title = name
                col.headerCell = NotionHeaderCell(title: name,
                                                  symbol: FieldGlyph.symbol(column: name, layout: s.layout, schema: s.schema))
                col.sortDescriptorPrototype = NSSortDescriptor(key: name, ascending: true)
                let w = s.widths[name] ?? 160
                if i == 0 {
                    col.minWidth = 220
                    col.width = max(260, w)
                    col.resizingMask = [.autoresizingMask, .userResizingMask]
                } else {
                    col.minWidth = 60
                    col.width = w
                    col.resizingMask = .userResizingMask
                }
                table.addTableColumn(col)
            }
            table.sizeLastColumnToFit()
            table.headerView?.needsDisplay = true
        }

        private func syncSort(_ s: NotionTableView) {
            guard let table else { return }
            let want = s.sortColumn.map { [NSSortDescriptor(key: $0, ascending: s.ascending)] } ?? []
            if table.sortDescriptors != want {
                programmatic = true
                table.sortDescriptors = want
                programmatic = false
            }
        }

        private func syncSelection(_ s: NotionTableView) {
            guard let table else { return }
            let row = s.selected.flatMap { shownRefs.firstIndex(of: $0) }
            let current = table.selectedRow
            if let row, row != current {
                programmatic = true
                table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                programmatic = false
            } else if row == nil, current >= 0 {
                programmatic = true
                table.deselectAll(nil)
                programmatic = false
            }
        }

        // MARK: Veri

        func numberOfRows(in tableView: NSTableView) -> Int { shown.count + 1 }   // + alt satır

        func isFooter(_ row: Int) -> Bool { row == shown.count }

        func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { isFooter(row) }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { !isFooter(row) }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            NotionRowView()
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let s = spec else { return nil }
            if isFooter(row) {
                guard tableColumn == nil else { return nil }
                let id = NSUserInterfaceItemIdentifier("footer")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? FooterCell) ?? FooterCell(identifier: id)
                let remaining = s.items.count - shown.count
                cell.host.rootView = AnyView(NotionTableFooter(
                    shown: shown.count, filtered: s.items.count, total: s.totalCount,
                    remaining: remaining, onLoadMore: s.onLoadMore, onNew: s.onNew))
                return cell
            }
            guard let tableColumn, let i = tableView.tableColumns.firstIndex(of: tableColumn),
                  i < s.columns.count, row < shown.count else { return nil }
            let name = s.columns[i]
            let id = NSUserInterfaceItemIdentifier("cell")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? NativeCell) ?? NativeCell(identifier: id)
            cell.content = NativeCell.content(item: shown[row], column: name, layout: s.layout, chip: s.chips[name])
            return cell
        }

        // MARK: Eylemler

        @objc func clicked(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard row >= 0, row < shown.count else { return }
            spec?.onOpen(shown[row].ref)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            // Ok tuşlarıyla gezinme de notu açar (Notion'un yandan açılan sayfası gibi).
            guard !programmatic, let table, table.selectedRow >= 0, table.selectedRow < shown.count else { return }
            let ref = shown[table.selectedRow].ref
            if ref != spec?.selected { spec?.onOpen(ref) }
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !programmatic, let d = tableView.sortDescriptors.first, let key = d.key else { return }
            spec?.onSort(key, d.ascending)
        }

        // MARK: Sağ tık

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, let s = spec else { return }
            let row = table.clickedRow
            guard row >= 0, row < shown.count else { return }
            for m in s.menu(shown[row]) { menu.addItem(Self.menuItem(m)) }
        }

        private static func menuItem(_ m: TableMenuItem) -> NSMenuItem {
            if m.title == "-" { return .separator() }
            let item = ClosureMenuItem(title: m.title, run: m.action)
            if let sym = m.symbol { item.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil) }
            if m.destructive {
                item.attributedTitle = NSAttributedString(string: m.title, attributes: [.foregroundColor: NSColor.systemRed])
            }
            if !m.children.isEmpty {
                let sub = NSMenu()
                for c in m.children { sub.addItem(menuItem(c)) }
                item.submenu = sub
            }
            return item
        }
    }
}

// MARK: - AppKit parçaları

/// Satır seçimi: Notion'daki gibi soluk vurgu (mavi dolu satır değil), üzerine gelince hafif zemin.
final class NotionRowView: NSTableRowView {
    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var tracking: NSTrackingArea?

    override var isEmphasized: Bool { get { false } set {} }

    override func drawSelection(in dirtyRect: NSRect) {
        NSColor(Theme.accentSoft).setFill()
        bounds.fill()
    }

    override func drawBackground(in dirtyRect: NSRect) {
        guard hovering, !isSelected, !isGroupRowStyle else { return }
        NSColor(Theme.sunk).withAlphaComponent(0.5).setFill()
        bounds.fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func prepareForReuse() { super.prepareForReuse(); hovering = false }
}

/// Yalnız görüntü olan barındırma: tıklamalar tabloya gider (seçim, menü, sürükleme).
final class PassthroughHostingView: NSHostingView<AnyView> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class HostCell: NSTableCellView {
    let host = PassthroughHostingView(rootView: AnyView(EmptyView()))
    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor), host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor), host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { nil }
}

/// Alt satır düğmeleri tıklanabilir olmalı: normal barındırma.
final class FooterCell: NSTableCellView {
    let host = NSHostingView(rootView: AnyView(EmptyView()))
    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor), host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor), host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { nil }
}

/// Hücre, tamamen AppKit çizimi: metin ve çipler `draw(_:)` içinde doğrudan çizilir. Kaydırmada
/// yeniden kullanılır, yalnız `content` değişir (SwiftUI barındırması yok: Osman, 20 Kas
/// "hâlâ takılıyor" — barındırılan hücreler kaydırmada ~%80 işlemci yiyordu).
final class NativeCell: NSTableCellView {
    enum Content: Equatable {
        case empty
        case title(String, emoji: String?, hasBody: Bool)
        case text(String)
        case chips([Chip])
        case rating(String, strong: Bool)
        case status(String, symbol: String)
    }
    struct Chip: Equatable { var text: String; var color: NotionColorName }

    var content: Content = .empty { didSet { if content != oldValue { needsDisplay = true } } }

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    static func content(item: NoteItem, column c: String, layout: CollectionLayout, chip: NotionChipColumn?) -> Content {
        let v = item.fields[c] ?? ""
        if c == layout.title { return .title(item.displayTitle, emoji: item.emoji, hasBody: item.hasBody) }
        if let chip, !v.isEmpty { return .chips(chip.values(v).map { Chip(text: $0, color: chip.color($0)) }) }
        if c == layout.rating, let r = layout.ratingValue(item.fields) {
            return .rating(r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r), strong: r >= 8)
        }
        if c == layout.status, !v.isEmpty { return .status(v, symbol: StatusChip(text: v).symbol) }
        if layout.tags.contains(c), !v.isEmpty {
            return .chips(layout.tagValues(NoteFields([c: v])).map { Chip(text: $0, color: .default) })
        }
        return v.isEmpty ? .empty : .text(v)
    }

    // MARK: Çizim

    private static func font(_ base: CGFloat, _ w: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: (base * Theme.zoomScale).rounded(), weight: w)
    }
    private static let truncating: NSParagraphStyle = {
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; return p
    }()

    private func line(_ s: String, font: NSFont, color: NSColor, x: CGFloat) {
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color,
                                                           .paragraphStyle: Self.truncating])
        let h = ceil(font.ascender - font.descender)
        a.draw(with: NSRect(x: x, y: (bounds.height - h) / 2, width: max(0, bounds.width - x - 8), height: h),
               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private func symbol(_ name: String, size: CGFloat, color: NSColor, x: CGFloat) -> CGFloat {
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular)
                .applying(.init(paletteColors: [color]))) else { return x }
        let s = img.size
        img.draw(in: NSRect(x: x, y: (bounds.height - s.height) / 2, width: s.width, height: s.height))
        return x + s.width
    }

    /// Notion çipi: yuvarlak köşeli renkli zemin, içinde metin. Sığmayan çip çizilmez.
    private func chip(_ text: String, fill: NSColor, ink: NSColor, x: CGFloat, symbolName: String? = nil) -> CGFloat {
        let f = Self.font(10, .medium)
        let a = NSAttributedString(string: text, attributes: [.font: f, .foregroundColor: ink])
        let tw = ceil(a.size().width)
        let iconW: CGFloat = symbolName == nil ? 0 : (f.pointSize + 3)
        let h = ceil(f.ascender - f.descender) + 4
        let w = tw + 12 + iconW
        let r = NSRect(x: x, y: (bounds.height - h) / 2, width: w, height: h)
        guard r.maxX <= bounds.width - 4 || x <= 8 else { return .greatestFiniteMagnitude }
        fill.setFill()
        NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        var tx = x + 6
        if let symbolName { tx = symbol(symbolName, size: f.pointSize - 1, color: ink, x: tx) + 3 }
        a.draw(at: NSPoint(x: tx, y: r.minY + 2))
        return r.maxX
    }

    override func draw(_ dirtyRect: NSRect) {
        let x0: CGFloat = 8
        switch content {
        case .empty:
            return
        case let .title(t, emoji, hasBody):
            var x = x0
            if let emoji, !emoji.isEmpty {
                let f = Self.font(12)
                let a = NSAttributedString(string: emoji, attributes: [.font: f])
                let s = a.size()
                a.draw(at: NSPoint(x: x + (18 - s.width) / 2, y: (bounds.height - s.height) / 2))
                x += 18
            } else {
                x = symbol(hasBody ? "doc.text" : "doc", size: (12 * Theme.zoomScale).rounded(),
                           color: NSColor(Theme.inkFaint), x: x + 2)
                x = max(x, x0 + 18)
            }
            line(t, font: Self.font(13, .medium), color: NSColor(Theme.ink), x: x + 8)
        case let .text(t):
            line(t, font: Self.font(13), color: NSColor(Theme.inkSecondary), x: x0)
        case let .chips(list):
            var x = x0
            for c in list {
                x = chip(c.text, fill: NSColor(c.color.fill), ink: NSColor(c.color.text), x: x) + 4
                if x >= bounds.width { break }
            }
        case let .rating(t, strong):
            let color = NSColor(strong ? Theme.ink : Theme.inkSecondary)
            let x = symbol("star.fill", size: (10 * Theme.zoomScale).rounded(), color: color, x: x0)
            line(t, font: NSFont.monospacedDigitSystemFont(ofSize: (12 * Theme.zoomScale).rounded(), weight: .semibold),
                 color: color, x: x + 3)
        case let .status(t, sym):
            _ = chip(t, fill: NSColor(NotionColorName.default.fill), ink: NSColor(Theme.ink), x: x0, symbolName: sym)
        }
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let run: (() -> Void)?
    init(title: String, run: (() -> Void)?) {
        self.run = run
        super.init(title: title, action: run == nil ? nil : #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run?() }
}

/// Tablo: tıklanınca ilk yanıtlayıcı olur (ok tuşları), sağ tıkta satırı da seçili gösterir.
final class NotionNSTable: NSTableView {
    override var acceptsFirstResponder: Bool { true }
}

/// Başlık: Notion gibi zemin rengiyle düz, alt çizgili; sütun adının önünde alan türü simgesi.
final class NotionHeaderView: NSTableHeaderView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        super.draw(dirtyRect)
        NSColor(Theme.rule).setFill()
        NSRect(x: dirtyRect.minX, y: bounds.maxY - 1, width: dirtyRect.width, height: 1).fill()
    }
}

final class NotionHeaderCell: NSTableHeaderCell {
    private var symbol: String = ""

    convenience init(title: String, symbol: String) {
        self.init(textCell: title)
        self.symbol = symbol
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        NSColor.windowBackgroundColor.setFill()
        cellFrame.fill()
        // Sağ kenarda ince ayırıcı (ızgarayla aynı).
        NSColor(Theme.rule).setFill()
        NSRect(x: cellFrame.maxX - 1, y: cellFrame.minY + 4, width: 1, height: cellFrame.height - 8).fill()
        drawInterior(withFrame: cellFrame, in: controlView)
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        let size = (NSFont.preferredFont(forTextStyle: .footnote).pointSize * Theme.zoomScale).rounded()
        let font = NSFont.systemFont(ofSize: size, weight: .medium)
        let color = NSColor(Theme.inkSecondary)
        var x = cellFrame.minX + 8
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular)) {
            let tinted = img.tinted(NSColor(Theme.inkFaint))
            let s = tinted.size
            tinted.draw(in: NSRect(x: x, y: cellFrame.midY - s.height / 2, width: s.width, height: s.height))
            x += s.width + 5
        }
        let text = NSAttributedString(string: stringValue, attributes: [.font: font, .foregroundColor: color])
        let h = text.size().height
        text.draw(with: NSRect(x: x, y: cellFrame.midY - h / 2, width: max(0, cellFrame.maxX - x - 20), height: h),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    override func drawSortIndicator(withFrame cellFrame: NSRect, in controlView: NSView, ascending: Bool, priority: Int) {
        guard priority == 0 else { return }
        super.drawSortIndicator(withFrame: cellFrame, in: controlView, ascending: ascending, priority: priority)
    }
}

private extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        let img = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        img.isTemplate = false
        return img
    }
}

/// Alt satır: "Daha fazla yükle" (kalan varsa), "+ Yeni" ve sayı.
struct NotionTableFooter: View {
    var shown: Int
    var filtered: Int
    var total: Int
    var remaining: Int
    var onLoadMore: () -> Void
    var onNew: (() -> Void)?

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            if remaining > 0 {
                Button(action: onLoadMore) {
                    Label("Daha fazla yükle", systemImage: "arrow.down").labelStyle(.titleAndIcon)
                        .font(Theme.ui).foregroundStyle(Theme.inkSecondary)
                }
                .buttonStyle(.plain)
                .help("Sonraki \(min(remaining, NotionTableView.pageSize)) kayıt")
            }
            if let onNew {
                Button(action: onNew) {
                    Label("Yeni", systemImage: "plus").labelStyle(.titleAndIcon)
                        .font(Theme.ui).foregroundStyle(Theme.inkSecondary)
                }
                .buttonStyle(.plain)
                .help("Yeni kayıt")
            }
            Text(filtered == total ? "Sayı \(total)" : "Sayı \(filtered) / \(total)")
                .font(Theme.meta).foregroundStyle(Theme.inkFaint)
            if remaining > 0 {
                Text("· \(shown) gösteriliyor").font(Theme.meta).foregroundStyle(Theme.inkFaint)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
