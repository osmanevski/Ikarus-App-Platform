import Foundation

// Adlı görünümler (Notion veri turu, 20 Kas 2026): koleksiyonun şema dosyasından
// (`Koleksiyonlar/<Ad>/_sema.json`, sunucu `koleksiyon_sema.py`) gelen "Okunacak Kitaplar",
// "Platformlara Göre", "Kitap Okuma Planı" gibi görünümler. Görünüm = ad + süzgeç + sıralama +
// düzen (tablo · gruplu pano · zaman çizelgesi). Süzgeç ve sıralama istemcide uygulanır: sekme
// değişimi anında, düzenleme sonrası yeniden yükleme gerekmeden.

public enum NamedViewLayout: String, Codable, Sendable {
    case table, board, timeline
    public var symbol: String {
        switch self {
        case .table: "tablecells"
        case .board: "rectangle.split.3x1"
        case .timeline: "chart.bar.xaxis"
        }
    }
}

public struct NamedViewRule: Codable, Hashable, Sendable {
    public enum Op: String, Codable, Sendable {
        case `is`, isNot = "is_not", contains, notContains = "not_contains", empty, notEmpty = "not_empty"
    }
    public var field: String
    public var op: Op
    public var value: String?
    public init(field: String, op: Op, value: String? = nil) { self.field = field; self.op = op; self.value = value }
}

public struct NamedViewFilter: Codable, Hashable, Sendable {
    public enum Match: String, Codable, Sendable { case all, any }
    public var match: Match
    public var rules: [NamedViewRule]
    public init(match: Match, rules: [NamedViewRule]) { self.match = match; self.rules = rules }
}

public struct NamedViewSort: Codable, Hashable, Sendable {
    public enum Direction: String, Codable, Sendable { case asc, desc }
    public var field: String
    public var dir: Direction
    public init(field: String, dir: Direction = .asc) { self.field = field; self.dir = dir }
}

public struct NamedViewTimeline: Codable, Hashable, Sendable {
    public var start: String
    public var end: String?
    public init(start: String, end: String? = nil) { self.start = start; self.end = end }
}

public struct NamedView: Codable, Hashable, Sendable, Identifiable {
    /// Başlık alanının anahtarı (şemada yok, kaydın kendi başlığı).
    public static let titleKey = "title"

    public var id: String
    public var name: String
    public var layout: NamedViewLayout
    public var properties: [String]
    public var filter: NamedViewFilter?
    public var sort: [NamedViewSort]
    public var groupBy: String?
    public var hideEmptyGroups: Bool
    public var timeline: NamedViewTimeline?

    enum CodingKeys: String, CodingKey {
        case id, name, layout, properties, filter, sort, timeline
        case groupBy = "group_by", hideEmptyGroups = "hide_empty_groups"
    }

    public init(id: String, name: String, layout: NamedViewLayout, properties: [String] = [Self.titleKey],
                filter: NamedViewFilter? = nil, sort: [NamedViewSort] = [], groupBy: String? = nil,
                hideEmptyGroups: Bool = false, timeline: NamedViewTimeline? = nil) {
        self.id = id; self.name = name; self.layout = layout; self.properties = properties
        self.filter = filter; self.sort = sort; self.groupBy = groupBy
        self.hideEmptyGroups = hideEmptyGroups; self.timeline = timeline
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? name
        layout = (try? c.decode(NamedViewLayout.self, forKey: .layout)) ?? .table
        properties = (try? c.decodeIfPresent([String].self, forKey: .properties)) ?? [Self.titleKey]
        filter = try? c.decodeIfPresent(NamedViewFilter.self, forKey: .filter)
        sort = (try? c.decodeIfPresent([NamedViewSort].self, forKey: .sort)) ?? []
        groupBy = try? c.decodeIfPresent(String.self, forKey: .groupBy)
        hideEmptyGroups = (try? c.decodeIfPresent(Bool.self, forKey: .hideEmptyGroups)) ?? false
        timeline = try? c.decodeIfPresent(NamedViewTimeline.self, forKey: .timeline)
        if layout == .board, groupBy == nil { layout = .table }
        if layout == .timeline, timeline == nil { layout = .table }
    }
}

