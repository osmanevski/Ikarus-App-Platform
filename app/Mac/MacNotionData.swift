import SwiftUI

// Notion veri turu (20 Kas 2026): seçenek renkli çipler, adlı görünüm sekmeleri, alana göre
// gruplu pano ve zaman çizelgesi. Veri: koleksiyonun şema dosyası (`_sema.json`) → API
// `views` ve şema alanlarının `colors`'ı. Mantık `Shared/Model/NamedViews.swift`'te.


/// Sütun değerinin Notion gibi gösterimi: renk tablosu olan alanda renkli çip(ler), puan
/// yıldızla, kalanlar düz metin. Renk tablosu yoksa eski görünüş (durum çipi, nötr etiketler).
struct NotionFieldValue: View {
    var column: String
    var fields: NoteFields
    var layout: CollectionLayout
    var schema: [FieldSchema]
    var compact = false

    var field: FieldSchema? { schema.first { $0.label == column } }

    var body: some View {
        let v = fields[column] ?? ""
        // Boş değer de yer kaplar: EmptyView'e verilen genişlik yok sayılır, satır kayar.
        if v.isEmpty {
            Text(verbatim: "")
        } else if let f = field, !f.colors.isEmpty {
            let values = f.type == .multi
                ? v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : [v]
            FlowLayout(spacing: 4) {
                ForEach(values, id: \.self) { x in OptionChip(text: x, color: f.color(of: x) ?? .default) }
            }
        } else if column == layout.rating, let r = layout.ratingValue(fields) {
            RatingBadge(value: r)
        } else if column == layout.status {
            StatusChip(text: v)
        } else if layout.tags.contains(column) {
            NotionTagList(values: layout.tagValues(NoteFields([column: v])))
        } else {
            Text(v).font(compact ? Theme.meta : Theme.ui).foregroundStyle(compact ? Theme.inkSecondary : Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Görünüm seçimi

/// Sekmede seçili olan: şema dosyasının adlı görünümü ya da genel kip (galeri, durum panosu —
/// varsayılan değil, "+" menüsünden eklenir).
enum MacViewSelection: Hashable {
    case named(String)
    case generic(CollectionViewMode)

    var stored: String {
        switch self {
        case .named(let id): "v:\(id)"
        case .generic(let m): "m:\(m.rawValue)"
        }
    }
    init?(stored: String?) {
        guard let s = stored, s.count > 2 else { return nil }
        let body = String(s.dropFirst(2))
        if s.hasPrefix("v:") { self = .named(body) }
        else if s.hasPrefix("m:"), let m = CollectionViewMode(rawValue: body) { self = .generic(m) }
        else { return nil }
    }

    static func key(_ collection: String) -> String { "mac.namedView.\(collection)" }
    static func load(_ collection: String) -> MacViewSelection? {
        MacViewSelection(stored: UserDefaults.standard.string(forKey: key(collection)))
    }
    func save(_ collection: String) { UserDefaults.standard.set(stored, forKey: Self.key(collection)) }
}

/// Adlı görünüm sekmeleri (Notion'un görünüm çubuğu) + sonda genel görünümler menüsü.
struct NotionNamedTabs: View {
    var views: [NamedView]
    @Binding var selection: MacViewSelection

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            ForEach(views) { v in
                tab(v.name, symbol: v.layout.symbol, on: selection == .named(v.id)) { selection = .named(v.id) }
            }
            if case .generic(let m) = selection {
                tab(m.title, symbol: m.symbol, on: true) {}
            }
            Menu {
                ForEach(CollectionViewMode.allCases, id: \.self) { m in
                    Button { selection = .generic(m) } label: {
                        Label(m == .board ? "Durum panosu" : m.title, systemImage: m.symbol)
                    }
                }
            } label: {
                Image(systemName: "plus").font(Theme.f(.caption).weight(.semibold)).foregroundStyle(Theme.inkFaint)
                    .frame(width: 26, height: 32).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Başka görünüm: tablo, durum panosu, galeri")
        }
    }

    func tab(_ title: String, symbol: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(Theme.ui.weight(on ? .semibold : .regular))
                .foregroundStyle(on ? Theme.ink : Theme.inkSecondary)
                .lineLimit(1)
                .padding(.horizontal, Theme.Space.s)
                .frame(height: 32)
                .overlay(alignment: .bottom) { Rectangle().fill(on ? Theme.ink : Color.clear).frame(height: 2) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Gruplu pano

/// Alana göre gruplu pano (Platformlara Göre): sütun başında grubun renkli çipi ve sayısı,
/// kartta görünümün alanları. Çoklu seçimde kayıt her değerinin sütununda.
struct NotionGroupBoard: View {
    @Environment(MacNav.self) private var nav
    var key: String
    var groups: [NamedViewEngine.Group]
    var view: NamedView
    var engine: NamedViewEngine
    var layout: CollectionLayout
    var schema: [FieldSchema]

    var groupField: FieldSchema? { view.groupBy.flatMap(engine.field) }
    var cardColumns: [String] { engine.columns(view).filter { $0 != engine.titleLabel } }

    var body: some View {
        GeometryReader { g in
            let n = CGFloat(max(1, groups.count))
            let fit = (g.size.width - 4 - Theme.Space.m * (n - 1)) / n
            let w = min(420, max(240, fit))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Theme.Space.m) {
                    ForEach(groups) { lane($0, width: w) }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, Theme.Space.l)
            }
        }
    }

    func lane(_ group: NamedViewEngine.Group, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.s) {
                if let v = group.value, let f = groupField {
                    OptionChip(text: v, color: f.color(of: v) ?? .default)
                } else {
                    Text(group.title).font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                }
                Text("\(group.items.count)").font(Theme.meta).foregroundStyle(Theme.inkFaint)
                Spacer(minLength: 0)
            }
            .frame(height: 26)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.s) {
                    ForEach(group.items) { item in
                        Button { nav.openNote(item.ref, collection: key) } label: { card(item) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .padding(.bottom, Theme.Space.xl)
            }
        }
        .frame(width: width)
    }

    func card(_ item: NoteItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let e = item.emoji, !e.isEmpty { Text(e).font(Theme.f(.callout)) }
                Text(item.displayTitle).font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(3).multilineTextAlignment(.leading)
            }
            ForEach(cardColumns, id: \.self) { c in
                if !(item.fields[c] ?? "").isEmpty {
                    NotionFieldValue(column: c, fields: item.fields, layout: layout, schema: schema, compact: true)
                }
            }
        }
        .padding(Theme.Space.s + 2)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.sheet))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(nav.noteRef == item.ref ? Theme.accent : Theme.rule, lineWidth: nav.noteRef == item.ref ? 1.5 : Theme.hairline)
        }
        .shadow(color: .black.opacity(0.04), radius: 1, y: 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Zaman çizelgesi

/// Notion'un zaman çizelgesi (Kitap Okuma Planı): üstte ay şeridi, her kayıt kendi satırında
/// başlangıç–bitiş çubuğu; başlık çubuğun üstünde (dar çubukta sağında). Bugün ince çizgi.
struct NotionTimeline: View {
    @Environment(MacNav.self) private var nav
    var key: String
    var bars: [NamedViewEngine.Bar]
    var undated: Int
    var color: NotionColorName = .blue

    static let dayW: CGFloat = 7
    static let rowH: CGFloat = 34
    static var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = Locale(identifier: "tr_TR")
        return c
    }()

    /// Görünen aralık: ilk çubuğun ayının başından son çubuğun (ya da bugünün) ayının sonuna.
    var range: (start: Date, months: [Date], days: Int) {
        let today = NamedViewEngine.day(DayLogic.dayKey(for: Date())) ?? Date()
        let lo = bars.map(\.start).min() ?? today
        let hi = max(bars.map(\.end).max() ?? today, today)
        let c = Self.cal
        let first = c.date(from: c.dateComponents([.year, .month], from: min(lo, today)))!
        let lastMonth = c.date(from: c.dateComponents([.year, .month], from: hi))!
        let end = c.date(byAdding: .month, value: 2, to: lastMonth)!
        var months: [Date] = []
        var m = first
        while m < end { months.append(m); m = c.date(byAdding: .month, value: 1, to: m)! }
        let days = c.dateComponents([.day], from: first, to: end).day ?? 0
        return (first, months, days)
    }

    func x(_ d: Date, from start: Date) -> CGFloat {
        CGFloat(Self.cal.dateComponents([.day], from: start, to: d).day ?? 0) * Self.dayW
    }

    static let monthFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "tr_TR"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "LLL yyyy"
        return f
    }()

    var body: some View {
        let r = range
        let width = CGFloat(r.days) * Self.dayW
        let today = NamedViewEngine.day(DayLogic.dayKey(for: Date())) ?? Date()
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if undated > 0 {
                Text("Tarihsiz \(undated) kayıt çizelgede yok").font(Theme.meta).foregroundStyle(Theme.inkFaint)
                    .padding(.horizontal, Theme.Space.s)
            }
            if bars.isEmpty {
                Text("Tarihi olan kayıt yok").font(Theme.ui).foregroundStyle(Theme.inkFaint).padding(Theme.Space.s)
            } else {
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        ZStack(alignment: .topLeading) {
                            // Ay çizgileri ve adları
                            ForEach(r.months, id: \.self) { m in
                                let mx = x(m, from: r.start)
                                Rectangle().fill(Theme.rule).frame(width: Theme.hairline)
                                    .frame(height: 30 + CGFloat(bars.count) * Self.rowH + Theme.Space.l)
                                    .offset(x: mx)
                                Text(Self.monthFmt.string(from: m).capitalized(with: Locale(identifier: "tr_TR")))
                                    .font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                                    .offset(x: mx + 6, y: 6)
                                    .id(m)
                            }
                            Rectangle().fill(Theme.rule).frame(width: width, height: Theme.hairline).offset(y: 28)
                            // Bugün
                            let tx = x(today, from: r.start) + Self.dayW / 2
                            Rectangle().fill(Theme.today.opacity(0.7)).frame(width: 1.5)
                                .frame(height: CGFloat(bars.count) * Self.rowH + Theme.Space.l)
                                .offset(x: tx, y: 30)
                            Circle().fill(Theme.today).frame(width: 6, height: 6).offset(x: tx - 2.25, y: 26)
                            ForEach(Array(bars.enumerated()), id: \.element.id) { i, b in
                                bar(b, start: r.start).offset(y: 36 + CGFloat(i) * Self.rowH)
                            }
                        }
                        .frame(width: width, height: 40 + CGFloat(bars.count) * Self.rowH + Theme.Space.l, alignment: .topLeading)
                    }
                    .onAppear {
                        // Bugünün ayını göster (Notion "Bugün"e açılır).
                        let c = Self.cal
                        if let m = c.date(from: c.dateComponents([.year, .month], from: today)),
                           let prev = c.date(byAdding: .month, value: -2, to: m), r.months.contains(prev) {
                            proxy.scrollTo(prev, anchor: .leading)
                        }
                    }
                }
            }
        }
    }

    func bar(_ b: NamedViewEngine.Bar, start: Date) -> some View {
        let bx = x(b.start, from: start)
        let days = (Self.cal.dateComponents([.day], from: b.start, to: b.end).day ?? 0) + 1
        let bw = max(CGFloat(days) * Self.dayW, Self.dayW * 2)
        let on = nav.noteRef == b.item.ref
        return Button { nav.openNote(b.item.ref, collection: key) } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(color.fill)
                    .overlay {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(on ? Theme.accent : color.text.opacity(0.18), lineWidth: on ? 1.5 : Theme.hairline)
                    }
                    .overlay(alignment: .leading) {
                        if bw >= 120 { label(b).padding(.horizontal, 8) }
                    }
                    .frame(width: bw, height: 26)
                if bw < 120 { label(b) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: bx)
        .help("\(b.item.displayTitle): \(Self.span(b))")
    }

    func label(_ b: NamedViewEngine.Bar) -> some View {
        HStack(spacing: 5) {
            if let e = b.item.emoji, !e.isEmpty { Text(e).font(Theme.f(.caption)) }
            Text(b.item.displayTitle).font(Theme.caption.weight(.medium)).foregroundStyle(color.text).lineLimit(1)
                .fixedSize()
        }
    }

    static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "tr_TR"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    static func span(_ b: NamedViewEngine.Bar) -> String {
        b.start == b.end ? dayFmt.string(from: b.start) : "\(dayFmt.string(from: b.start)) – \(dayFmt.string(from: b.end))"
    }
}
