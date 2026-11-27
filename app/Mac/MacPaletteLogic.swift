import Foundation

// Komut paletinin saf mantığı (⌘K): görünümden bağımsız, testte (DefterTests) derlenir.
// Spotlight / Raycast kalıbı: yaz → git, sor ya da yap. "Yap" komutları hiçbir şeyi doğrudan
// yazmaz; İkarus bölmesinde onay kartı açar (Osman "Ekle" demeden yazılmaz).

public struct PaletteCommand: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case go, ask, act }
    public enum Target: Equatable, Sendable {
        case section(String)            // "day" · "journal" · "notes"
        case today, previousDay, nextDay
        case collection(String)
        case ask(String)
        case action(IkarusAction)
    }
    public var id: String
    public var kind: Kind
    public var title: String
    public var subtitle: String?
    public var symbol: String
    public var target: Target
}

public enum PaletteParser {
    static let tz = TimeZone(identifier: "Europe/Istanbul")!
    static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = tz; c.firstWeekday = 2; return c }

    static let weekdays: [(String, Int)] = [("pazartesi", 2), ("salı", 3), ("çarşamba", 4), ("perşembe", 5),
                                             ("cumartesi", 7), ("cuma", 6), ("pazar", 1)]

    /// Metindeki gün ve saati bulur, metinden çıkarır. Saat var gün yok: saat geçtiyse yarın.
    /// Gün var saat yok: 09:00. İkisi de yoksa nil.
    public static func when(_ text: String, now: Date = Date()) -> (date: Date?, rest: String) {
        var rest = " " + text + " "
        var dayOffset: Int?
        var weekday: Int?
        let f = TurkishText.fold(rest)

        func cut(_ word: String) {
            if let r = rest.range(of: word, options: .caseInsensitive, locale: Locale(identifier: "tr_TR")) {
                rest.replaceSubrange(r, with: " ")
            }
        }

        if f.contains(" öbür gün ") { dayOffset = 2; cut("öbür gün") }
        else if f.contains(" yarından sonra ") { dayOffset = 2; cut("yarından sonra") }
        else if f.contains(" yarın ") { dayOffset = 1; cut("yarın") }
        else if f.contains(" bugün ") { dayOffset = 0; cut("bugün") }
        else if f.contains(" bu akşam ") { dayOffset = 0; cut("bu akşam") }
        else {
            for (name, wd) in weekdays {
                let pattern = "\\b" + name + "(?:ya|ye|a|e|ı|i|u|ü)?\\b"
                if let r = TurkishText.fold(rest).range(of: pattern, options: .regularExpression) {
                    weekday = wd
                    let s = String(TurkishText.fold(rest)[r])
                    cut(s)
                    break
                }
            }
        }

        // Saat: "saat 10", "10:30", "10.30", "10'da", "10:30'da". Düz sayı ("3 kitap") saat değildir.
        var hour: Int?, minute = 0
        let timeRe = try! NSRegularExpression(
            pattern: "(?:saat\\s*)(\\d{1,2})(?:[:.](\\d{2}))?(?:'?(?:da|de|ta|te))?|(\\d{1,2})[:.](\\d{2})(?:'?(?:da|de|ta|te))?|(\\d{1,2})'(?:da|de|ta|te)",
            options: [.caseInsensitive])
        let ns = rest as NSString
        if let m = timeRe.firstMatch(in: rest, range: NSRange(location: 0, length: ns.length)) {
            func g(_ i: Int) -> Int? { m.range(at: i).location == NSNotFound ? nil : Int(ns.substring(with: m.range(at: i))) }
            if let h = g(1) { hour = h; minute = g(2) ?? 0 }
            else if let h = g(3) { hour = h; minute = g(4) ?? 0 }
            else if let h = g(5) { hour = h }
            if let h = hour, h > 23 || minute > 59 { hour = nil; minute = 0 }
            if hour != nil { rest = ns.replacingCharacters(in: m.range, with: " ") }
        }

        let c = cal
        var base: Date?
        let startToday = c.startOfDay(for: now)
        if let dayOffset { base = c.date(byAdding: .day, value: dayOffset, to: startToday) }
        else if let weekday {
            var d = c.date(byAdding: .day, value: 1, to: startToday)!
            while c.component(.weekday, from: d) != weekday { d = c.date(byAdding: .day, value: 1, to: d)! }
            base = d
        }
        var date: Date?
        if let h = hour {
            let day = base ?? startToday
            date = c.date(bySettingHour: h, minute: minute, second: 0, of: day)
            if base == nil, let d = date, d <= now { date = c.date(byAdding: .day, value: 1, to: d) }
        } else if let b = base {
            date = c.date(bySettingHour: 9, minute: 0, second: 0, of: b)
        }
        let cleaned = rest.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (date, cleaned)
    }

    /// Baştaki ya da sondaki fiil hangi işi istediğini söyler.
    public enum Intent: Equatable, Sendable { case reminder, event, journal, collection(String) }

    public static func intent(_ text: String, collections: [(String, String)]) -> (Intent, String)? {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return nil }
        let folded = words.map(TurkishText.fold)
        func drop(_ idx: Set<Int>) -> String { words.enumerated().filter { !idx.contains($0.offset) }.map(\.element).joined(separator: " ") }

        let remind = ["hatırlat", "anımsat", "hatırlat:", "anımsat:", "hatırlatıcı", "anımsatıcı"]
        if let i = folded.firstIndex(where: { w in remind.contains { w.hasPrefix($0) } }), i == 0 || i == folded.count - 1 {
            return (.reminder, drop([i]))
        }
        if folded.first.map({ $0.hasPrefix("takvim") }) == true {
            let skip: Set<Int> = folded.count > 1 && folded[1].hasPrefix("ekle") ? [0, 1] : [0]
            return (.event, drop(skip))
        }
        if folded.first.map({ $0.hasPrefix("günlüğe") || $0.hasPrefix("günlük:") }) == true {
            let skip: Set<Int> = folded.count > 1 && (folded[1].hasPrefix("yaz") || folded[1].hasPrefix("ekle")) ? [0, 1] : [0]
            return (.journal, drop(skip))
        }
        // "Kitaplar'a ekle X" ya da "X kitaplara ekle"
        for (key, label) in collections {
            let stem = TurkishText.fold(label)
            if let i = folded.firstIndex(where: { $0.hasPrefix(stem) }),
               i + 1 < folded.count, folded[i + 1].hasPrefix("ekle") {
                return (.collection(key), drop([i, i + 1]))
            }
        }
        return nil
    }

    static let questionWords: Set<String> = ["ne", "neden", "niye", "nasıl", "kim", "kime", "kimle", "kimlerle", "nerede",
                                            "nereye", "hangi", "hangisi", "kaç", "niçin", "mi", "mı", "mu", "mü"]

    static let questionSuffixes: Set<String> = ["miydi", "mıydı", "muydu", "müydü", "misin", "mısın", "musun", "müsün",
                                                "miyim", "mıyım", "muyum", "müyüm", "miyiz", "mıyız", "mıdır", "midir",
                                                "miydim", "mıydım", "muydum", "müydüm", "miydin", "mıydın", "muydun", "müydün"]

    public static func looksLikeQuestion(_ text: String) -> Bool {
        if text.contains("?") { return true }
        let w = text.split(whereSeparator: \.isWhitespace).map { TurkishText.fold(String($0)) }
        // "mi / mı / mu / mü" ve çekimleri ("miydi", "mısın") soru eki.
        return w.contains { questionWords.contains($0) || questionSuffixes.contains($0) }
    }

    // MARK: Komut listesi

    public static func commands(query raw: String, now: Date = Date(), today: String,
                                collections: [(String, String)], writable: [(String, String)],
                                labels: [String: String] = [:]) -> [PaletteCommand] {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let gos = goCommands(collections: collections)
        guard !q.isEmpty else { return gos }

        var out: [PaletteCommand] = []
        let matched = gos.filter { TurkishText.contains($0.title, q) || ($0.subtitle.map { TurkishText.contains($0, q) } ?? false) }

        // 1. Açık bir istek ("… hatırlat", "takvime ekle …"): önce o kart.
        if let (intent, body) = intent(q, collections: writable) {
            if let c = act(intent, body, now: now, today: today, writable: writable) { out.append(c) }
        }
        let ask = PaletteCommand(id: "ask", kind: .ask, title: "İkarus'a sor", subtitle: "“\(q)”",
                                 symbol: "bubble.left.and.text.bubble.right", target: .ask(q))
        // 2. Soru gibiyse soru, değilse eşleşen yerler önce.
        if looksLikeQuestion(q) { out.append(ask); out += matched } else { out += matched; out.append(ask) }
        // 3. Genel "yap" seçenekleri (yazılan metin başlık olur).
        if out.first?.kind != .act {
            for i in [Intent.reminder, .event, .journal] {
                if let c = act(i, q, now: now, today: today, writable: writable) { out.append(c) }
            }
            for (key, _) in writable {
                if let c = act(.collection(key), q, now: now, today: today, writable: writable) { out.append(c) }
            }
        }
        return out
    }

    static func goCommands(collections: [(String, String)]) -> [PaletteCommand] {
        [PaletteCommand(id: "go.today", kind: .go, title: "Bugün", subtitle: "Gün", symbol: "sun.max", target: .today),
         PaletteCommand(id: "go.journal", kind: .go, title: "Günlük", subtitle: "Bütün günler", symbol: "calendar", target: .section("journal")),
         PaletteCommand(id: "go.prev", kind: .go, title: "Önceki gün", subtitle: "Gün", symbol: "chevron.left", target: .previousDay),
         PaletteCommand(id: "go.next", kind: .go, title: "Sonraki gün", subtitle: "Gün", symbol: "chevron.right", target: .nextDay)]
        + collections.map { PaletteCommand(id: "go.c.\($0.0)", kind: .go, title: $0.1, subtitle: "Notlar",
                                           symbol: "square.grid.2x2", target: .collection($0.0)) }
    }

    static func act(_ intent: Intent, _ text: String, now: Date, today: String,
                    writable: [(String, String)]) -> PaletteCommand? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let df = Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "tr_TR"))
        switch intent {
        case .reminder:
            let w = when(t, now: now)
            let title = w.rest.isEmpty ? t : w.rest
            return PaletteCommand(id: "act.reminder", kind: .act, title: "Anımsatıcı: \(title)",
                                  subtitle: w.date.map { $0.formatted(df) } ?? "Zamansız", symbol: "checklist",
                                  target: .action(IkarusAction(kind: .reminder, title: title, due: w.date)))
        case .event:
            let w = when(t, now: now)
            let title = w.rest.isEmpty ? t : w.rest
            let start = w.date ?? nextHour(now)
            return PaletteCommand(id: "act.event", kind: .act, title: "Takvime ekle: \(title)",
                                  subtitle: start.formatted(df), symbol: "calendar.badge.plus",
                                  target: .action(IkarusAction(kind: .event, title: title, start: start)))
        case .journal:
            return PaletteCommand(id: "act.journal", kind: .act, title: "Günlüğe ekle", subtitle: "“\(t)”",
                                  symbol: "text.append",
                                  target: .action(IkarusAction(kind: .journalAppend, title: "Günlüğe ek", day: today, body: t)))
        case .collection(let key):
            let label = writable.first { $0.0 == key }?.1 ?? key
            return PaletteCommand(id: "act.c.\(key)", kind: .act, title: "\(label) koleksiyonuna ekle: \(t)",
                                  subtitle: nil, symbol: "square.grid.2x2",
                                  target: .action(IkarusAction(kind: .collectionAdd, title: t, collection: key)))
        }
    }

    static func nextHour(_ now: Date) -> Date {
        let h = cal.dateInterval(of: .hour, for: now)?.start ?? now
        return h.addingTimeInterval(3600)
    }
}
