import Foundation

// API.md v1 (DONDURULDU) tipleri. Alan adları sözleşmeyle bire bir; Swift adları
// CodingKeys ile eşlenir. Bilinmeyen enum değerleri çözümlemeyi düşürmez.

// MARK: - Ortak

public struct GeoPoint: Codable, Hashable, Sendable {
    public var lat: Double
    public var lon: Double
    public var acc: Double?
}

public struct APIErrorBody: Codable, Sendable {
    public struct Inner: Codable, Sendable { public var code: String; public var message: String }
    public var error: Inner
}

public struct Health: Codable, Sendable {
    public var ok: Bool
    public var version: String?
    public var engine: String?
}

// MARK: - Konum ve hareket (yükleme)

public enum PointSource: String, Codable, Sendable {
    case visitArrival = "visit_arrival"
    case visitDeparture = "visit_departure"
    case significant, record, manual
    /// Fotoğraflar kitaplığındaki bir çekimin saati ve konumu (görüntü gönderilmez).
    case photo
}

public struct LocationPoint: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var ts: Date
    public var lat: Double
    public var lon: Double
    public var acc: Double
    public var source: PointSource
    public var speed: Double?

    public init(id: String = UUID().uuidString.lowercased(), ts: Date, lat: Double, lon: Double,
                acc: Double, source: PointSource, speed: Double? = nil) {
        self.id = id; self.ts = ts; self.lat = lat; self.lon = lon
        self.acc = acc; self.source = source; self.speed = speed
    }

    // speed null da olsa anahtar gönderilsin (sözleşme örneğiyle aynı biçim).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(ts, forKey: .ts)
        try c.encode(lat, forKey: .lat); try c.encode(lon, forKey: .lon)
        try c.encode(acc, forKey: .acc); try c.encode(source, forKey: .source)
        try c.encode(speed, forKey: .speed)
    }
}

public enum ActivityType: String, Codable, Sendable, CaseIterable {
    case stationary, walking, running, cycling, automotive, unknown
    /// Yalnız sunucunun çizelgesinden gelir (hızdan çıkarılan uçuş); hareket sensörü bunu bilmez.
    case flight
    /// Toplu taşıma: yalnız Google geçmişinden gelir (CoreMotion ayırmaz).
    case bus, tram, subway, train, ferry
}

public enum ActivityConfidence: String, Codable, Sendable { case low, medium, high }

public struct ActivitySegment: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var type: ActivityType
    public var confidence: ActivityConfidence
    public init(start: Date, end: Date, type: ActivityType, confidence: ActivityConfidence) {
        self.start = start; self.end = end; self.type = type; self.confidence = confidence
    }
}

public struct LocationsResult: Codable, Sendable { public var accepted: Int; public var duplicates: Int? }
public struct ActivitiesResult: Codable, Sendable { public var accepted: Int }

// MARK: - Kayıt

public enum EntryKind: String, Codable, Sendable { case voice, text }

public enum EntryStatus: String, Codable, Sendable {
    case queued, transcribing, done, failed
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = EntryStatus(rawValue: raw) ?? .queued
    }
}

public enum AudioState: String, Codable, Sendable {
    case pending, local, uploaded, missing
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AudioState(rawValue: raw) ?? .pending
    }
}

public struct EntryAudio: Codable, Hashable, Sendable {
    public var state: AudioState
    public var driveId: String?
    enum CodingKeys: String, CodingKey { case state; case driveId = "drive_id" }
}

/// `POST /v1/entries` içindeki `meta` alanı.
public struct EntryMeta: Codable, Hashable, Sendable {
    public var id: String
    public var createdAt: Date
    public var kind: EntryKind
    public var text: String?
    public var lat: Double?
    public var lon: Double?
    public var acc: Double?
    public var durationS: Double?

    enum CodingKeys: String, CodingKey {
        case id, kind, text, lat, lon, acc
        case createdAt = "created_at"
        case durationS = "duration_s"
    }

