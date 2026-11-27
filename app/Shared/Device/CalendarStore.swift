import EventKit
import Foundation
import Observation

/// Mac'in takvim katmanı: istenen aralığın Takvim etkinlikleri ve Anımsatıcıları.
/// EventKit ile **bu Mac'te** okunur; hiçbir şey yazılmaz, sunucuya ve İkarus'a gitmez.
/// Gün anahtarı Osman'ın günüdür (05:00 sınırı); tüm-gün etkinlik takvim gününe yazılır.
@MainActor @Observable
final class MacCalendarStore {
    typealias Access = AgendaService.Access

    private(set) var eventAccess: Access = .notDetermined
    private(set) var reminderAccess: Access = .notDetermined
    /// Gün anahtarına göre etkinlikler (tüm-gün önce, sonra başlangıca göre).
    private(set) var events: [String: [AgendaEvent]] = [:]
    /// Gün anahtarına göre tamamlanmamış anımsatıcılar (vadesi o gün olan).
    private(set) var reminders: [String: [AgendaReminder]] = [:]
    /// Yüklenmiş aralıklar; değişiklik bildiriminde hepsi tazelenir.
    private var loaded: [ClosedRange<String>] = []
    private var demo = false

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?

    var bothGranted: Bool { eventAccess == .granted && reminderAccess == .granted }

    // MARK: Süzgeç (Takvim'in takvim listesi gibi; seçim bu Mac'te hatırlanır)

    struct CalendarItem: Identifiable, Equatable {
        var id: String
        var title: String
        var source: String
        var color: [Double]?
    }
    /// Etkinlik takvimleri, kaynağa göre (iCloud, Google…) sıralı.
    private(set) var calendars: [CalendarItem] = []
    var showStays: Bool = UserDefaults.standard.object(forKey: "takvim.goster.konum") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showStays, forKey: "takvim.goster.konum") }
    }
    var showEntries: Bool = UserDefaults.standard.object(forKey: "takvim.goster.kayit") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showEntries, forKey: "takvim.goster.kayit") }
    }
    var hiddenCalendars: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "takvim.gizli") ?? []) {
        didSet { UserDefaults.standard.set(Array(hiddenCalendars), forKey: "takvim.gizli") }
    }
    /// Bir şey gizliyse araç çubuğundaki süzgeç simgesi dolu çizilir.
    var isFiltering: Bool { !showStays || !showEntries || !hiddenCalendars.isEmpty }

    /// Görünür etkinlikler: gizlenen takvimlerinkiler düşer.
    func visible(_ key: String) -> [AgendaEvent] {
        let list = events[key] ?? []
        guard !hiddenCalendars.isEmpty else { return list }
        return list.filter { $0.calendarID.map { !hiddenCalendars.contains($0) } ?? true }
    }

    func setCalendar(_ id: String, shown: Bool) {
        if shown { hiddenCalendars.remove(id) } else { hiddenCalendars.insert(id) }
    }

    private func loadCalendars() {
        guard eventAccess == .granted else { calendars = []; return }
        calendars = store.calendars(for: .event)
            .map { CalendarItem(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title,
                                color: $0.cgColor.flatMap(AgendaService.rgb)) }
            .sorted { ($0.source, $0.title) < ($1.source, $1.title) }
    }

    /// `from...to` (gün anahtarları, iki uç dahil) aralığını yükler. İzin istemez.
    func load(from: String, to: String, demo: Bool) async {
        if demo != self.demo { events = [:]; reminders = [:]; loaded = [] }
        self.demo = demo
        let r = from...to
        if !loaded.contains(r) { loaded.append(r) }
        if demo {
            eventAccess = .granted; reminderAccess = .granted
            for k in Self.keys(from: from, to: to) {
                events[k] = MacCalendarDemo.events(for: k)
                reminders[k] = MacCalendarDemo.reminders(for: k)
            }
            return
        }
        eventAccess = AgendaService.access(.event)
        reminderAccess = AgendaService.access(.reminder)
        observeChanges()
        loadCalendars()
        guard let start = DayLogic.calendarDate(for: from), let end = DayLogic.end(of: to) else { return }
        let keys = Self.keys(from: from, to: to)
        var ev: [String: [AgendaEvent]] = Dictionary(uniqueKeysWithValues: keys.map { ($0, []) })
        if eventAccess == .granted {
            let pred = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            for e in store.events(matching: pred) where e.status != .canceled {
                let item = AgendaEvent(id: (e.eventIdentifier ?? UUID().uuidString) + "@\(e.startDate.timeIntervalSince1970)",
                                       title: e.title?.isEmpty == false ? e.title! : "Adsız etkinlik",
                                       start: e.startDate, end: e.endDate, isAllDay: e.isAllDay,
                                       location: e.location?.isEmpty == false ? e.location : nil,
                                       color: e.calendar.cgColor.flatMap(AgendaService.rgb),
                                       calendarID: e.calendar.calendarIdentifier)
                for k in Self.dayKeys(of: item) where ev[k] != nil { ev[k]?.append(item) }
            }
        }
        for (k, list) in ev { events[k] = Self.sorted(list) }
        var rem: [String: [AgendaReminder]] = Dictionary(uniqueKeysWithValues: keys.map { ($0, []) })
        if reminderAccess == .granted {
            let now = Date()
            for r in await fetchReminders(from: start, to: end, now: now) {
                guard let due = r.due else { continue }
                // Saatsiz anımsatıcı takvim gününe, saatlisi Osman'ın gününe yazılır.
                let k = r.hasTime ? DayLogic.dayKey(for: due) : MacCalendar.keyString(due)
                if rem[k] != nil { rem[k]?.append(r) }
            }
        }
        for (k, list) in rem { reminders[k] = list.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) } }
    }

    /// İzin ister (yalnız Osman düğmeye basınca); false: Sistem Ayarları gerekir.
    func requestAccess() async -> Bool {
        if AgendaService.access(.event) == .notDetermined { _ = try? await store.requestFullAccessToEvents() }
        if AgendaService.access(.reminder) == .notDetermined { _ = try? await store.requestFullAccessToReminders() }
        await reloadAll()
        return eventAccess == .granted || reminderAccess == .granted
    }

    private func reloadAll() async {
        for r in loaded { await load(from: r.lowerBound, to: r.upperBound, demo: demo) }
        if loaded.isEmpty { eventAccess = AgendaService.access(.event); reminderAccess = AgendaService.access(.reminder) }
    }

    private func observeChanges() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.reloadAll() }
        }
    }

    private func fetchReminders(from start: Date, to end: Date, now: Date) async -> [AgendaReminder] {
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: start, ending: end, calendars: nil)
        let cal = DayLogic.calendar
        let today = cal.startOfDay(for: now)
        return await withCheckedContinuation { cont in
            store.fetchReminders(matching: pred) { found in
                let out: [AgendaReminder] = (found ?? []).compactMap { r in
                    guard let comps = r.dueDateComponents, let due = cal.date(from: comps) else { return nil }
                    let hasTime = comps.hour != nil
                    return AgendaReminder(id: r.calendarItemIdentifier,
                                          title: r.title?.isEmpty == false ? r.title! : "Adsız anımsatıcı",
                                          due: due, hasTime: hasTime, overdue: hasTime ? due < now : due < today)
                }
                cont.resume(returning: out)
            }
        }
    }

    // MARK: Saf yardımcılar

    static func keys(from: String, to: String) -> [String] {
        var out: [String] = []
        var k = from
        while k <= to && out.count < 400 { out.append(k); k = DayLogic.shift(k, by: 1) }
        return out
    }

    /// Etkinliğin düştüğü günler: saatli olan başladığı Osman gününe; tüm-gün olan kapladığı
    /// her takvim gününe (bitiş tarihi hariç).
    static func dayKeys(of e: AgendaEvent) -> [String] {
        guard e.isAllDay else { return [DayLogic.dayKey(for: e.start)] }
        let first = MacCalendar.keyString(e.start)
        let lastExclusive = MacCalendar.keyString(e.end)
        var out = [first]
        var k = DayLogic.shift(first, by: 1)
        while k < lastExclusive && out.count < 62 { out.append(k); k = DayLogic.shift(k, by: 1) }
        return out
    }

    static func sorted(_ list: [AgendaEvent]) -> [AgendaEvent] {
        list.sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
    }
}

