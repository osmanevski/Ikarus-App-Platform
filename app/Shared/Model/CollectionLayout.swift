import Foundation

/// Tablo koleksiyonunun (Filmler, Kitaplar, Şiirler) satır düzeni: hangi sütun puan, hangisi durum,
/// hangileri çok değerli etiket. Notion'daki gibi alanlar görünsün diye; sütun adlarından çıkarılır,
/// koleksiyona özel kod yazılmaz.
public struct CollectionLayout: Sendable, Equatable {
    public var columns: [String]
    public var title: String?
    public var rating: String?
    public var status: String?
    /// Virgülle ayrılmış çok değerli sütunlar (Tür, Platformlar): çip olarak.
    public var tags: [String]
    /// Kalan kısa alanlar (Yıl, Yönetmen, Yazar…): tek satır, `·` ile.
    public var meta: [String]

    public init(columns: [String]) {
        self.columns = columns
        title = columns.first
        let rest = Array(columns.dropFirst())
        let fold = Self.fold
        let r = rest.first { fold($0).contains("puan") }
        let st = rest.first { fold($0) == "durum" }
        let tagWords = ["platform", "tur", "etiket", "kategori"]
        let tg = rest.filter { c in c != r && c != st && tagWords.contains { fold(c).hasPrefix($0) } }
        // Uzun serbest metin sütunları (Kaynak) satırda yer kaplamasın.
        let longWords = ["kaynak", "not", "aciklama", "tarihler"]
        meta = rest.filter { c in c != r && c != st && !tg.contains(c) && !longWords.contains { fold(c).hasPrefix($0) } }
        rating = r; status = st; tags = tg
    }

    public func metaLine(_ f: NoteFields) -> String {
        meta.compactMap { f[$0] }.joined(separator: " · ")
    }

    public func tagValues(_ f: NoteFields) -> [String] {
        tags.flatMap { c in (f[c] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            .filter { !$0.isEmpty }
    }

    public func ratingValue(_ f: NoteFields) -> Double? {
        guard let r = rating, let v = f[r] else { return nil }
        return Double(v.replacingOccurrences(of: ",", with: "."))
    }

    // MARK: Etiket süzgeci (Platformlar, Tür)

    /// Bir etiket sütunundaki değerler, sıklık sırasıyla (eşitlikte alfabetik).
    public func values(of column: String, in items: [NoteItem]) -> [String] {
        var count: [String: Int] = [:]
        for i in items {
            for v in (i.fields[column] ?? "").split(separator: ",") {
                let t = v.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { count[t, default: 0] += 1 }
            }
        }
        let tr = Locale(identifier: "tr_TR")
        return count.sorted { a, b in
            a.value != b.value ? a.value > b.value : a.key.compare(b.key, locale: tr) == .orderedAscending
        }.map(\.key)
    }

    /// Değerlerden herhangi birini taşıyanlar (boş küme = süzgeç yok).
    public func filter(_ items: [NoteItem], column: String, anyOf wanted: Set<String>) -> [NoteItem] {
        guard !wanted.isEmpty else { return items }
        return items.filter { i in
            (i.fields[column] ?? "").split(separator: ",").contains { wanted.contains($0.trimmingCharacters(in: .whitespaces)) }
        }
    }

    // MARK: Sıralama

    public enum Sort: String, CaseIterable, Sendable, Identifiable {
        case natural, rating, year, title
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .natural: "Varsayılan"
            case .rating: "Puan (yüksekten)"
            case .year: "Yıl (yeniden)"
            case .title: "Ad (A–Z)"
            }
        }
    }

    public var yearColumn: String? {
        columns.dropFirst().first { Self.fold($0) == "yil" }
    }

    /// Türkçe katlama: büyük/küçük ve aksan duyarsız; ı/İ aksan sayılmadığı için ayrıca i'ye indirilir.
    static func fold(_ s: String) -> String {
        s.replacingOccurrences(of: "I", with: "ı").replacingOccurrences(of: "İ", with: "i")
            .lowercased(with: Locale(identifier: "tr_TR"))
            .replacingOccurrences(of: "ı", with: "i")
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "tr_TR"))
    }

    public var sorts: [Sort] {
        var out: [Sort] = [.natural]
        if rating != nil { out.append(.rating) }
        if yearColumn != nil { out.append(.year) }
        out.append(.title)
        return out
    }

    /// Kararlı sıralama; değeri olmayanlar sonda, eşitlikte özgün sıra korunur.
    public func sorted(_ items: [NoteItem], by sort: Sort) -> [NoteItem] {
        let tr = Locale(identifier: "tr_TR")
        let indexed = Array(items.enumerated())
        func num(_ i: NoteItem, _ col: String?) -> Double? {
            guard let col, let v = i.fields[col] else { return nil }
            return Double(v.prefix(4)) ?? Double(v.replacingOccurrences(of: ",", with: "."))
        }
        func byNumber(_ col: String?) -> [NoteItem] {
            indexed.sorted { a, b in
                switch (num(a.element, col), num(b.element, col)) {
                case let (x?, y?) where x != y: return x > y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.offset < b.offset
                }
            }.map(\.element)
        }
        switch sort {
        case .natural: return items
        case .rating: return byNumber(rating)
        case .year: return byNumber(yearColumn)
        case .title:
            return indexed.sorted { a, b in
                let r = a.element.title.compare(b.element.title, options: [.caseInsensitive], locale: tr)
                return r == .orderedSame ? a.offset < b.offset : r == .orderedAscending
            }.map(\.element)
        }
    }
}

// MARK: - Alan türü simgesi (Notion tablosunun sütun başlığı)

/// Sütunun Notion'daki tür simgesi: Aa başlık, seçim, metin, sayı, tarih, çoklu seçim.
/// Şema varsa (düzenlenebilir koleksiyon) türü oradan, yoksa (ayna tablosu) düzenden çıkarılır.
public enum FieldGlyph {
    public static let title = "textformat"
    public static let select = "chevron.down.circle"
    public static let text = "text.alignleft"
    public static let number = "number"
    public static let date = "calendar"
    public static let multi = "list.bullet"

    public static func symbol(column: String, layout: CollectionLayout, schema: [FieldSchema] = []) -> String {
        if column == layout.title { return title }
        if let f = schema.first(where: { $0.label == column }) {
            switch f.type {
            case .text: return text
            case .number: return number
            case .select: return select
            case .multi: return multi
            case .date: return date
            }
        }
        if column == layout.status { return select }
        if column == layout.rating || column == layout.yearColumn { return number }
        if layout.tags.contains(column) { return multi }
        let f = CollectionLayout.fold(column)
        if f.contains("tarih") { return date }
        if f.contains("sayi") { return number }
        return text
    }
}
