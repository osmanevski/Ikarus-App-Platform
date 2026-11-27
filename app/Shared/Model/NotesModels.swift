import Foundation

// API.md v1.1 — Notlarım (DONDURULDU). Alan adları sözleşmeyle bire bir.
// Hoşgörü: eksik dizi alanları boş dizi sayılır; alan değerleri metin olmayabilir.

// MARK: - Ana sayfa

public struct HomeToday: Codable, Hashable, Sendable {
    public var day: String
    public var entryCount: Int
    public var firstLine: String?
    public var hasJournal: Bool
    enum CodingKeys: String, CodingKey {
        case day
        case entryCount = "entry_count"
        case firstLine = "first_line"
        case hasJournal = "has_journal"
    }
    public init(day: String, entryCount: Int, firstLine: String?, hasJournal: Bool) {
        self.day = day; self.entryCount = entryCount; self.firstLine = firstLine; self.hasJournal = hasJournal
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decode(String.self, forKey: .day)
        entryCount = try c.decodeIfPresent(Int.self, forKey: .entryCount) ?? 0
        firstLine = try c.decodeIfPresent(String.self, forKey: .firstLine)
        hasJournal = try c.decodeIfPresent(Bool.self, forKey: .hasJournal) ?? false
    }
}

public struct ContinueItem: Codable, Hashable, Sendable, Identifiable {
    public var title: String
    public var collection: String?
    public var ref: String?
    /// v1.6: sayfanın Notion simgesi.
    public var emoji: String? = nil
    public var id: String { ref ?? "\(collection ?? "-"):\(title)" }
    public init(title: String, collection: String?, ref: String?, emoji: String? = nil) {
        self.title = title; self.collection = collection; self.ref = ref; self.emoji = emoji
    }
}

/// Ana sayfadaki bir kart: koleksiyon, yer imleri, arşiv ya da günlükler.
public struct CollectionCard: Codable, Hashable, Sendable, Identifiable {
    public var key: String
    public var label: String
    /// SF Symbol (v1.1); v1.6 sunucusunda `emoji` varsa o gösterilir.
    public var icon: String
    public var count: Int
    /// v1.6: Notion sayfa simgesi, kutucuk rengi (Notion renk adı) ve kapak kimliği.
    public var emoji: String? = nil
    public var color: String? = nil
    public var cover: String? = nil
    public var id: String { key }
    public init(key: String, label: String, icon: String, count: Int,
                emoji: String? = nil, color: String? = nil, cover: String? = nil) {
        self.key = key; self.label = label; self.icon = icon; self.count = count
        self.emoji = emoji; self.color = color; self.cover = cover
    }
}

public struct HomeResponse: Codable, Hashable, Sendable {
    public var today: HomeToday?
    public var `continue`: [ContinueItem]
    public var collections: [CollectionCard]
    public var links: [CollectionCard]
    public var archive: [CollectionCard]
    public var mirrorExported: Date?
    /// v1.6: Notion Ana Sayfa'nın kapak görseli.
    public var cover: String? = nil
    enum CodingKeys: String, CodingKey {
        case today, `continue`, collections, links, archive, cover
        case mirrorExported = "mirror_exported"
    }
    public init(today: HomeToday?, continue c: [ContinueItem], collections: [CollectionCard],
                links: [CollectionCard], archive: [CollectionCard], mirrorExported: Date?, cover: String? = nil) {
        self.today = today; self.continue = c; self.collections = collections
        self.links = links; self.archive = archive; self.mirrorExported = mirrorExported; self.cover = cover
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        today = try c.decodeIfPresent(HomeToday.self, forKey: .today)
        self.continue = try c.decodeIfPresent([ContinueItem].self, forKey: .continue) ?? []
        collections = try c.decodeIfPresent([CollectionCard].self, forKey: .collections) ?? []
        links = try c.decodeIfPresent([CollectionCard].self, forKey: .links) ?? []
        archive = try c.decodeIfPresent([CollectionCard].self, forKey: .archive) ?? []
        mirrorExported = try? c.decodeIfPresent(Date.self, forKey: .mirrorExported)
        cover = try? c.decodeIfPresent(String.self, forKey: .cover)
    }
}