    public init(id: String = UUID().uuidString.lowercased(), createdAt: Date, kind: EntryKind,
                text: String? = nil, lat: Double? = nil, lon: Double? = nil, acc: Double? = nil,
                durationS: Double? = nil) {
        self.id = id; self.createdAt = createdAt; self.kind = kind; self.text = text
        self.lat = lat; self.lon = lon; self.acc = acc; self.durationS = durationS
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(createdAt, forKey: .createdAt)
        try c.encode(kind, forKey: .kind); try c.encode(text, forKey: .text)
        try c.encode(lat, forKey: .lat); try c.encode(lon, forKey: .lon)
        try c.encode(acc, forKey: .acc); try c.encode(durationS, forKey: .durationS)
    }
}

public struct Entry: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var day: String
    public var createdAt: Date
    public var kind: EntryKind
    public var text: String?
    public var transcript: String?
    public var transcriptKind: String?
    public var status: EntryStatus
    public var error: String?
    public var durationS: Double?
    public var audio: EntryAudio?
    public var location: GeoPoint?
    public var stayId: String?

    enum CodingKeys: String, CodingKey {
        case id, day, kind, text, transcript, status, error, audio, location
        case createdAt = "created_at"
        case transcriptKind = "transcript_kind"
        case durationS = "duration_s"
        case stayId = "stay_id"
    }

    public init(id: String, day: String, createdAt: Date, kind: EntryKind, text: String? = nil,
                transcript: String? = nil, transcriptKind: String? = nil, status: EntryStatus,
                error: String? = nil, durationS: Double? = nil, audio: EntryAudio? = nil,
                location: GeoPoint? = nil, stayId: String? = nil) {
        self.id = id; self.day = day; self.createdAt = createdAt; self.kind = kind
        self.text = text; self.transcript = transcript; self.transcriptKind = transcriptKind
        self.status = status; self.error = error; self.durationS = durationS; self.audio = audio
        self.location = location; self.stayId = stayId
    }

    /// Ekranda gösterilecek metin: yazılı notta metin, seste döküm.
    public var body: String? { kind == .text ? text : transcript }
}

// MARK: - Gün

public struct Place: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    public var namedBy: String?
    public var lat: Double
    public var lon: Double
    enum CodingKeys: String, CodingKey { case id, name, lat, lon; case namedBy = "named_by" }
}

/// v1.9 `GET /v1/places/days`: yer ve o yerde geçen günler (yeniden eskiye).
public struct PlaceDays: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    public var namedBy: String?
    public var lat: Double
    public var lon: Double
    public var days: [String]
    enum CodingKeys: String, CodingKey { case id, name, lat, lon, days; case namedBy = "named_by" }
    public init(id: String, name: String?, namedBy: String? = nil, lat: Double, lon: Double, days: [String]) {
        self.id = id; self.name = name; self.namedBy = namedBy; self.lat = lat; self.lon = lon; self.days = days
    }
}

public struct Stay: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var start: Date
    /// Süren durakta sunucu `null` dönebilir (sözleşme yazmıyor; hoşgörü).
    public var end: Date?
    public var place: Place
    public var entryIds: [String]
    enum CodingKeys: String, CodingKey { case id, start, end, place; case entryIds = "entry_ids" }
}

public struct Move: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var start: Date
    public var end: Date?
    public var mode: ActivityType
    public var distanceM: Double?
    public var path: [[Double]]
    public var entryIds: [String]
    enum CodingKeys: String, CodingKey {
        case id, start, end, mode, path
        case distanceM = "distance_m"
        case entryIds = "entry_ids"
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decodeIfPresent(Date.self, forKey: .end)
        let raw = try c.decodeIfPresent(String.self, forKey: .mode) ?? "unknown"
        mode = ActivityType(rawValue: raw) ?? .unknown
        distanceM = try c.decodeIfPresent(Double.self, forKey: .distanceM)
        path = try c.decodeIfPresent([[Double]].self, forKey: .path) ?? []
        entryIds = try c.decodeIfPresent([String].self, forKey: .entryIds) ?? []
    }
}

