import Foundation

// İkarus'un önerdiği işler (v1.8). Kural: İkarus sorar, Osman "Ekle" demeden hiçbir şey yazılmaz.
// Öneri iki yoldan gelir: sunucunun `/v1/ask` cevabındaki `actions` alanı, ya da (eski sunucu,
// deneme motoru) cevap metnindeki ```ikarus-eylem bloğu. Komut paleti de aynı kartı üretir.

/// Önerilen tek iş. Alanlar kartta düzenlenebilir; onaydan sonra cihazda ya da API'de yapılır.
public struct IkarusAction: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Anımsatıcı (cihazda, EventKit). `due` isteğe bağlı.
        case reminder
        /// Takvim olayı (cihazda, EventKit). `start` zorunlu, `end` yoksa bir saat.
        case event
        /// Koleksiyona kayıt (`createItem`). `collection` anahtarı, `title`, isteğe bağlı `fields`.
        case collectionAdd = "collection_add"
        /// Var olan koleksiyon kaydını düzeltme (22 Kas): `ref` sunucunun bulduğu kayıt, `changes`
        /// eski → yeni; Osman "Uygula" deyince `patchItem`. Kayıt silinmez.
        case collectionEdit = "collection_edit"
        /// Günün günlüğüne ek (`DocEditor`): `body` belgenin sonuna eklenir, üzerine yazılmaz.
        case journalAppend = "journal_append"
    }

    public var id = UUID()
    public var kind: Kind
    public var title: String
    public var due: Date?
    public var start: Date?
    public var end: Date?
    public var collection: String?
    public var fields: [String: String]?
    public var day: String?
    public var body: String?
    /// Olayın yeri (davetiyedeki salon gibi).
    public var location: String?
    /// Tüm gün etkinliği (26 Kas: saat söylenmeyen istek takvime o güne tüm gün düşer).
    public var allDay: Bool?
    /// Yazılacak takvimin kimliği (EventKit). nil: varsayılan (Google "Kişisel", yoksa cihazın varsayılanı).
    public var calendarID: String?
    /// Düzeltme kartı: kaydın ref'i, yeni ad ve gösterilecek değişiklikler.
    public var ref: String?
    public var newTitle: String?
    public var changes: [Change]?

    public struct Change: Codable, Hashable, Sendable {
        public var key: String
        public var label: String
        public var from: String
        public var to: String
    }

    enum CodingKeys: String, CodingKey {
        case kind, title, due, start, end, collection, fields, day, body, location, ref, changes
        case newTitle = "new_title"
        case allDay = "all_day"
    }

    public init(kind: Kind, title: String, due: Date? = nil, start: Date? = nil, end: Date? = nil,
                collection: String? = nil, fields: [String: String]? = nil, day: String? = nil, body: String? = nil) {
        self.kind = kind; self.title = title; self.due = due; self.start = start; self.end = end
        self.collection = collection; self.fields = fields; self.day = day; self.body = body
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        due = IkarusAction.date(c, .due)
        start = IkarusAction.date(c, .start)
        end = IkarusAction.date(c, .end)
        collection = try? c.decode(String.self, forKey: .collection)
        fields = try? c.decode([String: String].self, forKey: .fields)
        day = try? c.decode(String.self, forKey: .day)
        body = try? c.decode(String.self, forKey: .body)
        location = try? c.decode(String.self, forKey: .location)
        allDay = try? c.decode(Bool.self, forKey: .allDay)
        ref = try? c.decode(String.self, forKey: .ref)
        newTitle = try? c.decode(String.self, forKey: .newTitle)
        changes = try? c.decode([Change].self, forKey: .changes)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(title, forKey: .title)
        let f = IkarusAction.isoOut
        try c.encodeIfPresent(due.map(f.string(from:)), forKey: .due)
        try c.encodeIfPresent(start.map(f.string(from:)), forKey: .start)
        try c.encodeIfPresent(end.map(f.string(from:)), forKey: .end)
        try c.encodeIfPresent(collection, forKey: .collection)
        try c.encodeIfPresent(fields, forKey: .fields)
        try c.encodeIfPresent(day, forKey: .day)
        try c.encodeIfPresent(body, forKey: .body)
        try c.encodeIfPresent(location, forKey: .location)
        try c.encodeIfPresent(allDay, forKey: .allDay)
        try c.encodeIfPresent(ref, forKey: .ref)
        try c.encodeIfPresent(newTitle, forKey: .newTitle)
        try c.encodeIfPresent(changes, forKey: .changes)
    }

    /// Model tarihleri farklı biçimlerde yazabilir: tam ISO, saniyesiz, saat dilimsiz (İstanbul sayılır).
    static func date(_ c: KeyedDecodingContainer<CodingKeys>, _ k: CodingKeys) -> Date? {
        guard let s = try? c.decode(String.self, forKey: k) else { return nil }
        return parseDate(s)
    }

    public static func parseDate(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if let d = ISO8601DateFormatter().date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Istanbul")
        for p in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            f.dateFormat = p
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    static let isoOut: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.timeZone = TimeZone(identifier: "Europe/Istanbul")
        return f
    }()

    /// Kartta yapılabilir mi: başlık (günlükte gövde) ve türün zorunlu alanı dolu.
    public var isComplete: Bool {
        switch kind {
        case .reminder: !title.ikTrimmed.isEmpty
        case .event: !title.ikTrimmed.isEmpty && start != nil
        case .collectionAdd: !title.ikTrimmed.isEmpty && !(collection ?? "").ikTrimmed.isEmpty
        case .collectionEdit: ref != nil && collection != nil && !(changes ?? []).isEmpty
        case .journalAppend: !(body ?? "").ikTrimmed.isEmpty && day != nil
        }
    }

    /// İşin kalıcı anahtarı: kart yeniden çizilse de aynı kalır (çift yazmayı önler).
    public var key: String {
        let base = [kind.rawValue, title.ikTrimmed, start.map { IkarusAction.isoOut.string(from: $0) } ?? "",
                    due.map { IkarusAction.isoOut.string(from: $0) } ?? ""].joined(separator: "|")
        var h: UInt64 = 1469598103934665603
        for b in base.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 36)
    }

    /// Olayın bitişi: verilmediyse ya da başlangıçtan önceyse bir saat sonra.
    public var effectiveEnd: Date? {
        guard let start else { return nil }
        if allDay == true { return Calendar.current.startOfDay(for: start) }
        if let end, end > start { return end }
        return start.addingTimeInterval(3600)
    }
}

