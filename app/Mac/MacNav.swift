import SwiftUI
import Observation

/// Mac'in bölümleri telefonun sekmeleri değildir: gün tek bir çalışma alanıdır (yazı, kayıtlar,
/// çizelge yan yana), İkarus her bölümde açılabilen bir yan bölmedir, Ayarlar ayrı penceredir.
enum MacSection: String, Hashable, CaseIterable {
    case day, journal, notes, alerts

    var title: String {
        switch self {
        case .day: "Gün"
        case .journal: "Günlük"
        case .notes: "Notlar"
        case .alerts: "Bildirimler"
        }
    }
    var symbol: String {
        switch self {
        case .day: "sun.max"
        case .journal: "calendar"
        case .notes: "note.text"
        case .alerts: "bell"
        }
    }
}

/// Mac penceresinin gezinme durumu. Gösterilen gün modelde (`timelineDay`) durur; gerisi burada.
@MainActor @Observable
final class MacNav {
    var section: MacSection = .day
    /// Notlar'da açık koleksiyon (nil: genel bakış).
    var collection: String?
    /// Okuma bölmesinde açık not ve (varsa) üstünde açık PDF.
    var noteRef: String?
    var noteTitle: String?
    var pdf: CoursePdf?
    /// Üst çubuktaki arama: doluyken çalışma alanı sonuçları gösterir.
    var query = ""
    var askOpen: Bool { didSet { UserDefaults.standard.set(askOpen, forKey: Self.askKey) } }
    /// Menü komutlarının görünümlere ilettiği istekler (değer değişince görünüm tepki verir).
    var searchFocus = 0
    /// Komut paleti (⌘K) açık mı.
    var paletteOpen = false
    var editDoc = 0
    /// Günlük'te Yerler haritası açık mı (kapalıyken gün akışı).
    var journalMap = false
    /// Günlük'te istatistik paneli (23 Kas). Haritayla aynı anda açık olmaz.
    var journalStats = false
    /// Geri düğmesinin geçmişi; `place` değişince MacRoot kaydeder.
    var history = MacHistory()
    /// Geri giderken yapılan değişiklik geçmişe yeni adım olarak yazılmaz.
    @ObservationIgnored var restoring = false
    @ObservationIgnored weak var model: AppModel?
    /// Gün bölümünün Takvim görünümü (Gün · Hafta · Ay · Yıl) ve cihazdaki takvim katmanı.
    var calendarMode: MacCalendarMode { didSet { UserDefaults.standard.set(calendarMode.rawValue, forKey: "mac.calendarMode") } }
    let calendar = MacCalendarStore()

    static let askKey = "mac.askOpen"

    init(model: AppModel) {
        self.model = model
        askOpen = UserDefaults.standard.bool(forKey: Self.askKey)
        calendarMode = (AppModel.arg("-macMode") ?? UserDefaults.standard.string(forKey: "mac.calendarMode"))
            .flatMap(MacCalendarMode.init(rawValue:)) ?? .day
        // Ekran görüntüsü ve deneme için başlatma argümanları.
        if let s = AppModel.arg("-macSection").flatMap(MacSection.init(rawValue:)) { section = s }
        if let c = AppModel.arg("-openCollection") { section = .notes; collection = c }
        if let a = AppModel.arg("-macAsk") { askOpen = a == "1" }
        if let q = AppModel.arg("-macQuery") { query = q }
        if AppModel.arg("-macJournalMap") != nil { section = .journal; journalMap = true }
        if AppModel.arg("-macJournalStats") != nil { section = .journal; journalStats = true }
        // `-macZoom` yalnız o açılış: init'te atama didSet'i çalıştırmaz, ayara yazılmaz.
        if let z = AppModel.arg("-macZoom").flatMap(Int.init) { zoom = MacZoom.clamp(z) }
        MacZoom.apply(zoom)
        if AppModel.arg("-macPalette") != nil { paletteOpen = true }
    }

    var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    func show(_ s: MacSection) {
        query = ""
        if s == .notes {
            // Koleksiyonlar kenar çubuğunda; Notlar açık olanı ya da ilkini gösterir.
            if collection == nil, let first = model?.home?.collections.first?.key { openCollection(first); return }
        }
        section = s
    }

    /// Hafta görünümünde görünen ilk gün; nil: seçili günün haftası (pazartesiden).
    /// Yatay kaydırma bunu gün gün değiştirir; başka bir gezinme haftayı pazartesiye döndürür.
    var weekStart: String?

    /// Yazı boyutu adımı (`MacZoom.steps` içinde).
    /// Yazı boyutu adımı (`MacZoom.scales` içinde). Değişince ölçek hemen uygulanır ve kaydedilir.
    var zoom: Int = MacZoom.load() { didSet { MacZoom.apply(zoom); MacZoom.save(zoom) } }
    func zoomBy(_ d: Int) { zoom = MacZoom.clamp(zoom + d) }

    /// Ay/Yıl görünümünde gösterilen dönem; nil: seçili günün ayı/yılı. Takvim gibi geleceğe de
    /// gidilir (planlar EventKit'ten), seçili gün yine bugünü geçmez.
    var periodKey: String?