// MARK: - Koleksiyon

public enum CollectionKind: String, Codable, Sendable {
    case table, pages
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CollectionKind(rawValue: raw) ?? .pages
    }
}

/// Alan değerleri sözleşmede metin; sayı, mantıksal ya da dizi gelirse metne çevrilir,
/// `null` ve boş değerler atılır.
public struct NoteFields: Codable, Hashable, Sendable {
    public var values: [String: String]
    public init(_ values: [String: String] = [:]) { self.values = values }

    private struct AnyKey: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        var out: [String: String] = [:]
        for k in c.allKeys {
            if let s = try? c.decode(String.self, forKey: k) { out[k.stringValue] = s }
            else if let i = try? c.decode(Int.self, forKey: k) { out[k.stringValue] = String(i) }
            else if let d = try? c.decode(Double.self, forKey: k) { out[k.stringValue] = String(d) }
            else if let b = try? c.decode(Bool.self, forKey: k) { out[k.stringValue] = b ? "Evet" : "Hayır" }
            else if let a = try? c.decode([String].self, forKey: k) { out[k.stringValue] = a.joined(separator: ", ") }
        }
        values = out.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in values { try c.encode(v, forKey: AnyKey(stringValue: k)) }
    }

    public subscript(_ key: String) -> String? { values[key] }
    public var isEmpty: Bool { values.isEmpty }

    /// Dolu alanlar, verilen sütun sırasıyla; sırada olmayanlar sonda alfabetik.
    public func ordered(by columns: [String], excluding: Set<String> = []) -> [(key: String, value: String)] {
        var out: [(String, String)] = []
        for c in columns where !excluding.contains(c) { if let v = values[c] { out.append((c, v)) } }
        let rest = values.keys.filter { !columns.contains($0) && !excluding.contains($0) }
            .sorted { $0.compare($1, locale: Locale(identifier: "tr_TR")) == .orderedAscending }
        for k in rest { out.append((k, values[k]!)) }
        return out.map { (key: $0.0, value: $0.1) }
    }
}

public struct NoteItem: Codable, Hashable, Sendable, Identifiable {
    public var ref: String
    public var title: String
    public var fields: NoteFields
    public var subtitle: String?
    public var snippet: String?
    public var hasBody: Bool
    /// v1.5: ders sayfası satırında PDF sayısı (ders sayfası değilse nil).
    public var pdfCount: Int? = nil
    /// v1.6: sayfanın Notion simgesi (başlıkta da yazıyor olabilir: `displayTitle`).
    public var emoji: String? = nil
    /// Yer imleri: bağlantının adresi (bağlantı kaydı ya da bırakılan notun kaynağı).
    public var url: String? = nil
    /// Yer imleri: kaydın bölümü ("İkarus'a bıraktıkların"); bağlantılarda nil.
    public var group: String? = nil
    public var id: String { ref }
    enum CodingKeys: String, CodingKey {
        case ref, title, fields, subtitle, snippet, emoji, url, group
        case hasBody = "has_body", pdfCount = "pdf_count"
    }
    public init(ref: String, title: String, fields: NoteFields = NoteFields(), subtitle: String? = nil,
                snippet: String? = nil, hasBody: Bool = false, pdfCount: Int? = nil, emoji: String? = nil) {
        self.ref = ref; self.title = title; self.fields = fields
        self.subtitle = subtitle; self.snippet = snippet; self.hasBody = hasBody; self.pdfCount = pdfCount
        self.emoji = emoji
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = try c.decode(String.self, forKey: .ref)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        fields = try c.decodeIfPresent(NoteFields.self, forKey: .fields) ?? NoteFields()
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        snippet = try c.decodeIfPresent(String.self, forKey: .snippet)
        hasBody = try c.decodeIfPresent(Bool.self, forKey: .hasBody) ?? false
        pdfCount = try c.decodeIfPresent(Int.self, forKey: .pdfCount)
        emoji = try? c.decodeIfPresent(String.self, forKey: .emoji)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        group = try? c.decodeIfPresent(String.self, forKey: .group)
    }
    public var displayTitle: String { NoteIcon.strip(title, emoji) }
}

