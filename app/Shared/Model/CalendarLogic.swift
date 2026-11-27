import Foundation
import CoreGraphics

// Mac takvim görünümlerinin saf mantığı: görünümden bağımsız, testte (DefterTests) derlenir.
// Gün anahtarı (`YYYY-MM-DD`) Osman'ın gününü anlatır: 05:00'te başlar, ertesi 05:00'te biter.

/// Takvim'in alışılmış dört görünümü.
public enum MacCalendarMode: String, CaseIterable, Hashable, Sendable {
    case day, week, month, year

    public var title: String {
        switch self {
        case .day: "Gün"
        case .week: "Hafta"
        case .month: "Ay"
        case .year: "Yıl"
        }
    }
}

public enum MacCalendar {
    static var calendar: Calendar { DayLogic.calendar }

    /// Haftanın günleri (pazartesiden pazara), `key`'in haftası.
    public static func weekKeys(containing key: String) -> [String] {
        guard let d = DayLogic.calendarDate(for: key) else { return [key] }
        let monday = (calendar.component(.weekday, from: d) + 5) % 7   // pazartesi = 0
        let first = DayLogic.shift(key, by: -monday)
        return (0..<7).map { DayLogic.shift(first, by: $0) }
    }

    /// `start`tan başlayan `n` gün (hafta kaydırılınca herhangi bir günden başlar).
    public static func days(from start: String, count n: Int) -> [String] {
        (0..<n).map { DayLogic.shift(start, by: $0) }
    }

    /// Hafta görünümünün başlığı: görünen ilk ve son gün.
    public static func weekTitle(_ keys: [String], today: String) -> (String, String) {
        guard let a = keys.first, let b = keys.last else { return ("", "") }
        let sameMonth = a.prefix(7) == b.prefix(7)
        let left = sameMonth ? String(Int(a.suffix(2)) ?? 0) : DefterFormat.dayTitle(a)
        return (left + " – " + DefterFormat.dayTitle(b), keys.contains(today) ? "Bu hafta" : String(b.prefix(4)))
    }

    /// `a`dan `b`ye gün sayısı (b önceyse eksi).
    public static func daysBetween(_ a: String, _ b: String) -> Int {
        guard let x = DayLogic.calendarDate(for: a), let y = DayLogic.calendarDate(for: b) else { return 0 }
        return Int(((y.timeIntervalSince(x)) / 86400).rounded())
    }

    /// Hafta kaydırmasının sınırı: en ileri başlangıç, bu haftanın pazartesisi.
    public static func latestWeekStart(today: String) -> String {
        weekKeys(containing: today).first ?? today
    }