public enum TimelineItem: Codable, Hashable, Sendable, Identifiable {
    case stay(Stay)
    case move(Move)

    enum TypeKey: String, CodingKey { case type }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TypeKey.self)
        switch try c.decode(String.self, forKey: .type) {
        case "stay": self = .stay(try Stay(from: decoder))
        default: self = .move(try Move(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: TypeKey.self)
        switch self {
        case .stay(let s): try c.encode("stay", forKey: .type); try s.encode(to: encoder)
        case .move(let m): try c.encode("move", forKey: .type); try m.encode(to: encoder)
        }
    }

    public var id: String { switch self { case .stay(let s): s.id; case .move(let m): m.id } }
    public var start: Date { switch self { case .stay(let s): s.start; case .move(let m): m.start } }
    public var end: Date? { switch self { case .stay(let s): s.end; case .move(let m): m.end } }
    public var entryIds: [String] { switch self { case .stay(let s): s.entryIds; case .move(let m): m.entryIds } }
}

extension Move {
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end); try c.encode(mode, forKey: .mode)
        try c.encode(distanceM, forKey: .distanceM); try c.encode(path, forKey: .path)
        try c.encode(entryIds, forKey: .entryIds)
    }
}

public struct GridSlot: Codable, Hashable, Sendable {
    public var slot: Date
    public var placeId: String?
    public var label: String?
    public var moving: Bool
    enum CodingKeys: String, CodingKey { case slot, label, moving; case placeId = "place_id" }
}

public struct DayFields: Codable, Hashable, Sendable {
    public var ozet: String?
    public var kisiler: [String]
    public var yerler: [String]
    public var etiketler: [String]
    public static let empty = DayFields(ozet: nil, kisiler: [], yerler: [], etiketler: [])
    public init(ozet: String?, kisiler: [String], yerler: [String], etiketler: [String]) {
        self.ozet = ozet; self.kisiler = kisiler; self.yerler = yerler; self.etiketler = etiketler
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ozet = try c.decodeIfPresent(String.self, forKey: .ozet)
        kisiler = try c.decodeIfPresent([String].self, forKey: .kisiler) ?? []
        yerler = try c.decodeIfPresent([String].self, forKey: .yerler) ?? []
        etiketler = try c.decodeIfPresent([String].self, forKey: .etiketler) ?? []
    }
}

public struct Day: Codable, Hashable, Sendable {
    public var day: String
    public var entries: [Entry]
    public var timeline: [TimelineItem]
    public var grid: [GridSlot]
    public var fields: DayFields
    /// v1.1: günün günlük blokları (Notion / Mesajlar). Eski sunucuda yok → [].
    public var journal: [JournalBlock]
    /// v1.3: düzenlenebilir gün belgesi (Defter sahip). Yoksa nil; ilk yazım base_version 0.
    public var doc: DayDoc?
    /// v1.8: güne ve kartlara eklenen fotoğraflar. Eski sunucuda yok → [].
    public var photos: [Photo] = []
    /// 22 Kas: mesajlardan yazılmış günlük maddeleri, kaynak ve olay saatiyle (Akış'ta durağın altında).
    public var mesajMaddeleri: [MesajMadde] = []
    /// 22 Kas: kart harcamaları (ekstre: saatsiz; Akbank postası: saatli).
    public var harcamalar: [Harcama] = []

    enum CodingKeys: String, CodingKey {
        case day, entries, timeline, grid, fields, journal, doc, photos, harcamalar
        case mesajMaddeleri = "mesaj_maddeleri"
    }