extension String {
    var ikTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Cevap metnindeki ```ikarus-eylem bloğu: JSON nesne ya da dizi. Blok metinden çıkarılır.
public enum IkarusActionBlock {
    public static let fence = "ikarus-eylem"

    /// (blok çıkarılmış cevap, bulunan eylemler). Bozuk JSON'da metin olduğu gibi kalır.
    public static func extract(_ answer: String) -> (text: String, actions: [IkarusAction]) {
        guard let open = answer.range(of: "```" + fence) else { return (answer, []) }
        let after = answer[open.upperBound...]
        guard let close = after.range(of: "```") else { return (answer, []) }
        let json = after[..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let data = Data(json.utf8)
        let dec = JSONDecoder()
        var actions: [IkarusAction] = []
        if let list = try? dec.decode([IkarusAction].self, from: data) { actions = list }
        else if let one = try? dec.decode(IkarusAction.self, from: data) { actions = [one] }
        else { return (answer, []) }
        let text = (answer[..<open.lowerBound] + answer[close.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, actions)
    }
}

/// Kendiliğinden öneri: sabah özeti ya da akşam "günü kapatalım mı". Bildirim değil, bölmede kart.
public enum IkarusNudge: String, Sendable, CaseIterable {
    case morning, evening

    /// Gün 05:00'te başlar. Sabah 05–11, akşam 19–05 (gece yarısından sonrası önceki günün akşamı).
    /// Akşam kartı yalnız günlük boşken çıkar; yazılmışsa kapatılacak bir şey yok.
    public static func due(hour: Int, docEmpty: Bool, dismissed: Set<IkarusNudge>) -> IkarusNudge? {
        if (5..<11).contains(hour), !dismissed.contains(.morning) { return .morning }
        if hour >= 19 || hour < 5, docEmpty, !dismissed.contains(.evening) { return .evening }
        return nil
    }

    public var title: String {
        switch self {
        case .morning: "Günaydın"
        case .evening: "Günü kapatalım mı?"
        }
    }

    public func message(entries: Int) -> String {
        switch self {
        case .morning: "Dünü özetleyip bugünün takvimine bakayım mı?"
        case .evening:
            entries > 0 ? "Bugün \(entries) kayıt bıraktın, günlük henüz boş. Kayıtlardan bir taslak çıkarayım; beğenirsen eklerim."
                        : "Günlük henüz boş. Duraklarından kısa bir taslak çıkarayım mı?"
        }
    }

    /// Kabul edilince İkarus'a giden soru.
    public var question: String {
        switch self {
        case .morning: "Dünü kısaca özetle ve bugün takvimimde ne var söyle."
        case .evening: "Bugünün günlüğüne kayıtlarımdan ve duraklarımdan kısa bir taslak yaz; günlüğe eklemeyi öner."
        }
    }

    public var accept: String {
        switch self {
        case .morning: "Özetle"
        case .evening: "Taslak çıkar"
        }
    }
}

/// Kayıttaki açık komuttan çıkan iş (25 Kas 2026): "… hatırlatıcı ekle" dediysen sunucu işi
/// çıkarır, telefon kart beklemeden yazar ve sonucu bildirir (`GET /v1/commands`).
public struct DeviceCommand: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var entryId: String
    public var action: IkarusAction
    public var excerpt: String?
    enum CodingKeys: String, CodingKey { case id, action, excerpt; case entryId = "entry_id" }
}

struct CommandsResponse: Codable { var commands: [DeviceCommand] }
