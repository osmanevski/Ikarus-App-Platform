import SwiftUI

// Telefonun koleksiyon sayfaları (21 Kas, Mac'tekinin telefona uyarlanmışı): Yer imleri bağlantı
// kartları + İkarus'a bıraktıkların, Ders Notları ders kartları. Liste satırı olarak yazılır
// (`CollectionScreen` içindeki `List`), kart görünümü `CardRowBackground` ile.

private let rowInsets = EdgeInsets(top: Theme.Space.s + 2, leading: Theme.edge + Theme.cardPad,
                                   bottom: Theme.Space.s + 2, trailing: Theme.edge + Theme.cardPad)

/// Bölüm başlığı satırı: ad + sayı.
struct ListSectionTitle: View {
    var title: String
    var count: Int? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Text(title).font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
            if let count { Text("\(count)").font(Theme.meta).foregroundStyle(Theme.inkFaint) }
        }
        .listRowInsets(EdgeInsets(top: Theme.Space.l, leading: Theme.edge + 2, bottom: Theme.Space.s, trailing: Theme.edge))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

// MARK: - Yer imleri

struct BookmarkRows: View {
    var items: [NoteItem]

    var links: [NoteItem] { items.filter { $0.group == nil && $0.url != nil && !$0.hasBody } }
    var dropped: [NoteItem] { items.filter { $0.group != nil || $0.hasBody } }

    var body: some View {
        if !links.isEmpty {
            ListSectionTitle(title: "Bağlantılar", count: links.count)
            ForEach(Array(links.enumerated()), id: \.element.id) { i, item in
                LinkRow(item: item)
                    .listRowInsets(rowInsets)
                    .listRowBackground(CardRowBackground(first: i == 0, last: i == links.count - 1))
                    .listRowSeparator(.hidden)
            }
        }
        if !dropped.isEmpty {
            ListSectionTitle(title: dropped.first?.group ?? "Notlar", count: dropped.count)
            ForEach(Array(dropped.enumerated()), id: \.element.id) { i, item in
                NavigationLink(value: NotesRoute.note(item.ref)) { DroppedRow(item: item) }
                    .listRowInsets(rowInsets)
                    .listRowBackground(CardRowBackground(first: i == 0, last: i == dropped.count - 1))
                    .listRowSeparator(.hidden)
            }
        }
        if items.isEmpty {
            NoticeView(title: "Yer imi yok")
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }
}

/// Bağlantı satırı: site simgesi, sayfa başlığı (Apple'ın bağlantı önizlemesi), alan adı.
/// Dokununca tarayıcıda açılır; uzun basış kopyalar.
struct LinkRow: View {
    @Environment(\.openURL) private var openURL
    var item: NoteItem
    @State private var meta: LinkPreview.Meta?

    var url: URL? { item.url.flatMap(URL.init(string:)) }

    var body: some View {
        Button { if let url { openURL(url) } } label: {
            HStack(spacing: Theme.Space.m) {
                Group {
                    if let img = meta?.icon {
                        Image(platform: img).resizable().interpolation(.high).scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    } else {
                        Image(systemName: LinkInfo.symbol(forURL: item.url ?? "")).foregroundStyle(Theme.inkSecondary)
                    }
                }
                .frame(width: 32, height: 32)
                .background(Theme.sunk, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(meta?.title ?? LinkInfo.title(item.url ?? item.title))
                        .font(Theme.noteTitle).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(LinkInfo.host(item.url ?? "") ?? "").font(Theme.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(Theme.f(.footnote).weight(.semibold)).foregroundStyle(Theme.inkFaint)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let url {
                Button("Aç", systemImage: "safari") { openURL(url) }
                ShareLink(item: url)
                Button("Bağlantıyı kopyala", systemImage: "doc.on.doc") { Clipboard.copy(url.absoluteString) }
            }
        }
        .task(id: item.url) { if let url { meta = await LinkPreview.shared.meta(for: url) } }
    }
}

/// "Sonra bakalım" diye bırakılan not: tür simgesi, başlık, tür · tarih · kaynak.
struct DroppedRow: View {
    var item: NoteItem
    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: LinkInfo.symbol(forKind: item.subtitle))
                .foregroundStyle(Theme.inkSecondary)
                .frame(width: 32, height: 32)
                .background(Theme.sunk, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayTitle).font(Theme.noteTitle).foregroundStyle(Theme.ink).lineLimit(2)
                Text([item.subtitle, item.url.flatMap { LinkInfo.host($0) }].compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
        }
    }
}

enum Clipboard {
    static func copy(_ s: String) {
        #if os(iOS)
        UIPasteboard.general.string = s
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        #endif
    }
}

// MARK: - Ders Notları

/// Her ders bir kart: başta ders (simge, ad, dönem · not · PDF), altında notları. Derse bağlı
/// olmayanlar "Diğer" başlığıyla en altta.
struct CourseRows: View {
    var items: [NoteItem]

