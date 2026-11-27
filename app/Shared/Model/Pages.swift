import Foundation
import CryptoKit

// Defter sayfaları ve sayfalar arası bağlantı (Notion'un sayfası, Obsidian'ın [[bağlantısı]]).
// Sunucu (`server/defter/sayfalar.py`) aynı kuralları uygular; demo kip bu dosyayı kullanır.

/// Notun geri bağlantısı ya da sayfa bağlantısının hedefi.
public struct NoteLink: Codable, Hashable, Sendable, Identifiable {
    public var ref: String
    public var title: String
    public var collection: String
    public var id: String { ref }
    public init(ref: String, title: String, collection: String) {
        self.ref = ref; self.title = title; self.collection = collection
    }
}

public enum PageLinks {
    /// Uygulama içi not bağlantısı: `ikarus://not/<ref>`.
    public static let scheme = "ikarus"
    public static func url(_ link: NoteLink) -> URL? { URL(string: "\(scheme)://not/\(link.ref)?k=\(link.collection)") }

    /// `ikarus://not/<ref>?k=<koleksiyon>` → (ref, koleksiyon); başka bağlantı nil.
    public static func target(from url: URL) -> (ref: String, collection: String?)? {
        guard url.scheme == scheme, url.host == "not" else { return nil }
        let r = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !r.isEmpty else { return nil }
        let k = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "k" }?.value
        return (r, k?.isEmpty == false ? k : nil)
    }

    /// Sayfa koleksiyonları: yeni sayfa yalnız bunlarda açılır.
    public static let pageCollections: Set<String> = ["kisisel", "ders", "arastirmalar", "yer-imleri", "arsiv"]
    /// Sayfaların yazıldığı koleksiyon anahtarı (sunucuda `Koleksiyonlar/Sayfalar/`).
    public static let pagesKey = "sayfalar"

    /// Çakışma denetimi: düzenlemenin başladığı gövdenin özeti (sunucuyla aynı).
    public static func bodyHash(_ body: String) -> String {
        let s = body.trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
        return Insecure.SHA1.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    // [[hedef]] · [[yol/hedef|etiket]] · [[hedef#başlık]]
    static let wiki = try! NSRegularExpression(pattern: #"\[\[([^\]|#]+)(?:#[^\]|]*)?(?:\|([^\]]+))?\]\]"#)

    static func target(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespaces)
        if let slash = t.lastIndex(of: "/") { t = String(t[t.index(after: slash)...]) }
        if t.lowercased().hasSuffix(".md") { t = String(t.dropLast(3)) }
        return t
    }

    static func key(_ s: String) -> String {
        TurkishText.fold(s).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Gövdedeki bağlantı hedefleri (ham sırasıyla).
    public static func targets(in body: String) -> [String] {
        let ns = body as NSString
        return wiki.matches(in: body, range: NSRange(location: 0, length: ns.length)).map {
            target(ns.substring(with: $0.range(at: 1)))
        }
    }

    /// `[[…]]` → `[etiket](ikarus://not/<ref>)`; çözülemeyen bağlantı düz metin.
    public static func linked(_ body: String, resolve: (String) -> NoteLink?) -> String {
        let ns = body as NSString
        var out = ""
        var last = 0
        for m in wiki.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let raw = ns.substring(with: m.range(at: 1))
            let label = (m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : target(raw))
                .trimmingCharacters(in: .whitespaces)
            if let hit = resolve(key(target(raw))) {
                out += "[\(label.replacingOccurrences(of: "]", with: ""))](\(scheme)://not/\(hit.ref)?k=\(hit.collection))"
            } else {
                out += label
            }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// Başlık dizini ve geri bağlantılar: notlar (ref, başlık, koleksiyon, ham gövde) üzerinden.
    public struct Index: Sendable {
        public var byTitle: [String: NoteLink] = [:]
        public var backlinks: [String: [NoteLink]] = [:]

        public init(_ notes: [(link: NoteLink, body: String)]) {
            for n in notes {
                for t in [n.link.title, NoteIcon.strip(n.link.title, NoteIcon.leading(n.link.title))] {
                    let k = PageLinks.key(t)
                    if !k.isEmpty, byTitle[k] == nil { byTitle[k] = n.link }
                }
            }
            for n in notes {
                var seen = Set<String>()
                for t in PageLinks.targets(in: n.body) {
                    guard let hit = byTitle[PageLinks.key(t)], hit.ref != n.link.ref, seen.insert(hit.ref).inserted else { continue }
                    backlinks[hit.ref, default: []].append(n.link)
                }
            }
        }

        public func linked(_ body: String) -> String { PageLinks.linked(body) { byTitle[$0] } }
    }
}

/// Koleksiyonun görünümü (Notion'un görünüm seçicisi): tablo, pano, galeri.
public enum CollectionViewMode: String, CaseIterable, Sendable {
    case table, board, gallery
    public var title: String {
        switch self {
        case .table: "Tablo"
        case .board: "Pano"
        case .gallery: "Galeri"
        }
    }
    public var symbol: String {
        switch self {
        case .table: "tablecells"
        case .board: "rectangle.split.3x1"
        case .gallery: "square.grid.2x2"
        }
    }
}

/// Pano: kayıtlar bir seçim sütununa (Durum) göre sütunlara ayrılır. Sütun sırası şemanın
/// seçenek sırası, sonra görülen değerler; değeri boş kayıtlar en sonda "Durumsuz".
public enum CollectionBoard {
    public struct Lane: Hashable, Sendable, Identifiable {
        public var title: String
        public var value: String?
        public var items: [NoteItem]
        public var id: String { value ?? "\u{0}" }
    }

    public static let emptyTitle = "Durumsuz"

    public static func lanes(_ items: [NoteItem], column: String, options: [String]) -> [Lane] {
        var order = options
        for i in items { if let v = i.fields[column], !v.isEmpty, !order.contains(v) { order.append(v) } }
        var lanes = order.map { v in Lane(title: v, value: v, items: items.filter { $0.fields[column] == v }) }
        let none = items.filter { ($0.fields[column] ?? "").isEmpty }
        if !none.isEmpty { lanes.append(Lane(title: emptyTitle, value: nil, items: none)) }
        return lanes
    }
}