    public init(day: String, entries: [Entry] = [], timeline: [TimelineItem] = [],
                grid: [GridSlot] = [], fields: DayFields = .empty, journal: [JournalBlock] = []) {
        self.day = day; self.entries = entries; self.timeline = timeline
        self.grid = grid; self.fields = fields; self.journal = journal
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decode(String.self, forKey: .day)
        entries = try c.decodeIfPresent([Entry].self, forKey: .entries) ?? []
        timeline = try c.decodeIfPresent([TimelineItem].self, forKey: .timeline) ?? []
        grid = try c.decodeIfPresent([GridSlot].self, forKey: .grid) ?? []
        fields = try c.decodeIfPresent(DayFields.self, forKey: .fields) ?? .empty
        journal = try c.decodeIfPresent([JournalBlock].self, forKey: .journal) ?? []
        doc = try c.decodeIfPresent(DayDoc.self, forKey: .doc)
        photos = try c.decodeIfPresent([Photo].self, forKey: .photos) ?? []
        mesajMaddeleri = try c.decodeIfPresent([MesajMadde].self, forKey: .mesajMaddeleri) ?? []
        harcamalar = try c.decodeIfPresent([Harcama].self, forKey: .harcamalar) ?? []
    }

    public var stays: [Stay] { timeline.compactMap { if case .stay(let s) = $0 { s } else { nil } } }
    public var moves: [Move] { timeline.compactMap { if case .move(let m) = $0 { m } else { nil } } }
}

/// v1.3 gün belgesi: Osman'ın serbest metni; her kaydetmede sürüm artar.
public struct DayDoc: Codable, Hashable, Sendable {
    public var day: String
    public var bodyMd: String
    public var ozet: String
    public var kisiler: [String]
    public var yerler: [String]
    public var etiketler: [String]
    public var origin: String
    public var version: Int
    public var edited: Bool
    public var updatedAt: String?
    enum CodingKeys: String, CodingKey {
        case day, ozet, kisiler, yerler, etiketler, origin, version, edited
        case bodyMd = "body_md", updatedAt = "updated_at"
    }
    public init(day: String, bodyMd: String, ozet: String = "", kisiler: [String] = [], yerler: [String] = [],
                etiketler: [String] = [], origin: String = "defter", version: Int = 1, edited: Bool = true,
                updatedAt: String? = nil) {
        self.day = day; self.bodyMd = bodyMd; self.ozet = ozet; self.kisiler = kisiler; self.yerler = yerler
        self.etiketler = etiketler; self.origin = origin; self.version = version; self.edited = edited
        self.updatedAt = updatedAt
    }
}

public struct DocVersion: Codable, Hashable, Sendable, Identifiable {
    public var version: Int
    public var savedAt: String
    public var reason: String
    public var preview: String
    public var length: Int
    public var id: Int { version }
    enum CodingKeys: String, CodingKey { case version, reason, preview, length; case savedAt = "saved_at" }
    public init(version: Int, savedAt: String, reason: String, preview: String, length: Int) {
        self.version = version; self.savedAt = savedAt; self.reason = reason; self.preview = preview; self.length = length
    }
}

public struct DocVersionsResponse: Codable, Sendable { public var day: String; public var versions: [DocVersion] }

public struct DaySummary: Codable, Hashable, Sendable, Identifiable {
    public var day: String
    public var entryCount: Int
    public var voiceCount: Int
    public var firstLine: String?
    public var places: [String]
    public var id: String { day }
    enum CodingKeys: String, CodingKey {
        case day, places
        case entryCount = "entry_count"
        case voiceCount = "voice_count"
        case firstLine = "first_line"
    }
}

public struct DaysResponse: Codable, Sendable { public var days: [DaySummary] }

// MARK: - İkarus'a sor

public struct AskSource: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case entry, day, note, collection
        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .note
        }
    }
    public var kind: Kind
    public var ref: String
    public var title: String
    /// v1.2: dokununca gidilecek yer için ipuçları.
    public var collection: String?
    public var day: String?
    public init(kind: Kind, ref: String, title: String, collection: String? = nil, day: String? = nil) {
        self.kind = kind; self.ref = ref; self.title = title; self.collection = collection; self.day = day
    }
}

