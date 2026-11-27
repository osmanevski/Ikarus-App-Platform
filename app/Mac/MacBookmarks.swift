import SwiftUI
import AppKit
import LinkPresentation

// MARK: - Yer imleri

/// Yer imleri: Notion'daki bağlantılar kart olarak (başlık ve simge Apple'ın bağlantı önizlemesinden),
/// altında Osman'ın "sonra bakalım" diye İkarus'a bıraktıkları (vault gelen kutusu) liste olarak.
struct MacBookmarksView: View {
    @Environment(MacNav.self) private var nav
    var key: String
    var items: [NoteItem]
    var actions: (NoteItem) -> AnyView

    var links: [NoteItem] { items.filter { $0.group == nil && $0.url != nil && !$0.hasBody } }
    var dropped: [NoteItem] { items.filter { $0.group != nil || $0.hasBody } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                if !links.isEmpty {
                    section("Bağlantılar", count: links.count)
                    EqualRowsGrid(items: links, minWidth: 230) { MacLinkCard(item: $0) }
                }
                if !dropped.isEmpty {
                    section(dropped.first?.group ?? "Notlar", count: dropped.count)
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(dropped) { droppedRow($0) }
                    }
                }
                if items.isEmpty {
                    NoticeView(title: "Yer imi yok", message: "Notion'daki Yer imleri sayfası ve vault'ta 📥 000-Inbox burada görünür.")
                }
            }
            .padding(2)
            .padding(.top, Theme.Space.s)
            .padding(.bottom, Theme.Space.xl)
        }
    }

    func section(_ title: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Text(title).font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
            Text("\(count)").font(Theme.meta).foregroundStyle(Theme.inkFaint)
        }
    }

    func droppedRow(_ item: NoteItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Button { nav.openNote(item.ref, collection: key) } label: {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                    Image(systemName: LinkInfo.symbol(forKind: item.subtitle))
                        .font(Theme.f(.callout)).foregroundStyle(Theme.inkFaint).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.displayTitle).font(Theme.ui.weight(.medium)).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text([item.subtitle, item.url.flatMap { LinkInfo.host($0) }].compactMap { $0 }.joined(separator: " · "))
                            .font(Theme.meta).foregroundStyle(Theme.inkFaint).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let s = item.url, let u = URL(string: s) {
                Button { NSWorkspace.shared.open(u) } label: { Image(systemName: "arrow.up.right.square") }
                    .buttonStyle(.borderless).foregroundStyle(Theme.inkSecondary)
                    .help("Kaynağı aç")
            }
        }
        .padding(.horizontal, Theme.Space.s)
        .padding(.vertical, NotionMetrics.rowPadV)
        .background(nav.noteRef == item.ref ? Theme.accentSoft.opacity(0.6) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .contextMenu { actions(item) }
    }
}

/// Bir bağlantı kartı: site simgesi, başlık, alan adı. Tıklayınca tarayıcıda açılır.
struct MacLinkCard: View {
    var item: NoteItem
    @State private var meta: LinkPreview.Meta?
    @State private var hover = false

    var url: URL? { item.url.flatMap(URL.init(string:)) }

    var body: some View {
        Button { if let url { NSWorkspace.shared.open(url) } } label: {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                icon
                VStack(alignment: .leading, spacing: 3) {
                    Text(meta?.title ?? LinkInfo.title(item.url ?? item.title))
                        .font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                        .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                    Text(LinkInfo.host(item.url ?? "") ?? "")
                        .font(Theme.meta).foregroundStyle(Theme.inkFaint).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.cardPad)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .card()
            .opacity(hover ? 0.88 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(item.url ?? "")
        .contextMenu {
            if let url {
                Button("Tarayıcıda aç") { NSWorkspace.shared.open(url) }
                Button("Bağlantıyı kopyala") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
        }
        .task(id: item.url) { if let url { meta = await LinkPreview.shared.meta(for: url) } }
    }

    @ViewBuilder var icon: some View {
        Group {
            if let img = meta?.icon {
                Image(platform: img).resizable().interpolation(.high).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else {
                Image(systemName: LinkInfo.symbol(forURL: item.url ?? ""))
                    .font(.system(size: 15)).foregroundStyle(Theme.inkSecondary)
            }
        }
        .frame(width: 28, height: 28)
        .background(Theme.sunk, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// Kartları satır satır dizer; bir satırdaki kartlar o satırın en uzunu kadar boy alır
/// (LazyVGrid her kartı kendi boyunda bırakıyordu, satırlar dişli görünüyordu).
struct EqualRowsGrid<Item: Identifiable, Content: View>: View {
    var items: [Item]
    var minWidth: CGFloat
    var spacing: CGFloat = Theme.Space.m
    @ViewBuilder var content: (Item) -> Content
    @State private var width: CGFloat = 0

    var columns: Int { max(1, Int((width + spacing) / (minWidth + spacing))) }

    var body: some View {
        let n = columns
        let rows = stride(from: 0, to: items.count, by: n).map { Array(items[$0..<min($0 + n, items.count)]) }
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(rows[r]) { content($0).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
                    ForEach(0..<(n - rows[r].count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}
