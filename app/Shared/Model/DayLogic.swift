import Foundation

/// Osman'ın günü 05:00'te biter (API.md): `day_of(ts) = (ts_istanbul - 5h).date()`.
/// Saat damgası gerçek saati korur; yalnız gün anahtarı kayar.
public enum DayLogic {
    public static let timeZone = TimeZone(identifier: "Europe/Istanbul")!
    public static let boundaryHour = 5
    public static let slotCount = 48
    public static let slotMinutes = 30

    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.locale = Locale(identifier: "tr_TR")
        return c
    }

    private static let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Damganın ait olduğu gün anahtarı (`YYYY-MM-DD`).
    public static func dayKey(for date: Date) -> String {
        keyFormatter.string(from: date.addingTimeInterval(-Double(boundaryHour) * 3600))
    }

    /// Gün anahtarının takvim günü (Istanbul gece yarısı).
    /// Anahtar → tarih, önbellekli: saat ızgarası her öğenin yerini hesaplarken günün başını
    /// soruyor; pencere boyutu değişirken bu her karede yüzlerce kez metinden tarih çözümüydü.
    public static func calendarDate(for key: String) -> Date? {
        dateCacheLock.lock(); defer { dateCacheLock.unlock() }
        if let d = dateCache[key] { return d }
        let d = keyFormatter.date(from: key)
        if let d { dateCache[key] = d }
        return d
    }
    nonisolated(unsafe) private static var dateCache: [String: Date] = [:]
    private static let dateCacheLock = NSLock()

    /// Günün başladığı an: o takvim gününün 05:00'i (Istanbul).
    public static func start(of key: String) -> Date? {
        guard let midnight = calendarDate(for: key) else { return nil }
        return calendar.date(byAdding: .hour, value: boundaryHour, to: midnight)
    }

    /// Günün bittiği an: ertesi takvim gününün 05:00'i.
    public static func end(of key: String) -> Date? {
        guard let s = start(of: key) else { return nil }
        return calendar.date(byAdding: .day, value: 1, to: s)
    }

    public static func contains(_ date: Date, day key: String) -> Bool {
        dayKey(for: date) == key
    }

    /// `key`'den `offset` gün ötedeki anahtar.
    public static func shift(_ key: String, by offset: Int) -> String {
        guard let d = calendarDate(for: key),
              let n = calendar.date(byAdding: .day, value: offset, to: d) else { return key }
        return keyFormatter.string(from: n)
    }

    /// 05:00'ten ertesi 05:00'e 48 adet 30 dakikalık dilimin başlangıçları.
    public static func slotStarts(for key: String) -> [Date] {
        guard let s = start(of: key) else { return [] }
        return (0..<slotCount).map { s.addingTimeInterval(Double($0 * slotMinutes * 60)) }
    }

    /// Bir damganın düştüğü dilimin sırası (0…47); gün dışında nil.
    public static func slotIndex(of date: Date, day key: String) -> Int? {
        guard let s = start(of: key), let e = end(of: key), date >= s, date < e else { return nil }
        return Int(date.timeIntervalSince(s)) / (slotMinutes * 60)
    }
}

// MARK: - Biçimlendirme (Türkçe, Istanbul)

public enum DefterFormat {
    /// "2026-11" → "Kas" (istatistik grafiği ekseni).
    public static func ayKisa(_ ay: String) -> String {
        let adlar = ["Oca", "Şub", "Mar", "Nis", "May", "Haz", "Tem", "Ağu", "Eyl", "Eki", "Kas", "Ara"]
        guard let m = Int(ay.suffix(2)), (1...12).contains(m) else { return ay }
        return adlar[m - 1]
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "tr_TR")
        f.timeZone = DayLogic.timeZone
        f.dateFormat = format
        return f
    }
    private static let time = formatter("HH:mm")
    private static let dayLong = formatter("d MMMM")
    private static let weekday = formatter("EEEE")
    private static let dayWithYear = formatter("d MMMM yyyy")
    private static let monthYear = formatter("MMMM yyyy")

    public static func clock(_ d: Date) -> String { time.string(from: d) }

    public static func range(_ start: Date, _ end: Date?) -> String {
        "\(clock(start)) – \(end.map(clock) ?? "şimdi")"
    }

    /// "2 sa 8 dk", "14 dk", "45 sn".
    public static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s < 60 { return "\(s) sn" }
        let m = s / 60
        if m < 60 { return "\(m) dk" }
        let h = m / 60, rest = m % 60
        return rest == 0 ? "\(h) sa" : "\(h) sa \(rest) dk"
    }

    /// Kayıt süresi sayacı: "0:42", "12:05".
    public static func timer(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    public static func distance(_ meters: Double?) -> String? {
        guard let m = meters, m > 0 else { return nil }
        if m < 1000 { return "\(Int((m / 10).rounded() * 10)) m" }
        let km = m / 1000
        return km < 10 ? String(format: "%.1f km", km).replacingOccurrences(of: ".", with: ",")
                       : "\(Int(km.rounded())) km"
    }

    /// Gün anahtarından "19 Kasım".
    public static func dayTitle(_ key: String) -> String {
        guard let d = DayLogic.calendarDate(for: key) else { return key }
        return dayLong.string(from: d)
    }
    public static func weekdayName(_ key: String) -> String {
        guard let d = DayLogic.calendarDate(for: key) else { return "" }
        return weekday.string(from: d)
    }
    public static func dayTitleWithYear(_ key: String) -> String {
        guard let d = DayLogic.calendarDate(for: key) else { return key }
        return dayWithYear.string(from: d)
    }
    public static func monthTitle(_ key: String) -> String {
        guard let d = DayLogic.calendarDate(for: key) else { return key }
        return monthYear.string(from: d)
    }

    public static func relativeDay(_ key: String, today: String) -> String? {
        if key == today { return "Bugün" }
        if key == DayLogic.shift(today, by: -1) { return "Dün" }
        return nil
    }

    public static func modeName(_ m: ActivityType) -> String {
        switch m {
        case .walking: "Yürüyüş"
        case .running: "Koşu"
        case .cycling: "Bisiklet"
        case .automotive: "Araç"
        case .flight: "Uçak"
        case .bus: "Otobüs"
        case .tram: "Tramvay"
        case .subway: "Metro"
        case .train: "Tren"
        case .ferry: "Vapur"
        case .stationary: "Durağan"
        case .unknown: "Yolculuk"
        }
    }

    public static func modeSymbol(_ m: ActivityType) -> String {
        switch m {
        case .walking: "figure.walk"
        case .running: "figure.run"
        case .cycling: "bicycle"
        case .automotive: "car.fill"
        case .flight: "airplane"
        case .bus: "bus.fill"
        case .tram: "tram.fill"
        case .subway: "tram.tunnel.fill"
        case .train: "train.side.front.car"
        case .ferry: "ferry.fill"
        case .stationary: "pause.fill"
        case .unknown: "arrow.triangle.swap"
        }
    }
}