    /// Ayın günleri, pazartesiden başlayan tam haftalara yerleştirilmiş (ay dışı hücre nil).
    public static func monthGrid(_ key: String) -> [String?] {
        let first = String(key.prefix(7)) + "-01"
        guard let d = DayLogic.calendarDate(for: first),
              let n = calendar.range(of: .day, in: .month, for: d)?.count else { return [] }
        let lead = (calendar.component(.weekday, from: d) + 5) % 7
        var cells: [String?] = Array(repeating: nil, count: lead) + (0..<n).map { DayLogic.shift(first, by: $0) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }

    /// Takvim'in mini ay kalıbı: her ay hep 6 hafta (42 gün), pazartesiden. Önceki ve sonraki
    /// ayın günleri boşlukları doldurur; böylece yan yana aylar aynı boyda durur.
    public static func monthGrid6(_ key: String) -> [String] {
        let first = String(key.prefix(7)) + "-01"
        guard let d = DayLogic.calendarDate(for: first) else { return [] }
        let lead = (calendar.component(.weekday, from: d) + 5) % 7
        let start = DayLogic.shift(first, by: -lead)
        return (0..<42).map { DayLogic.shift(start, by: $0) }
    }

    /// Haftanın kısa gün adları, pazartesiden. ("Paz" ile "Pzt", "Cum" ile "Cmt" ayrı kalır.)
    public static let shortWeekdays = ["Pzt", "Sal", "Çar", "Per", "Cum", "Cmt", "Paz"]

    public static func shortWeekday(_ key: String) -> String {
        guard let d = DayLogic.calendarDate(for: key) else { return "" }
        return shortWeekdays[(calendar.component(.weekday, from: d) + 5) % 7]
    }

    /// Cumartesi ya da pazar (Takvim'de hafta sonu sütunları ayrı tonda).
    public static func isWeekend(_ key: String) -> Bool {
        guard let d = DayLogic.calendarDate(for: key) else { return false }
        let w = calendar.component(.weekday, from: d)
        return w == 1 || w == 7
    }

    /// Yılın on iki ayının ilk günleri.
    public static func yearMonths(_ key: String) -> [String] {
        let y = key.prefix(4)
        return (1...12).map { String(format: "%@-%02d-01", String(y), $0) }
    }

    /// Görünüme göre bir dönem ileri/geri: gün, hafta (7 gün), ay ya da yıl.
    /// Ay ve yılda ayın günü korunur, kısa ayda son güne çekilir (31 Ocak → 28 Şubat).
    public static func shift(_ key: String, mode: MacCalendarMode, by n: Int) -> String {
        switch mode {
        case .day: return DayLogic.shift(key, by: n)
        case .week: return DayLogic.shift(key, by: 7 * n)
        case .month, .year:
            guard let d = DayLogic.calendarDate(for: key) else { return key }
            let comp: Calendar.Component = mode == .month ? .month : .year
            guard let m = calendar.date(byAdding: comp, value: n, to: d) else { return key }
            return keyString(m)
        }
    }

    /// Sonraki dönemin ilk günü bugünden sonra değilse ileri gidilebilir.
    public static func canGoForward(_ key: String, mode: MacCalendarMode, today: String) -> Bool {
        let next = shift(key, mode: mode, by: 1)
        let first: String
        switch mode {
        case .day: first = next
        case .week: first = weekKeys(containing: next).first ?? next
        case .month: first = String(next.prefix(7)) + "-01"
        case .year: first = String(next.prefix(4)) + "-01-01"
        }
        return first <= today
    }

    /// İleri gitmek geleceğe taşırsa bugüne çekilir (Defter gelecek gün göstermez).
    public static func clampToToday(_ key: String, today: String) -> String { min(key, today) }

    /// Görünümün başlığı ve alt başlığı (araç çubuğunda).
    public static func title(_ key: String, mode: MacCalendarMode, today: String) -> (String, String) {
        switch mode {
        case .day:
            let t = DefterFormat.dayTitle(key) + (key.prefix(4) != today.prefix(4) ? " " + key.prefix(4) : "")
            let sub = [DefterFormat.relativeDay(key, today: today), DefterFormat.weekdayName(key)].compactMap { $0 }
            return (t, sub.joined(separator: " · "))
        case .week:
            let w = weekKeys(containing: key)
            guard let a = w.first, let b = w.last else { return (key, "") }
            let sameMonth = a.prefix(7) == b.prefix(7)
            let left = sameMonth ? String(Int(a.suffix(2)) ?? 0) : DefterFormat.dayTitle(a)
            let t = left + " – " + DefterFormat.dayTitle(b)
            return (t, w.contains(today) ? "Bu hafta" : String(b.prefix(4)))
        case .month:
            return (DefterFormat.monthTitle(key), key.prefix(7) == today.prefix(7) ? "Bu ay" : "")
        case .year:
            return (String(key.prefix(4)), key.prefix(4) == today.prefix(4) ? "Bu yıl" : "")
        }
    }

    /// Gün başından (05:00) bu yana dakika.
    public static func minutes(_ date: Date, day key: String) -> Double {
        guard let s = DayLogic.start(of: key) else { return 0 }
        return date.timeIntervalSince(s) / 60
    }

    /// Tek biçimleyici (her çağrıda yeni `DateFormatter` kurmak takvim düzeninin en pahalı işiydi).
    nonisolated(unsafe) private static let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = DayLogic.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func keyString(_ d: Date) -> String { keyFormatter.string(from: d) }
}

/// Saat ızgarasında üst üste binen blokların yan yana dizilişi (Takvim'in gün görünümü gibi).
/// Çakışan bloklar bir küme oluşturur; küme içinde her blok ilk boş şeride girer ve kümenin
/// şerit sayısı genişliği böler.
public enum MacGridLayout {
    public struct Block: Equatable, Sendable {
        public var id: String
        public var start: Double   // dakika
        public var end: Double
        public init(id: String, start: Double, end: Double) { self.id = id; self.start = start; self.end = end }
    }
    public struct Slot: Equatable, Sendable {
        public var lane: Int
        public var lanes: Int
    }

    public static func lanes(_ blocks: [Block]) -> [String: Slot] {
        let sorted = blocks.sorted { ($0.start, -$0.end) < ($1.start, -$1.end) }
        var out: [String: Slot] = [:]
        var cluster: [(Block, Int)] = []
        var laneEnds: [Double] = []
        var clusterEnd = -Double.infinity

        func flush() {
            let n = max(1, laneEnds.count)
            for (b, lane) in cluster { out[b.id] = Slot(lane: lane, lanes: n) }
            cluster = []; laneEnds = []
        }

        for b in sorted {
            if b.start >= clusterEnd { flush(); clusterEnd = b.end }
            if let free = laneEnds.firstIndex(where: { $0 <= b.start }) {
                laneEnds[free] = b.end
                cluster.append((b, free))
            } else {
                laneEnds.append(b.end)
                cluster.append((b, laneEnds.count - 1))
            }
            clusterEnd = max(clusterEnd, b.end)
        }
        flush()
        return out
    }

    /// Ekranda görünür en kısa blok: anlık kayıtlar ve çok kısa etkinlikler okunur kalsın.
    public static func visualEnd(start: Double, end: Double, minMinutes: Double) -> Double {
        max(end, start + minMinutes)
    }
}