// MARK: - Uygulama

/// Görünümü kayıtlara uygular. Alanlar şema anahtarıyla anılır; değer kaydın görüntü alanından
/// (`fields[etiket]`) okunur — çoklu seçim ", " ile ayrılmış.
public struct NamedViewEngine: Sendable {
    public var schema: [FieldSchema]
    /// Tablonun ilk sütununun adı (Kitaplar, Film): başlık alanının etiketi.
    public var titleLabel: String

    public init(schema: [FieldSchema], titleLabel: String) {
        self.schema = schema; self.titleLabel = titleLabel
    }

    public func field(_ key: String) -> FieldSchema? { schema.first { $0.key == key } }

    /// Alan anahtarı → sütun etiketi (başlık için tablonun ilk sütunu).
    public func label(_ key: String) -> String? {
        key == NamedView.titleKey ? titleLabel : field(key)?.label
    }

    /// Görünümün sütunları (etiketle), bilinmeyen alan atlanır.
    public func columns(_ view: NamedView) -> [String] {
        var out: [String] = []
        for p in view.properties { if let l = label(p), !out.contains(l) { out.append(l) } }
        if !out.contains(titleLabel) { out.insert(titleLabel, at: 0) }
        return out
    }

    public func raw(_ item: NoteItem, _ key: String) -> String {
        if key == NamedView.titleKey { return item.title }
        guard let l = field(key)?.label else { return "" }
        return item.fields[l] ?? ""
    }

