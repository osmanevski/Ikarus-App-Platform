import Foundation
import EventKit

// MARK: - Eylemi yapan katman (telefon ve Mac ortak, 21 Kas)
//
// İkarus'un önerdiği işi Osman "Ekle" dedikten sonra yapar. Anımsatıcı ve takvim olayı cihazda
// (EventKit) yazılır: anında Apple Takvim'de görünür, hedef Google takvimiyse Apple onu Google'a
// kendisi gönderir (Osman: Apple'la senkron, Google'da canlı yedek). Varsayılan hedef Google'daki
// "Kişisel" takvimi. Her olaya iş kimliği notla iliştirilir; aynı iş ikinci kez yazılmaz.
// Koleksiyon kaydı ve günlüğe ek mevcut API yollarından. Demo kipte hiçbir yere yazılmaz.

@MainActor
public enum IkarusActions {
    private static let store = EKEventStore()

    public enum Failure: LocalizedError {
        case denied(String), noCalendar(String), conflict(String), failed(String)
        public var errorDescription: String? {
            switch self {
            case .denied(let s), .noCalendar(let s), .conflict(let s), .failed(let s): s
            }
        }
    }

    /// İşi yapar; kartta gösterilecek kısa sonucu döndürür.
    public static func perform(_ a: IkarusAction, model: AppModel) async throws -> String {
        if model.demoMode { return "Demo: yapılmış sayılır, hiçbir yere yazılmadı" }
        switch a.kind {
        case .reminder: return try await reminder(a)
        case .event: return try await event(a)
        case .collectionAdd: return try await collection(a, model)
        case .collectionEdit: return try await collectionEdit(a, model)
        case .journalAppend: return try await journal(a, model)
        }
    }

    // MARK: Takvim seçimi

    public struct CalendarChoice: Identifiable, Hashable {
        public var id: String
        public var title: String
        public var source: String
        public var color: [Double]?
    }

    /// İzin ister (yalnız Osman "Ekle"ye ya da takvim seçiciye dokununca).
    static func eventAccess() async -> Bool {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { return true }
        return (try? await store.requestFullAccessToEvents()) == true
    }

    /// Yazılabilen takvimler; Google "Kişisel" başta.
    public static func writableCalendars() async -> [CalendarChoice] {
        guard await eventAccess() else { return [] }
        return store.calendars(for: .event).filter(\.allowsContentModifications)
            .map { CalendarChoice(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title,
                                  color: $0.cgColor.flatMap(AgendaService.rgb)) }
            .sorted { (rank($0), $0.source, $0.title) < (rank($1), $1.source, $1.title) }
    }

    static func rank(_ c: CalendarChoice) -> Int { isPreferred(title: c.title, source: c.source) ? 0 : 1 }

    /// Varsayılan hedef: Google hesabındaki "Kişisel" (genel işler takvimi, 10 Eylül 2026).
    static func isPreferred(title: String, source: String) -> Bool {
        let t = title.lowercased(with: Locale(identifier: "tr_TR"))
        guard t == "kişisel" || t == "kisisel" else { return false }
        return source.lowercased().contains("google") || source.contains("@")
    }

    static func targetCalendar(_ id: String?) -> EKCalendar? {
        if let id, let c = store.calendar(withIdentifier: id), c.allowsContentModifications { return c }
        let all = store.calendars(for: .event).filter(\.allowsContentModifications)
        return all.first { isPreferred(title: $0.title, source: $0.source.title) }
            ?? all.first { $0.title.lowercased(with: Locale(identifier: "tr_TR")) == "kişisel" }
            ?? store.defaultCalendarForNewEvents
    }

    /// Notta taşınan iş kimliği: aynı iş ikinci kez gelirse (iki dokunuş, tekrar deneme) yeni olay açılmaz.
    static func marker(_ a: IkarusAction) -> String { "İkarus · \(a.key)" }

    // MARK: Yazma

    static func event(_ a: IkarusAction) async throws -> String {
        guard await eventAccess() else {
            throw Failure.denied("Takvim izni yok. Ayarlar → Gizlilik → Takvimler'den İkarus'a tam erişim ver.")
        }
        guard let cal = targetCalendar(a.calendarID), let start = a.start, let end = a.effectiveEnd else {
            throw Failure.noCalendar("Yazılabilir takvim ya da başlangıç saati yok.")
        }
        let mark = marker(a)
        let near = store.predicateForEvents(withStart: start.addingTimeInterval(-86400), end: end.addingTimeInterval(86400),
                                            calendars: [cal])
        if store.events(matching: near).contains(where: { ($0.notes ?? "").contains(mark) }) {
            return "Zaten eklenmiş (\(cal.title))"
        }
        let e = EKEvent(eventStore: store)
        e.title = a.title
        e.calendar = cal
        if a.allDay == true {
            e.isAllDay = true
            e.startDate = Calendar.current.startOfDay(for: start)
            e.endDate = e.startDate
        } else {
            e.startDate = start
            e.endDate = end
        }
        if let loc = a.location?.ikTrimmed, !loc.isEmpty { e.location = loc }
        e.notes = mark
        do { try store.save(e, span: .thisEvent, commit: true) } catch { throw Failure.failed("Olay kaydedilemedi: \(error.localizedDescription)") }
        return "\(cal.title) takvimine eklendi"
    }