    var body: some View {
        let g = CourseGroups(items)
        ForEach(Array(g.courses.enumerated()), id: \.element.id) { ci, c in
            if ci > 0 {
                Color.clear.frame(height: Theme.Space.s)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            NavigationLink(value: NotesRoute.note(c.page.ref)) { header(c) }
                .listRowInsets(EdgeInsets(top: Theme.Space.m, leading: Theme.edge + Theme.cardPad,
                                          bottom: Theme.Space.m, trailing: Theme.edge + Theme.cardPad))
                .listRowBackground(CardRowBackground(first: true, last: c.notes.isEmpty))
                .listRowSeparator(.hidden)
            ForEach(Array(c.notes.enumerated()), id: \.element.id) { i, n in
                NavigationLink(value: NotesRoute.note(n.ref)) {
                    Label(CourseGroups.shortTitle(n, course: c.page), systemImage: "doc.text")
                        .font(Theme.ui).foregroundStyle(Theme.ink2).lineLimit(2)
                }
                .listRowInsets(rowInsets)
                .listRowBackground(CardRowBackground(first: false, last: i == c.notes.count - 1))
                .listRowSeparator(.hidden)
            }
        }
        if !g.rest.isEmpty {
            ListSectionTitle(title: g.courses.isEmpty ? "Notlar" : "Diğer")
            ForEach(Array(g.rest.enumerated()), id: \.element.id) { i, n in
                NavigationLink(value: NotesRoute.note(n.ref)) { CollectionRow(item: n) }
                    .listRowInsets(rowInsets)
                    .listRowBackground(CardRowBackground(first: i == 0, last: i == g.rest.count - 1))
                    .listRowSeparator(.hidden)
            }
        }
    }

    func header(_ c: CourseGroups.Course) -> some View {
        HStack(spacing: Theme.Space.m) {
            PageIcon(emoji: c.page.emoji, symbol: "graduationcap")
            VStack(alignment: .leading, spacing: 2) {
                Text(c.page.displayTitle).font(Theme.noteTitle.weight(.semibold)).foregroundStyle(Theme.ink)
                let counts = CourseGroups.counts(c)
                Text([c.page.subtitle, counts.isEmpty ? nil : counts].compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
        }
    }
}

// MARK: - Tarih biçimleri (zaman çizelgesi, UTC gün)

extension DefterFormat {
    private static let utcMonth: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "tr_TR"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "LLLL yyyy"
        return f
    }()
    private static let utcDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "tr_TR"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "d MMM"
        return f
    }()
    static func monthTitle(_ d: Date) -> String { utcMonth.string(from: d).capitalized(with: Locale(identifier: "tr_TR")) }
    static func dateRange(_ a: Date, _ b: Date) -> String {
        a == b ? utcDay.string(from: a) : "\(utcDay.string(from: a)) – \(utcDay.string(from: b))"
    }
}