    public func values(_ item: NoteItem, _ key: String) -> [String] {
        let v = raw(item, key)
        guard !v.isEmpty else { return [] }
        if field(key)?.type == .multi {
            return v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return [v]
    }

    static func same(_ a: String, _ b: String) -> Bool { TurkishText.fold(a) == TurkishText.fold(b) }

    func matches(_ item: NoteItem, _ r: NamedViewRule) -> Bool {
        let vs = values(item, r.field)
        let want = r.value ?? ""
        switch r.op {
        case .empty: return vs.isEmpty
        case .notEmpty: return !vs.isEmpty
        case .is: return vs.contains { Self.same($0, want) }
        case .isNot: return !vs.contains { Self.same($0, want) }
        case .contains:
            return field(r.field)?.type == .multi ? vs.contains { Self.same($0, want) }
                : vs.contains { TurkishText.contains($0, want) }
        case .notContains:
            return field(r.field)?.type == .multi ? !vs.contains { Self.same($0, want) }
                : !vs.contains { TurkishText.contains($0, want) }
        }
    }

    public func filter(_ items: [NoteItem], _ f: NamedViewFilter?) -> [NoteItem] {
        guard let f, !f.rules.isEmpty else { return items }
        return items.filter { i in
            f.match == .all ? f.rules.allSatisfy { matches(i, $0) } : f.rules.contains { matches(i, $0) }
        }
    }

    /// Notion'un sıralaması: seçim alanı seçenek sırasıyla, sayı sayıca, tarih ve metin sözlükçe;
    /// boş değerler her iki yönde de sonda; eşitlikte özgün sıra.
    public func sorted(_ items: [NoteItem], _ sorts: [NamedViewSort]) -> [NoteItem] {
        guard !sorts.isEmpty else { return items }
        let tr = Locale(identifier: "tr_TR")
        func compare(_ a: NoteItem, _ b: NoteItem, _ s: NamedViewSort) -> ComparisonResult {
            let x = raw(a, s.field), y = raw(b, s.field)
            if x.isEmpty || y.isEmpty { return x.isEmpty == y.isEmpty ? .orderedSame : (x.isEmpty ? .orderedDescending : .orderedAscending) }
            var r: ComparisonResult
            let f = field(s.field)
            switch f?.type {
            case .number?:
                let p = Double(x.replacingOccurrences(of: ",", with: ".")) ?? 0
                let q = Double(y.replacingOccurrences(of: ",", with: ".")) ?? 0
                r = p == q ? .orderedSame : (p < q ? .orderedAscending : .orderedDescending)
            case .select?, .multi?:
                let opts = f?.options ?? []
                let i = opts.firstIndex(of: values(a, s.field).first ?? "") ?? Int.max
                let j = opts.firstIndex(of: values(b, s.field).first ?? "") ?? Int.max
                r = i == j ? x.compare(y, options: [.caseInsensitive], locale: tr) : (i < j ? .orderedAscending : .orderedDescending)
            default:
                r = x.compare(y, options: [.caseInsensitive, .numeric], locale: tr)
            }
            if s.dir == .desc {
                r = r == .orderedAscending ? .orderedDescending : (r == .orderedDescending ? .orderedAscending : .orderedSame)
            }
            return r
        }
        return items.enumerated().sorted { a, b in
            for s in sorts {
                let r = compare(a.element, b.element, s)
                if r != .orderedSame { return r == .orderedAscending }
            }
            return a.offset < b.offset
        }.map(\.element)
    }

    public func apply(_ view: NamedView, to items: [NoteItem]) -> [NoteItem] {
        sorted(filter(items, view.filter), view.sort)
    }

    // MARK: Pano

    public struct Group: Hashable, Sendable, Identifiable {
        public var title: String
        public var value: String?
        public var items: [NoteItem]
        public var id: String { value ?? "\u{0}" }
    }

    /// Gruplu pano: çoklu seçimde kayıt her değerinin grubunda görünür (Notion gibi). Grup sırası
    /// seçenek sırası, sonra görülen değerler; değersizler en sonda "<Alan> yok".
    public func groups(_ items: [NoteItem], by key: String, hideEmpty: Bool) -> [Group] {
        var order = field(key)?.options ?? []
        for i in items { for v in values(i, key) where !order.contains(v) { order.append(v) } }
        var out = order.map { v in Group(title: v, value: v, items: items.filter { values($0, key).contains(v) }) }
        if hideEmpty { out.removeAll { $0.items.isEmpty } }
        let none = items.filter { values($0, key).isEmpty }
        if !none.isEmpty { out.append(Group(title: "\(label(key) ?? key) yok", value: nil, items: none)) }
        return out
    }

    // MARK: Zaman çizelgesi

    public struct Bar: Hashable, Sendable, Identifiable {
        public var item: NoteItem
        public var start: Date
        /// Son gün (dahil); tek günlük kayıtta başlangıçla aynı.
        public var end: Date
        public var id: String { item.ref }
    }

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    public static func day(_ s: String) -> Date? { dayFormat.date(from: String(s.prefix(10))) }

    /// Başlangıç tarihi olan kayıtlar (bitiş başlangıçtan önceyse yok sayılır) ve tarihsizlerin sayısı.
    public func bars(_ items: [NoteItem], _ t: NamedViewTimeline) -> (bars: [Bar], undated: Int) {
        var bars: [Bar] = []
        var undated = 0
        for i in items {
            guard let s = Self.day(raw(i, t.start)) else { undated += 1; continue }
            var e = t.end.flatMap { Self.day(raw(i, $0)) } ?? s
            if e < s { e = s }
            bars.append(Bar(item: i, start: s, end: e))
        }
        return (bars, undated)
    }
}

// MARK: - Seçenek renkleri

/// Notion'un seçenek renk adları (`default`, `gray`, … `red`); bilinmeyen ad `default`.
public enum NotionColorName: String, CaseIterable, Sendable {
    case `default`, gray, brown, orange, yellow, green, blue, purple, pink, red
    public init(_ s: String?) { self = NotionColorName(rawValue: s ?? "") ?? .default }
}

public extension FieldSchema {
    /// Değerin seçenek rengi; alanın renk tablosu yoksa nil (çip değil düz metin/eski çip).
    func color(of value: String) -> NotionColorName? {
        guard !colors.isEmpty else { return nil }
        return NotionColorName(colors[value])
    }
}