/// Demo kipte örnek bir öğrenci haftası: her gün aynı kalıp, EventKit'e dokunmaz.
enum MacCalendarDemo {
    static func at(_ key: String, _ h: Int, _ m: Int = 0) -> Date {
        let start = DayLogic.calendarDate(for: key) ?? Date()
        return start.addingTimeInterval(Double(h * 3600 + m * 60))
    }

    static func events(for key: String) -> [AgendaEvent] {
        guard let d = DayLogic.calendarDate(for: key) else { return [] }
        let wd = (DayLogic.calendar.component(.weekday, from: d) + 5) % 7   // pazartesi = 0
        let blue: [Double] = [0.20, 0.47, 0.96], green: [Double] = [0.19, 0.69, 0.35],
            orange: [Double] = [0.96, 0.58, 0.16], purple: [Double] = [0.62, 0.36, 0.86]
        var out: [AgendaEvent] = []
        func add(_ id: String, _ t: String, _ h1: Int, _ m1: Int, _ h2: Int, _ m2: Int, _ loc: String?, _ c: [Double]) {
            out.append(AgendaEvent(id: "\(key)-\(id)", title: t, start: at(key, h1, m1), end: at(key, h2, m2),
                                   isAllDay: false, location: loc, color: c))
        }
        switch wd {
        case 0, 2: add("san", "Sayısal Analiz", 10, 0, 11, 30, "B Blok 204", blue)
                   add("lab", "Devre Laboratuvarı", 13, 30, 16, 0, "Lab 3", blue)
        case 1, 3: add("sin", "Sinyaller ve Sistemler", 9, 30, 11, 0, "A Blok 101", blue)
                   add("pro", "Proje toplantısı", 14, 0, 15, 0, "Kütüphane", green)
        case 4: add("san", "Sayısal Analiz", 10, 0, 11, 30, "B Blok 204", blue)
                add("pro", "Proje toplantısı", 14, 0, 15, 0, "Kütüphane", green)
                add("kos", "Akşam koşusu", 19, 0, 20, 0, "Moda Sahili", orange)
        case 5: add("pazar", "Pazar alışverişi", 11, 0, 12, 30, nil, orange)
        default: add("aile", "Aile yemeği", 13, 0, 15, 0, "Ev", purple)
        }
        if key.hasSuffix("-25") {
            out.insert(AgendaEvent(id: "\(key)-odev", title: "Ödev teslimi", start: at(key, 0), end: at(key, 24),
                                   isAllDay: true, location: nil, color: [0.90, 0.30, 0.25]), at: 0)
        }
        return out
    }

    static func reminders(for key: String) -> [AgendaReminder] {
        guard key.hasSuffix("0") || key.hasSuffix("5") else { return [] }
        return [AgendaReminder(id: "\(key)-r", title: "Laboratuvar raporunu yükle",
                               due: at(key, 18), hasTime: true, overdue: false)]
    }
}