public struct CollectionResponse: Codable, Hashable, Sendable {
    public var key: String
    public var label: String
    public var kind: CollectionKind
    public var columns: [String]
    public var facets: [String: [String]]
    public var intro: String?
    public var items: [NoteItem]
    /// v1.4: kayıtlar vault dosyalarından geliyor ve Defter'den düzenlenebilir.
    public var editable: Bool = false
    public var schema: [FieldSchema] = []
    /// v1.6: koleksiyonun Notion simgesi, rengi ve kapağı.
    public var emoji: String? = nil
    public var color: String? = nil
    public var cover: String? = nil
    /// Bu koleksiyona yeni sayfa açılabilir (Kişisel, Ders, Araştırmalar…).
    public var pages: Bool = false
    /// Adlı görünümler (şema dosyasından); boşsa genel Tablo · Pano · Galeri.
    public var views: [NamedView] = []
    public init(key: String, label: String, kind: CollectionKind, columns: [String] = [],
                facets: [String: [String]] = [:], intro: String? = nil, items: [NoteItem] = [],
                editable: Bool = false, schema: [FieldSchema] = [],
                emoji: String? = nil, color: String? = nil, cover: String? = nil) {
        self.key = key; self.label = label; self.kind = kind; self.columns = columns
        self.facets = facets; self.intro = intro; self.items = items
        self.editable = editable; self.schema = schema
        self.emoji = emoji; self.color = color; self.cover = cover
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? key
        kind = try c.decodeIfPresent(CollectionKind.self, forKey: .kind) ?? .pages
        columns = try c.decodeIfPresent([String].self, forKey: .columns) ?? []
        facets = (try? c.decodeIfPresent([String: [String]].self, forKey: .facets)) ?? [:]
        intro = try c.decodeIfPresent(String.self, forKey: .intro)
        items = try c.decodeIfPresent([NoteItem].self, forKey: .items) ?? []
        editable = try c.decodeIfPresent(Bool.self, forKey: .editable) ?? false
        schema = (try? c.decodeIfPresent([FieldSchema].self, forKey: .schema)) ?? []
        emoji = try? c.decodeIfPresent(String.self, forKey: .emoji)
        color = try? c.decodeIfPresent(String.self, forKey: .color)
        cover = try? c.decodeIfPresent(String.self, forKey: .cover)
        pages = (try? c.decodeIfPresent(Bool.self, forKey: .pages)) ?? false
        views = (try? c.decodeIfPresent([NamedView].self, forKey: .views)) ?? []
    }

    /// Süzgeç çipleri: sözleşmede yalnız `Durum`.
    public var statusFacet: [String] { facets["Durum"] ?? [] }
}

// MARK: - Not