/// Akan cevabın olayı: yazıldıkça parça, sonda tam cevap (kaynaklar, iş kartları).
public enum AskStreamEvent: Sendable {
    case delta(String)
    /// Ara durum ("Hermes'e soruluyor…"): model bir araç çağırıyor.
    case status(String)
    case done(AskResponse)
}

public struct AskResponse: Codable, Sendable {
    public var answer: String
    public var sources: [AskSource]
    public var engine: String?
    public var model: String?
    /// v1.8: İkarus'un önerdiği işler (onay kartı). Eski sunucuda yok.
    public var actions: [IkarusAction]? = nil
    public init(answer: String, sources: [AskSource], engine: String?, model: String? = nil,
                actions: [IkarusAction]? = nil) {
        self.answer = answer; self.sources = sources; self.engine = engine; self.model = model
        self.actions = actions
    }
    enum CodingKeys: String, CodingKey { case answer, sources, engine, model, actions }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        answer = try c.decode(String.self, forKey: .answer)
        sources = try c.decodeIfPresent([AskSource].self, forKey: .sources) ?? []
        engine = try? c.decode(String.self, forKey: .engine)
        model = try? c.decode(String.self, forKey: .model)
        // Bozuk bir eylem cevabı düşürmesin: tek tek çözülür, çözülemeyen atlanır.
        if var list = try? c.nestedUnkeyedContainer(forKey: .actions) {
            var out: [IkarusAction] = []
            while !list.isAtEnd {
                if let a = try? list.decode(IkarusAction.self) { out.append(a) }
                else if (try? list.decode(Skip.self)) == nil { break }
            }
            actions = out
        }
    }
    private struct Skip: Decodable {}
}

// MARK: - v1.7 Eser önerisi

/// Kayıtta izlenen film: "Filmlere ekleyeyim mi?" Osman "Ekle" demeden koleksiyona yazılmaz.
public struct EserSuggestion: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var entryId: String
    public var day: String
    public var collection: String
    public var collectionLabel: String
    public var title: String
    public var excerpt: String?
    public var status: String
    /// `create` | `update` (yalnız bekleyen öneride).
    public var action: String?
    public var summary: String?
    public var note: String?
    public var question: String?
    public var result: SuggestionResult?

    public struct SuggestionResult: Codable, Hashable, Sendable {
        public var action: String?
        public var message: String?
    }

    enum CodingKeys: String, CodingKey {
        case id, day, collection, title, excerpt, status, action, summary, note, question, result
        case entryId = "entry_id"
        case collectionLabel = "collection_label"
    }

    public var isUpdate: Bool { action == "update" }
}

public struct SuggestionsResponse: Codable, Sendable {
    public var suggestions: [EserSuggestion]
}

// MARK: - JSON kodlayıcıları

public enum DefterJSON {
    static let istanbul = TimeZone(identifier: "Europe/Istanbul")!

    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    /// Gönderimde Istanbul saat dilimli damga: `2026-11-19T14:05:00+03:00`.
    private static let outgoing: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; f.timeZone = istanbul; return f
    }()

    public static func parseDate(_ s: String) -> Date? { plain.date(from: s) ?? fractional.date(from: s) }
    public static func format(_ d: Date) -> String { outgoing.string(from: d) }

    public static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            guard let date = parseDate(s) else {
                throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "Tarih değil: \(s)"))
            }
            return date
        }
        return d
    }

    public static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer(); try c.encode(format(date))
        }
        e.outputFormatting = [.sortedKeys]
        return e
    }
}


/// Mesajlardan günlük maddesi (22 Kas). `olayZamani` Akış'taki yerini belirler: olay saati, yoksa
/// anlık maddede kaynak mesajın saati. Gün 05:00'te başlar; 00:00–04:59 ertesi takvim günüdür.
public struct MesajMadde: Codable, Hashable, Sendable, Identifiable {
    public var madde: Int
    public var metin: String
    public var kaynak: [String]
    public var tur: String
    public var olaySaati: String?
    public var sohbet: String?
    public var id: Int { madde }

