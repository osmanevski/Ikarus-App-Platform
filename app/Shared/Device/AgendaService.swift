#if canImport(EventKit)
import EventKit
import Foundation
import Observation
import CoreGraphics

/// Bugün'de gösterilen takvim etkinliği (salt-okunur kopya).
public struct AgendaEvent: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    /// Takvimin rengi (sRGB bileşenleri); Takvim uygulamasındaki renk çubuğu.
    public var color: [Double]?
    /// Hangi takvimden geldiği (Mac'te takvim süzgeci için).
    public var calendarID: String? = nil
}

/// Bugün'de gösterilen anımsatıcı (salt-okunur kopya).
public struct AgendaReminder: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var due: Date?
    public var hasTime: Bool
    public var overdue: Bool
}

/// Günün kalanı: Takvim etkinlikleri (şimdiden gün sonuna) ve vadesi bugün olan ya da geçmiş
/// Anımsatıcılar. EventKit ile **cihazda** okunur, hiçbir şey yazılmaz ve sunucuya gitmez.
@MainActor
@Observable
public final class AgendaService {
    public enum Access: Equatable { case notDetermined, granted, denied }

    public private(set) var events: [AgendaEvent] = []
    public private(set) var reminders: [AgendaReminder] = []
    public private(set) var eventAccess: Access = .notDetermined
    public private(set) var reminderAccess: Access = .notDetermined
    /// Demo kipte örnek veri gösterilir; izin satırları çıkmaz.
    public private(set) var isDemo = false

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?
    private var lastDayEnd: Date?

    public init() {}

    static func access(_ type: EKEntityType) -> Access {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        default: .denied          // reddedildi, kısıtlı ya da yalnız-yazma: okunamaz
        }
    }

    /// İzin durumunu ve listeleri tazeler. İzin istemez.
    public func refresh(demo: Bool, dayEnd: Date?) async {
        lastDayEnd = dayEnd
        isDemo = demo
        if demo { loadDemo(); return }
        eventAccess = Self.access(.event)
        reminderAccess = Self.access(.reminder)
        observeChanges()
        let now = Date()
        let end = dayEnd ?? Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now
        events = eventAccess == .granted ? loadEvents(from: now, to: end) : []
        reminders = reminderAccess == .granted ? await loadReminders(now: now, until: end) : []
    }

    /// İzin ister (yalnız kullanıcı satıra dokununca); sonucu döner: false ise Ayarlar gerekir.
    public func requestEvents() async -> Bool {
        guard Self.access(.event) == .notDetermined else { return Self.access(.event) == .granted }
        _ = try? await store.requestFullAccessToEvents()
        await refresh(demo: isDemo, dayEnd: lastDayEnd)
        return eventAccess == .granted
    }

    public func requestReminders() async -> Bool {
        guard Self.access(.reminder) == .notDetermined else { return Self.access(.reminder) == .granted }
        _ = try? await store.requestFullAccessToReminders()
        await refresh(demo: isDemo, dayEnd: lastDayEnd)
        return reminderAccess == .granted
    }

    private func observeChanges() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.refresh(demo: self.isDemo, dayEnd: self.lastDayEnd)
            }
        }
    }

    private func loadEvents(from now: Date, to end: Date) -> [AgendaEvent] {
        guard end > now else { return [] }
        let cal = Calendar.current
        let nextMidnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? end
        let pred = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        return store.events(matching: pred)
            // Gün sınırı 05:00 olduğundan pencere ertesi takvim gününe taşabilir; yarının tüm-gün etkinliği bugüne yazılmaz.
            .filter { !$0.isAllDay || $0.startDate < nextMidnight }
            .filter { $0.status != .canceled }
            .sorted { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) }
            .map { e in
                AgendaEvent(id: (e.eventIdentifier ?? UUID().uuidString) + "@\(e.startDate.timeIntervalSince1970)",
                            title: e.title?.isEmpty == false ? e.title! : "Adsız etkinlik",
                            start: e.startDate, end: e.endDate, isAllDay: e.isAllDay,
                            location: e.location?.isEmpty == false ? e.location : nil,
                            color: e.calendar.cgColor.flatMap(Self.rgb))
            }
    }

    private func loadReminders(now: Date, until end: Date) async -> [AgendaReminder] {
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        return await withCheckedContinuation { cont in
            store.fetchReminders(matching: pred) { found in
                let out: [AgendaReminder] = (found ?? []).compactMap { r in
                    guard let comps = r.dueDateComponents, let due = cal.date(from: comps) else { return nil }
                    let hasTime = comps.hour != nil
                    return AgendaReminder(id: r.calendarItemIdentifier,
                                          title: r.title?.isEmpty == false ? r.title! : "Adsız anımsatıcı",
                                          due: due, hasTime: hasTime,
                                          overdue: hasTime ? due < now : due < today)
                }
                .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
                cont.resume(returning: out)
            }
        }
    }

    static func rgb(_ c: CGColor) -> [Double]? {
        guard let s = CGColorSpace(name: CGColorSpace.sRGB),
              let k = c.converted(to: s, intent: .defaultIntent, options: nil)?.components, k.count >= 3 else { return nil }
        return [Double(k[0]), Double(k[1]), Double(k[2])]
    }

    /// Demo: saate göre kayan örnek bir ders günü. EventKit'e dokunmaz.
    private func loadDemo() {
        let now = Date()
        func at(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }
        eventAccess = .granted
        reminderAccess = .granted
        events = [
            AgendaEvent(id: "d1", title: "Sayısal Analiz", start: at(35), end: at(125), isAllDay: false,
                        location: "B Blok 204", color: [0.20, 0.47, 0.96]),
            AgendaEvent(id: "d2", title: "Proje toplantısı", start: at(170), end: at(215), isAllDay: false,
                        location: "Kütüphane, çalışma odası 3", color: [0.19, 0.69, 0.35]),
        ]
        reminders = [
            AgendaReminder(id: "r1", title: "Kütüphane kitabını iade et", due: at(-26 * 60), hasTime: false, overdue: true),
            AgendaReminder(id: "r2", title: "Laboratuvar raporunu yükle", due: at(150), hasTime: true, overdue: false),
        ]
    }
}
#endif