public struct Note: Codable, Hashable, Sendable {
    public var ref: String
    public var collection: String
    public var title: String
    public var parentPath: [String]
    public var fields: NoteFields
    public var bodyMd: String
    public var source: String?
    /// v1.4: düzenlenebilir kayıtta ham değerler (şema anahtarıyla).
    public var data: [String: FieldValue]? = nil
    public var editable: Bool = false
    /// v1.5: ders sayfasının PDF'leri (sunucuda, vault dışında).
    public var pdfs: [CoursePdf] = []
    /// v1.6: Notion simgesi ve kapak görseli.
    public var emoji: String? = nil
    public var cover: String? = nil
    /// Sayfa (Notion'un sayfası): ham gövde ([[bağlantı]] çözülmemiş), çakışma özeti, geri bağlantılar.
    public var bodyRaw: String? = nil
    public var bodyHash: String? = nil
    public var backlinks: [NoteLink] = []
    public var displayTitle: String { NoteIcon.strip(title, emoji) }
    /// Defter sayfası: yerinde düzenlenir (`sayfalar` kuyruğu).
    public var isPage: Bool { source == "sayfa" }
    /// Notion aynasındaki not: düzenlemek, yerini alan bir sayfa açar.
    public var isMirror: Bool { source == "notion-aynasi" || source == nil }
    /// Vault'taki yazar notu (ders notu): gövdesi yerinde düzenlenir, başlık dosyanındır.
    public var isVaultNote: Bool { source == "vault" }
    /// Düzenleyiciye giden metin.
    public var editableBody: String { bodyRaw ?? bodyMd }
    enum CodingKeys: String, CodingKey {
        case ref, collection, title, fields, source, data, editable, pdfs, emoji, cover, backlinks
        case parentPath = "parent_path"
        case bodyMd = "body_md"
        case bodyRaw = "body_raw", bodyHash = "body_hash"
    }
    public init(ref: String, collection: String, title: String, parentPath: [String] = [],
                fields: NoteFields = NoteFields(), bodyMd: String = "", source: String? = nil) {
        self.ref = ref; self.collection = collection; self.title = title; self.parentPath = parentPath
        self.fields = fields; self.bodyMd = bodyMd; self.source = source
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = try c.decode(String.self, forKey: .ref)
        collection = try c.decodeIfPresent(String.self, forKey: .collection) ?? String(ref.split(separator: ":").first ?? "")
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        parentPath = try c.decodeIfPresent([String].self, forKey: .parentPath) ?? []
        fields = try c.decodeIfPresent(NoteFields.self, forKey: .fields) ?? NoteFields()
        bodyMd = try c.decodeIfPresent(String.self, forKey: .bodyMd) ?? ""
        source = try c.decodeIfPresent(String.self, forKey: .source)
        data = try? c.decodeIfPresent([String: FieldValue].self, forKey: .data)
        editable = try c.decodeIfPresent(Bool.self, forKey: .editable) ?? false
        pdfs = (try? c.decodeIfPresent([CoursePdf].self, forKey: .pdfs)) ?? []
        emoji = try? c.decodeIfPresent(String.self, forKey: .emoji)
        cover = try? c.decodeIfPresent(String.self, forKey: .cover)
        bodyRaw = try? c.decodeIfPresent(String.self, forKey: .bodyRaw)
        bodyHash = try? c.decodeIfPresent(String.self, forKey: .bodyHash)
        backlinks = (try? c.decodeIfPresent([NoteLink].self, forKey: .backlinks)) ?? []
    }
}

// MARK: - Ders PDF'i (v1.5)

public struct CoursePdf: Codable, Hashable, Sendable, Identifiable {
    /// Sunucunun verdiği kimlik (16 onaltılık); dosya yolu değil.
    public var id: String
    public var title: String
    /// Özgün dosya adı: paylaşırken ve önbellekte bu adla durur.
    public var file: String
    public var size: Int
    public var modified: Date?
    public init(id: String, title: String, file: String, size: Int, modified: Date? = nil) {
        self.id = id; self.title = title; self.file = file; self.size = size; self.modified = modified
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        file = try c.decodeIfPresent(String.self, forKey: .file) ?? "\(id).pdf"
        size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
        modified = try? c.decodeIfPresent(Date.self, forKey: .modified)
    }

    /// "1,2 MB" gibi.
    public var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }
}

// MARK: - Günlük

public struct JournalDay: Codable, Hashable, Sendable, Identifiable {
    public var day: String
    public var ozet: String?
    public var kisiler: [String]
    public var yerler: [String]
    public var etiketler: [String]
    public var sources: [String]
    public var entryCount: Int
    /// Gövdeden kısa parça (Apple Günlük kartı); eski sunucuda nil.
    public var onizleme: String? = nil
    public var id: String { day }
    enum CodingKeys: String, CodingKey {
        case day, ozet, kisiler, yerler, etiketler, sources, onizleme
        case entryCount = "entry_count"
    }
    public init(day: String, ozet: String? = nil, kisiler: [String] = [], yerler: [String] = [],
                etiketler: [String] = [], sources: [String] = [], entryCount: Int = 0) {
        self.day = day; self.ozet = ozet; self.kisiler = kisiler; self.yerler = yerler
        self.etiketler = etiketler; self.sources = sources; self.entryCount = entryCount
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decode(String.self, forKey: .day)
        ozet = try c.decodeIfPresent(String.self, forKey: .ozet)
        kisiler = try c.decodeIfPresent([String].self, forKey: .kisiler) ?? []
        yerler = try c.decodeIfPresent([String].self, forKey: .yerler) ?? []
        etiketler = try c.decodeIfPresent([String].self, forKey: .etiketler) ?? []
        sources = try c.decodeIfPresent([String].self, forKey: .sources) ?? []
        onizleme = try? c.decodeIfPresent(String.self, forKey: .onizleme)
        entryCount = try c.decodeIfPresent(Int.self, forKey: .entryCount) ?? 0
    }

