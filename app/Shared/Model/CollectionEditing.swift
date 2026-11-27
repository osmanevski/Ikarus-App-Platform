import Foundation

// Koleksiyon kaydı düzenleme (sözleşme v1.4): asıl kaynak vault'taki kayıt dosyaları.

/// Kayıt alanının ham değeri: metin, sayı ya da liste. `null` = alanı boşalt.
public enum FieldValue: Codable, Hashable, Sendable {
    case text(String)
    case number(Double)
    case list([String])
    case null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else if let s = try? c.decode(String.self) { self = .text(s) }
        else if let a = try? c.decode([String].self) { self = .list(a) }
        else { self = .null }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .text(let s): try c.encode(s)
        case .number(let d):
            if d == d.rounded(), abs(d) < 1e15 { try c.encode(Int(d)) } else { try c.encode(d) }
        case .list(let a): try c.encode(a)
        case .null: try c.encodeNil()
        }
    }

    /// Düzenleme kutusundaki metin.
    public var text: String {
        switch self {
        case .text(let s): s
        case .number(let d): d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(d)
        case .list(let a): a.joined(separator: ", ")
        case .null: ""
        }
    }

    public var list: [String] {
        switch self {
        case .list(let a): a
        case .text(let s): s.isEmpty ? [] : [s]
        case .number: [text]
        case .null: []
        }
    }

    public var isEmpty: Bool {
        switch self {
        case .null: true
        case .text(let s): s.trimmingCharacters(in: .whitespaces).isEmpty
        case .list(let a): a.isEmpty
        case .number: false
        }
    }
}

public enum FieldType: String, Codable, Sendable { case text, number, select, multi, date }

public struct FieldSchema: Codable, Hashable, Sendable, Identifiable {
    public var key: String
    public var label: String
    public var type: FieldType
    public var options: [String]
    public var column: Bool
    /// Seçenek renkleri (şema dosyasından, Notion adlarıyla: `purple`, `default`…); yoksa boş.
    public var colors: [String: String] = [:]
    public var id: String { key }
    public init(key: String, label: String, type: FieldType, options: [String] = [], column: Bool = true,
                colors: [String: String] = [:]) {
        self.key = key; self.label = label; self.type = type; self.options = options; self.column = column
        self.colors = colors
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? key
        type = (try? c.decode(FieldType.self, forKey: .type)) ?? .text
        options = try c.decodeIfPresent([String].self, forKey: .options) ?? []
        column = try c.decodeIfPresent(Bool.self, forKey: .column) ?? true
        colors = (try? c.decodeIfPresent([String: String].self, forKey: .colors)) ?? [:]
    }
}

/// `POST/PATCH /v1/collections/{key}/items` gövdesi. Verilmeyen alan değişmez.
public struct CollectionItemEdit: Encodable, Sendable {
    public var title: String?
    public var data: [String: FieldValue]?
    public var bodyMd: String?
    /// Sayfa: düzenlemenin başladığı gövdenin özeti; sunucuda gövde değişmişse 409.
    public var baseHash: String?
    enum CodingKeys: String, CodingKey { case title, data; case bodyMd = "body_md"; case baseHash = "base_hash" }
    public init(title: String? = nil, data: [String: FieldValue]? = nil, bodyMd: String? = nil, baseHash: String? = nil) {
        self.title = title; self.data = data; self.bodyMd = bodyMd; self.baseHash = baseHash
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(data, forKey: .data)
        try c.encodeIfPresent(bodyMd, forKey: .bodyMd)
        try c.encodeIfPresent(baseHash, forKey: .baseHash)
    }
    public var isEmpty: Bool { title == nil && (data?.isEmpty ?? true) && bodyMd == nil }

    /// Özgün kayıt ile düzenlenmiş hâl arasındaki fark: yalnız değişen alanlar gider.
    public static func diff(title: String, data: [String: FieldValue], body: String,
                            from orig: (title: String, data: [String: FieldValue], body: String)?) -> CollectionItemEdit {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let orig else {
            return CollectionItemEdit(title: t, data: data.filter { !$0.value.isEmpty },
                                      bodyMd: body.isEmpty ? nil : body)
        }
        var e = CollectionItemEdit()
        if t != orig.title { e.title = t }
        var d: [String: FieldValue] = [:]
        for k in Set(data.keys).union(orig.data.keys) {
            let new = data[k] ?? .null, old = orig.data[k] ?? .null
            if new.isEmpty && old.isEmpty { continue }
            if new != old { d[k] = new.isEmpty ? .null : new }
        }
        if !d.isEmpty { e.data = d }
        if body != orig.body { e.bodyMd = body }
        return e
    }
}

public struct DeleteResult: Decodable, Sendable { public var ok: Bool? }
