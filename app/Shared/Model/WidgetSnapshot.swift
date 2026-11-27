import Foundation

/// Telefon widget'ının gösterdiği günün özeti (Osman, 25 Kas 2026: "telefon widget'ı yapalım").
/// Widget sunucudan bugünü kendi çeker (`GET /v1/days/<bugün>`), bu yapıya indirger ve son iyi
/// hâli kendi kabında saklar; ağ yoksa onu "son" saatiyle gösterir.
public struct WidgetSnapshot: Codable, Hashable, Sendable {
    public enum Now: Codable, Hashable, Sendable {
        /// Süren ya da az önce biten durak.
        case at(place: String, since: Date)
        /// Son öge yolculuk.
        case moving(mode: ActivityType, since: Date)
        case unknown
    }

    public struct Stop: Codable, Hashable, Sendable {
        public var place: String
        public var start: Date
        public var end: Date?
    }

    public var day: String
    public var now: Now
    /// Günün durakları, eskiden yeniye.
    public var stops: [Stop]
    public var distanceM: Double
    public var entries: Int
    public var fetchedAt: Date
    /// Günün kart harcaması (TL) ve işlem sayısı (25 Kas, Osman: "harcama bilgisi ekle").
    public var spendTRY: Double?
    public var spendCount: Int?

    /// Anahtarlıkta paylaşılan hesap adları (uygulama yazar, widget okur).
    public static let tokenAccount = "token"
    public static let serverAccount = "server"
    public static let kind = "IkarusBugun"
    /// Uygulamayı kayıtla açan bağlantı.
    public static let recordURL = URL(string: "ikarus://kayit")!
    public static let todayURL = URL(string: "ikarus://bugun")!

    /// Biten durak bu kadar yeniyse hâlâ "orada" sayılır: sunucu durağı bir sonraki noktaya
    /// kadar kapatabilir, ev gibi yerde uzun süre yeni nokta gelmeyebilir.
    static let stillThere: TimeInterval = 45 * 60

    public static func make(_ d: Day, now: Date = Date()) -> WidgetSnapshot {
        var stops: [Stop] = []
        var meters = 0.0
        for item in d.timeline {
            switch item {
            case .stay(let s): stops.append(Stop(place: name(s.place), start: s.start, end: s.end))
            case .move(let m): meters += m.distanceM ?? 0
            }
        }
        var state = Now.unknown
        switch d.timeline.last {
        case .stay(let s)?:
            if s.end == nil || now.timeIntervalSince(s.end!) < stillThere { state = .at(place: name(s.place), since: s.start) }
        case .move(let m)?:
            if m.end == nil || now.timeIntervalSince(m.end!) < stillThere { state = .moving(mode: m.mode, since: m.start) }
        case nil: break
        }
        let spends = d.harcamalar.filter { $0.para == "TRY" && $0.tutar > 0 }
        return WidgetSnapshot(day: d.day, now: state, stops: stops, distanceM: meters,
                              entries: d.entries.count, fetchedAt: now,
                              spendTRY: spends.map(\.tutar).reduce(0, +), spendCount: spends.count)
    }

    static func name(_ p: Place) -> String {
        let n = (p.name ?? "").trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "Adsız yer" : n
    }

    public static let placeholder = WidgetSnapshot(
        day: DayLogic.dayKey(for: Date()),
        now: .at(place: "Ev", since: Date().addingTimeInterval(-2 * 3600)),
        stops: [Stop(place: "Kampüs", start: Date().addingTimeInterval(-7 * 3600), end: Date().addingTimeInterval(-4 * 3600)),
                Stop(place: "Kafe", start: Date().addingTimeInterval(-3.5 * 3600), end: Date().addingTimeInterval(-2.4 * 3600)),
                Stop(place: "Ev", start: Date().addingTimeInterval(-2 * 3600), end: nil)],
        distanceM: 12_400, entries: 2, fetchedAt: Date(), spendTRY: 284.5, spendCount: 3)
}