    /// Ay/Yıl'ın gösterdiği gün: gezilen dönem ya da seçili gün.
    var shownKey: String {
        periodKey ?? model?.timelineDay ?? ""
    }

    var weekKeys: [String] {
        guard let model else { return [] }
        return weekStart.map { MacCalendar.days(from: $0, count: 7) } ?? MacCalendar.weekKeys(containing: model.timelineDay)
    }

    /// Kaydırmanın vardığı başlangıç; seçili gün de oraya gelir.
    func setWeekStart(_ s: String) {
        guard let model else { return }
        let start = s
        weekStart = start
        model.timelineDay = min(start, model.todayKey)
    }

    func openDay(_ key: String) {
        guard let model else { return }
        weekStart = nil
        periodKey = nil
        model.timelineDay = min(key, model.todayKey)
        query = ""
        section = .day
    }

    /// Takvim görünümünü değiştirir; Gün bölümüne geçer.
    func setMode(_ m: MacCalendarMode) {
        if m != calendarMode { weekStart = nil; periodKey = nil }
        calendarMode = m
        query = ""
        section = .day
    }

    /// Bir güne tıklamak: Gün görünümünde o gün.
    func openDayView(_ key: String) {
        calendarMode = .day
        openDay(key)
    }

    /// Araç çubuğu okları: görünüme göre gün, hafta, ay ya da yıl.
    func shiftPeriod(_ by: Int) {
        guard let model else { return }
        if calendarMode == .week, let s = weekKeys.first { setWeekStart(DayLogic.shift(s, by: 7 * by)); return }
        if calendarMode == .month || calendarMode == .year {
            let next = MacCalendar.shift(shownKey, mode: calendarMode, by: by)
            model.timelineDay = min(next, model.todayKey)
            periodKey = next > model.todayKey ? next : nil
            query = ""
            return
        }
        openDay(MacCalendar.shift(model.timelineDay, mode: calendarMode, by: by))
    }

    func shiftDay(_ by: Int) {
        guard let model else { return }
        openDay(DayLogic.shift(model.timelineDay, by: by))
    }

    func openCollection(_ key: String) {
        // "Günlükler" arşiv kartı ayrı bir liste değil, Günlük bölümünün kendisidir.
        if key == "gunluk" { show(.journal); return }
        query = ""
        noteRef = nil; noteTitle = nil; pdf = nil
        collection = key
        section = .notes
    }

    func openNote(_ ref: String, collection key: String?) {
        query = ""
        if let key, key != collection { collection = key }
        pdf = nil
        if noteRef != ref { noteTitle = nil }
        noteRef = ref
        section = .notes
    }

    func closeNote() { noteRef = nil; noteTitle = nil; pdf = nil }

    func toggleAsk() { askOpen.toggle() }

    /// Açık sayfa (arama geçicidir, sayfa sayılmaz).
    var place: MacPlace {
        MacPlace(section: section.rawValue, collection: section == .notes ? collection : nil,
                 noteRef: section == .notes ? noteRef : nil, day: section == .day ? model?.timelineDay : nil)
    }

    func recordMove(from old: MacPlace, to new: MacPlace) {
        if restoring { restoring = false; return }
        history.moved(from: old, to: new)
    }

    func goBack() {
        guard let p = history.pop(current: place), let s = MacSection(rawValue: p.section) else { return }
        restoring = true
        query = ""
        pdf = nil
        if p.noteRef != noteRef { noteTitle = nil }
        collection = p.collection
        noteRef = p.noteRef
        if let d = p.day { model?.timelineDay = d }
        section = s
    }
    func focusSearch() { searchFocus += 1 }

    /// İkarus'un kaynak çipi: ilgili güne, nota ya da koleksiyona götürür.
    func open(_ s: AskSource) async {
        switch s.kind {
        case .note: openNote(s.ref, collection: s.collection)
        case .collection: openCollection(s.collection ?? s.ref)
        case .day, .entry: if let d = await model?.dayKey(for: s) { openDay(d) }
        }
    }

    func open(_ r: SearchResult) {
        switch r.kind {
        case .note: openNote(r.ref, collection: r.collection)
        case .day: openDay(r.day ?? r.ref)
        case .entry: if let d = r.day { openDay(d) }
        }
    }

    func label(for key: String) -> String? {
        guard let h = model?.home else { return nil }
        return (h.collections + h.links + h.archive).first { $0.key == key }?.label
    }

    /// Açık ekranın İkarus bağlamı: bölme açıkken çip olarak görünür.
    var context: AskContextItem? {
        guard let model, !searching else { return nil }
        switch section {
        case .day:
            let d = model.timelineDay
            return .day(d, title: d == model.todayKey ? "Bugün" : DefterFormat.dayTitle(d))
        case .journal:
            return nil
        case .alerts:
            return .alerts
        case .notes:
            if let noteRef { return .note(noteRef, title: noteTitle ?? "Not") }
            if let collection { return .collection(collection, title: label(for: collection) ?? collection) }
            return .home
        }
    }
}