    enum CodingKeys: String, CodingKey { case madde, metin, kaynak, tur, sohbet; case olaySaati = "olay_saati" }

    /// Akış'a yerleşecek saat ("SS:DD"); genel maddede nil.
    public var saat: String? { olaySaati ?? (tur == "anlik" ? kaynak.first : nil) }

    public func olayZamani(gun: String) -> Date? {
        guard let s = saat, let base = DayLogic.calendarDate(for: gun) else { return nil }
        let p = s.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return nil }
        let gece = p[0] < 5 ? 24 : 0
        return base.addingTimeInterval(Double((p[0] + gece) * 3600 + p[1] * 60))
    }
}


/// Kart harcaması (22 Kas). Saati varsa Akış'ta o anın durağında; yoksa adı tutan durakta; yoksa gün sonunda.
public struct Harcama: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var saat: String?
    public var ad: String
    public var kategori: String?
    public var grup: String?
    /// İşyerinin konumu (Apple Haritalar araması); zincirde ve bulunamayanda yok.
    public var lat: Double? = nil
    public var lon: Double? = nil
    public var tutar: Double
    public var para: String
    public var taksit: Int?
    public var kaynak: String

    public func zaman(gun: String) -> Date? {
        guard let s = saat, let base = DayLogic.calendarDate(for: gun) else { return nil }
        let p = s.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return nil }
        return base.addingTimeInterval(Double(((p[0] < 5 ? 24 : 0) + p[0]) * 3600 + p[1] * 60))
    }

    public var tutarYazi: String {
        let f = NumberFormatter(); f.locale = Locale(identifier: "tr_TR"); f.numberStyle = .decimal
        f.minimumFractionDigits = tutar.rounded() == tutar ? 0 : 2; f.maximumFractionDigits = 2
        return (f.string(from: NSNumber(value: tutar)) ?? "\(tutar)") + (para == "TRY" ? " TL" : " " + para)
    }
}

// MARK: - İstatistik paneli (23 Kas 2026)

public struct Istatistik: Codable, Hashable, Sendable {
    public struct Ozet: Codable, Hashable, Sendable {
        public var gun: Int; public var yer: Int; public var yeniYer: Int; public var km: Int
        public var ucus: Int; public var foto: Int; public var evSaat: Int
        public var harcama: Double; public var harcamaAdet: Int
        enum CodingKeys: String, CodingKey {
            case gun, yer, km, ucus, foto, harcama
            case yeniYer = "yeni_yer", evSaat = "ev_saat", harcamaAdet = "harcama_adet"
        }
    }
    public struct Yer: Codable, Hashable, Sendable, Identifiable {
        public var ad: String; public var saat: Double; public var gun: Int
        public var id: String { ad }
    }
    public struct Ay: Codable, Hashable, Sendable, Identifiable {
        public var ay: String; public var gun: Int; public var foto: Int; public var yeniYer: Int
        public var harcama: Double; public var kmYuruyus: Double; public var kmArac: Double; public var kmUcak: Double
        public var kmToplu: Double?
        public var id: String { ay }
        enum CodingKeys: String, CodingKey {
            case ay, gun, foto, harcama
            case yeniYer = "yeni_yer", kmYuruyus = "km_yuruyus", kmArac = "km_arac", kmUcak = "km_ucak", kmToplu = "km_toplu"
        }
    }
    public var yil: String?
    public var yillar: [String]
    public var ozet: Ozet
    public var kmTur: [String: Double]
    public var enCok: [Yer]
    public var aylik: [Ay]
    enum CodingKeys: String, CodingKey { case yil, yillar, ozet, aylik; case kmTur = "km_tur", enCok = "en_cok" }
}
