import Foundation
import CoreGraphics

// Mac arayüzünün saf mantığı: görünümden bağımsız, testte (DefterTests) derlenir.

/// Pencere genişliğine göre düzen kararları. Mac penceresi yataydır: yer varken
/// sütunlar yan yana durur, daralınca birleşir; hiçbir şey sayfa olarak itilmez.
public enum MacLayout {
    public static let sidebarWidth: CGFloat = 236
    /// Ay takvimi ve en uzun koleksiyon adı ("Şiir Defteri", "Ders Notları") sığsın.
    public static let sidebarMin: CGFloat = 220
    public static let askWidth: CGFloat = 372
    public static let minWindow = CGSize(width: 1080, height: 680)
    public static let defaultWindow = CGSize(width: 1440, height: 900)

    /// Gün çalışma alanı: 2 = ana sütun (özet, yazı, kayıtlar) · çizelge; 1 = hepsi tek sütun.
    /// Üç eşit sütun gözü bölüyordu: önce okunan tek bir ana sütun var, çizelge yanında ikincil.
    public static func dayColumns(_ width: CGFloat) -> Int {
        width >= 760 ? 2 : 1
    }

    /// Gün'de çizelge sütunu: iki sabit genişlik (dar pencerede 360, genişte 420). Orana bağlıyken
    /// kenar çubuğu kayarken her karede değişip harita ve saat ızgarasını yeniden boyutluyordu.
    public static func timelineWidth(_ width: CGFloat) -> CGFloat { width >= 1150 ? 420 : 360 }

    /// Koleksiyonda okuma bölmesi listeyle yan yana sığıyor mu?
    public static func readerBeside(_ width: CGFloat) -> Bool { width >= 760 }
}

/// Günlük akışının yan sütunu: yüklenen günlerde en çok geçen kişi, yer ve etiketler.
public struct JournalFacets: Equatable, Sendable {
    public struct Facet: Equatable, Sendable, Identifiable {
        public var name: String
        public var count: Int
        public var id: String { name }
        public init(name: String, count: Int) { self.name = name; self.count = count }
    }
    public var kisiler: [Facet] = []
    public var yerler: [Facet] = []
    public var etiketler: [Facet] = []

    public static func build(_ days: [JournalDay], limit: Int = 10) -> JournalFacets {
        JournalFacets(kisiler: top(days.map(\.kisiler), limit),
                      yerler: top(days.map(\.yerler), limit),
                      etiketler: top(days.map(\.etiketler), limit))
    }

    /// Çoktan aza; eşitlikte Türkçe alfabe sırası.
    static func top(_ lists: [[String]], _ limit: Int) -> [Facet] {
        var count: [String: Int] = [:]
        for l in lists { for v in Set(l) where !v.isEmpty { count[v, default: 0] += 1 } }
        let tr = Locale(identifier: "tr_TR")
        return count.sorted { a, b in
            a.value != b.value ? a.value > b.value : a.key.compare(b.key, locale: tr) == .orderedAscending
        }.prefix(limit).map { Facet(name: $0.key, count: $0.value) }
    }
}

/// Günlük akışının süzgeci: metin + seçili kişi / yer / etiket (hepsi birden sağlanmalı).
public struct JournalFilter: Equatable, Sendable {
    public var text = ""
    public var kisiler: Set<String> = []
    public var yerler: Set<String> = []
    public var etiketler: Set<String> = []
    public init() {}

    public var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespaces).isEmpty && kisiler.isEmpty && yerler.isEmpty && etiketler.isEmpty
    }

    public func matches(_ d: JournalDay) -> Bool {
        guard kisiler.isSubset(of: d.kisiler), yerler.isSubset(of: d.yerler), etiketler.isSubset(of: d.etiketler) else { return false }
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        let hay = ([d.ozet ?? "", DefterFormat.dayTitleWithYear(d.day)] + d.kisiler + d.yerler + d.etiketler).joined(separator: " ")
        return TurkishText.contains(hay, q)
    }

    public func apply(_ days: [JournalDay]) -> [JournalDay] { isEmpty ? days : days.filter(matches) }
}

/// Mac tablosu: sütun başlığına tıklayınca sıralar. Sayılar sayı gibi, metin Türkçe alfabeyle;
/// boş değerler her yönde sonda, eşitlikte özgün sıra korunur.
public enum MacTableSort {
    public static func sorted(_ items: [NoteItem], column: String, isTitle: Bool, ascending: Bool) -> [NoteItem] {
        let tr = Locale(identifier: "tr_TR")
        func value(_ i: NoteItem) -> String { (isTitle ? i.title : i.fields[column] ?? "").trimmingCharacters(in: .whitespaces) }
        func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
        return items.enumerated().sorted { a, b in
            let x = value(a.element), y = value(b.element)
            if x.isEmpty != y.isEmpty { return !x.isEmpty }
            if let nx = number(x), let ny = number(y), nx != ny { return ascending ? nx < ny : nx > ny }
            let r = x.compare(y, options: [.caseInsensitive], locale: tr)
            if r == .orderedSame { return a.offset < b.offset }
            return ascending ? r == .orderedAscending : r == .orderedDescending
        }.map(\.element)
    }
}

/// Mac penceresinde bir "sayfa": bölüm, açık koleksiyon / not ve (Gün'de) gösterilen gün.
public struct MacPlace: Equatable, Sendable {
    public var section: String
    public var collection: String?
    public var noteRef: String?
    public var day: String?
    public init(section: String, collection: String? = nil, noteRef: String? = nil, day: String? = nil) {
        self.section = section; self.collection = collection; self.noteRef = noteRef; self.day = day
    }
}

/// Geri düğmesinin geçmişi. Aynı koleksiyonda listeden nota geçmek ayrı adım sayılmaz
/// (sayfa koleksiyonu ilk notu kendiliğinden açar; geri dönünce yine açardı).
public struct MacHistory: Equatable, Sendable {
    public private(set) var back: [MacPlace] = []
    public static let limit = 50
    public init() {}

    public var canGoBack: Bool { !back.isEmpty }

    public mutating func moved(from old: MacPlace, to new: MacPlace) {
        guard old != new else { return }
        if old.section == "notes", new.section == "notes", old.collection != nil,
           old.collection == new.collection, old.noteRef == nil { return }
        back.append(old)
        if back.count > Self.limit { back.removeFirst(back.count - Self.limit) }
    }

    /// Şu anki sayfadan farklı en son sayfa.
    public mutating func pop(current: MacPlace) -> MacPlace? {
        while let p = back.popLast() { if p != current { return p } }
        return nil
    }
}