    /// v1 sunucusunda `/v1/journal` yoksa `/v1/days` özetinden.
    public init(summary s: DaySummary) {
        self.init(day: s.day, ozet: s.firstLine, yerler: s.places, sources: ["defter"], entryCount: s.entryCount)
    }
}

public struct JournalResponse: Codable, Sendable { public var days: [JournalDay] }

/// `GET /v1/days/{day}` içindeki `journal[]` bloğu.
public struct JournalBlock: Codable, Hashable, Sendable {
    public var source: String
    public var bodyMd: String
    public var ozet: String?
    public var kisiler: [String]
    public var yerler: [String]
    public var etiketler: [String]
    enum CodingKeys: String, CodingKey {
        case source, ozet, kisiler, yerler, etiketler
        case bodyMd = "body_md"
    }
    public init(source: String, bodyMd: String, ozet: String? = nil, kisiler: [String] = [],
                yerler: [String] = [], etiketler: [String] = []) {
        self.source = source; self.bodyMd = bodyMd; self.ozet = ozet
        self.kisiler = kisiler; self.yerler = yerler; self.etiketler = etiketler
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "notion"
        bodyMd = try c.decodeIfPresent(String.self, forKey: .bodyMd) ?? ""
        ozet = try c.decodeIfPresent(String.self, forKey: .ozet)
        kisiler = try c.decodeIfPresent([String].self, forKey: .kisiler) ?? []
        yerler = try c.decodeIfPresent([String].self, forKey: .yerler) ?? []
        etiketler = try c.decodeIfPresent([String].self, forKey: .etiketler) ?? []
    }

    /// Kaynak etiketi: "Notion" ya da "Mesajlar".
    public var sourceLabel: String {
        switch source {
        case "notion": "Notion"
        case "mesajlar": "Mesajlar"
        case "defter": "Defter"
        default: source.capitalized
        }
    }
}

// MARK: - Arama

public struct SearchResult: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case note, day, entry
        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .note
        }
    }
    public var kind: Kind
    public var ref: String
    public var title: String
    public var snippet: String?
    public var collection: String?
    public var day: String?
    /// v1.6: not sonucunda sayfanın Notion simgesi.
    public var emoji: String? = nil
    public var id: String { "\(kind.rawValue):\(ref)" }
    public var displayTitle: String { NoteIcon.strip(title, emoji) }
    public init(kind: Kind, ref: String, title: String, snippet: String?, collection: String?, day: String?) {
        self.kind = kind; self.ref = ref; self.title = title; self.snippet = snippet
        self.collection = collection; self.day = day
    }
}

public struct SearchResponse: Codable, Sendable { public var results: [SearchResult] }

// MARK: - Simge (v1.6)

public enum NoteIcon {
    /// Notion simgeyi aynada başlığın önüne yazar (`"🗺️ Moda"`): simge ayrıca gösterilirken
    /// başlıktan atılır. Başlık simgeyle başlamıyorsa (ders sayfası) olduğu gibi kalır.
    public static func strip(_ title: String, _ emoji: String?) -> String {
        guard let emoji, !emoji.isEmpty, title.hasPrefix(emoji) else { return title }
        let rest = title.dropFirst(emoji.count).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? title : rest
    }