    static func reminder(_ a: IkarusAction) async throws -> String {
        guard (try? await store.requestFullAccessToReminders()) == true else {
            throw Failure.denied("Anımsatıcılar izni yok. Ayarlar → Gizlilik → Anımsatıcılar'dan İkarus'a izin ver.")
        }
        guard let list = store.defaultCalendarForNewReminders() else {
            throw Failure.noCalendar("Varsayılan anımsatıcı listesi bulunamadı.")
        }
        let r = EKReminder(eventStore: store)
        r.title = a.title
        r.calendar = list
        r.notes = marker(a)
        if let due = a.due {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            r.addAlarm(EKAlarm(absoluteDate: due))
        }
        do { try store.save(r, commit: true) } catch { throw Failure.failed("Anımsatıcı kaydedilemedi: \(error.localizedDescription)") }
        return "Anımsatıcılar'a eklendi (\(list.title))"
    }

    static func collection(_ a: IkarusAction, _ model: AppModel) async throws -> String {
        guard let key = a.collection else { throw Failure.failed("Koleksiyon seçilmedi.") }
        let data = a.fields?.mapValues { FieldValue.text($0) }
        guard await model.saveItem(key, ref: nil, CollectionItemEdit(title: a.title, data: data?.isEmpty == false ? data : nil)) else {
            throw Failure.failed(model.banner ?? "Kayıt eklenemedi.")
        }
        return "\(label(key, model)) koleksiyonuna eklendi"
    }

    /// Kaydı düzeltme: yalnız kartta görünen değişiklikler yazılır; boş "yeni" değer alanı boşaltır.
    static func collectionEdit(_ a: IkarusAction, _ model: AppModel) async throws -> String {
        guard let key = a.collection, let ref = a.ref, let changes = a.changes, !changes.isEmpty else {
            throw Failure.failed("Düzeltilecek kayıt belli değil.")
        }
        var data: [String: FieldValue] = [:]
        var title: String?
        for c in changes {
            if c.key == "title" { title = c.to } else { data[c.key] = c.to.isEmpty ? .null : .text(c.to) }
        }
        guard await model.saveItem(key, ref: ref, CollectionItemEdit(title: title, data: data.isEmpty ? nil : data)) else {
            throw Failure.failed(model.banner ?? "Kayıt düzeltilemedi.")
        }
        return "\(title ?? a.title) düzeltildi"
    }

    /// Günlüğe ek: belge önce sunucudan alınır, metin SONUNA eklenir; hiçbir zaman üzerine yazılmaz.
    static func journal(_ a: IkarusAction, _ model: AppModel) async throws -> String {
        guard let day = a.day, let body = a.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty else {
            throw Failure.failed("Eklenecek metin yok.")
        }
        // Bugünse "Yaz" ile aynı yol: yazılı kayıt olur, Akış'ta o saatte görünür (22 Kas, Osman:
        // "günlüğe kaydetti ama akışta görünmüyor"). Geçmiş güne ek, o günün belgesinin sonuna gider.
        if day == model.todayKey {
            model.banner = nil
            await model.saveText(body)
            if let b = model.banner { throw Failure.failed(b) }
            return "Bugünün akışına eklendi"
        }
        await model.load(day)
        if let err = model.dayErrors[day] { throw Failure.failed("Gün yüklenemedi: \(err)") }
        let ed = model.docEditor(day)
        let cur = ed.text.trimmingCharacters(in: .whitespacesAndNewlines)
        ed.edit(cur.isEmpty ? body : cur + "\n\n" + body)
        await ed.flush()
        switch ed.state {
        case .conflict(let m): throw Failure.conflict("Günlük başka yerde değişmiş: \(m)")
        case .failed(let m): throw Failure.failed("Günlük kaydedilemedi: \(m)")
        default: return "\(DefterFormat.dayTitle(day)) günlüğüne eklendi"
        }
    }

    public static func label(_ key: String, _ model: AppModel) -> String {
        guard let h = model.home else { return key }
        return (h.collections + h.links + h.archive).first { $0.key == key }?.label ?? key
    }
}