    /// Başlığın başındaki simge (simge + boşluk + ad), yoksa nil. Sunucudaki `split_emoji` karşılığı
    /// (demo veri ve eski sunucu için).
    public static func leading(_ title: String) -> String? {
        guard let first = title.first, first.unicodeScalars.first?.properties.isEmojiPresentation == true
                || (first.unicodeScalars.count > 1 && first.unicodeScalars.first?.properties.isEmoji == true) else { return nil }
        let rest = title.dropFirst()
        guard rest.first?.isWhitespace == true, !rest.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return String(first)
    }
}

// MARK: - Türkçe arama yardımcısı

public enum TurkishText {
    static let tr = Locale(identifier: "tr_TR")
    /// Türkçe küçük harf: İ→i, I→ı.
    public static func fold(_ s: String) -> String { s.lowercased(with: tr) }
    public static func contains(_ haystack: String, _ needle: String) -> Bool {
        let n = fold(needle.trimmingCharacters(in: .whitespacesAndNewlines))
        return n.isEmpty || fold(haystack).contains(n)
    }
}

// MARK: - v1.2 Bağlamlı Sor

public struct AskModelOption: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public init(id: String, label: String) { self.id = id; self.label = label }
}

public struct AskModelsResponse: Codable, Hashable, Sendable {
    public var models: [AskModelOption]
    public var `default`: String?
    public init(models: [AskModelOption], default d: String?) { self.models = models; self.default = d }
}

/// Soruya eklenen bağlam çipi. Gönderimde yalnız sözleşme alanları gider;
/// `title` ve simge yalnız ekranda.
public struct AskContextItem: Encodable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Encodable, Sendable { case note, collection, day, home, alerts }
    public var kind: Kind
    public var ref: String?
    public var key: String?
    public var day: String?
    public var title: String

    public static func note(_ ref: String, title: String) -> Self { .init(kind: .note, ref: ref, title: title) }
    public static func collection(_ key: String, title: String) -> Self { .init(kind: .collection, key: key, title: title) }
    public static func day(_ day: String, title: String) -> Self { .init(kind: .day, day: day, title: title) }
    public static var home: Self { .init(kind: .home, title: "Notlar") }
    public static var alerts: Self { .init(kind: .alerts, title: "Bildirimler") }

    public init(kind: Kind, ref: String? = nil, key: String? = nil, day: String? = nil, title: String) {
        self.kind = kind; self.ref = ref; self.key = key; self.day = day; self.title = title
    }

    public var id: String { "\(kind.rawValue):\(ref ?? key ?? day ?? "")" }

    public var symbol: String {
        switch kind {
        case .note: "doc.text"
        case .collection: "square.grid.2x2"
        case .day: "calendar"
        case .home: "house"
        case .alerts: "bell"
        }
    }

    enum CodingKeys: String, CodingKey { case kind, ref, key, day }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        switch kind {
        case .note: try c.encode(ref, forKey: .ref)
        case .collection: try c.encode(key, forKey: .key)
        case .day: try c.encode(day, forKey: .day)
        case .home, .alerts: break
        }
    }
}

public struct AskHistoryItem: Codable, Hashable, Sendable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public var role: Role
    public var text: String
    public init(role: Role, text: String) { self.role = role; self.text = text }
}

/// `POST /v1/ask` gövdesi (v1.2). `context == nil` → anahtar hiç gönderilmez (eski davranış);
/// `[]` → sabit bağlam yok, yalnız arama bağlamı.
public struct AskRequest: Encodable, Sendable {
    public var question: String
    public var day: String?
    public var context: [AskContextItem]?
    public var model: String?
    public var history: [AskHistoryItem]
    /// Ö6: sohbet kimliği; sunucu aynı sohbetin sorularını açık kalan aynı süreçte sorar.
    public var conversation: String? = nil
    enum CodingKeys: String, CodingKey { case question, day, context, model, history, conversation }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(question, forKey: .question)
        try c.encodeIfPresent(day, forKey: .day)
        try c.encodeIfPresent(context, forKey: .context)
        try c.encodeIfPresent(model, forKey: .model)
        if !history.isEmpty { try c.encode(history, forKey: .history) }
        try c.encodeIfPresent(conversation, forKey: .conversation)
    }
}
