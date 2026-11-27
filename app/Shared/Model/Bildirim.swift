import Foundation

// Bildirimler (21 Kas, Osman: "Telegram'dan gelenler hücre hücre belirsin"). Sunucu durum
// deposudur: aynı anahtar tek kart, düzelince kapanır. Sözleşme: docs/Bildirim-Sozlesmesi.md

public struct Bildirim: Codable, Hashable, Sendable, Identifiable {
    public struct Eylem: Codable, Hashable, Sendable { public var id: String; public var etiket: String }
    public var anahtar: String
    public var kaynak: String
    public var tur: String          // yapilacak · sistem · ozet · tarama · hermes
    public var durum: String        // acik · cozuldu · bilgi
    public var seviye: String       // bilgi · uyari · hata
    public var baslik: String
    public var yapilacak: String?
    public var metin: String?
    public var baglanti: String?
    public var eylemler: [Eylem]
    public var ilk: String
    public var son: String
    public var sayac: Int
    public var cozuldu: String?
    public var eylem: String?
    public var id: String { anahtar }

    public var ilkTarih: Date? { Self.date(ilk) }
    public var sonTarih: Date? { Self.date(son) }
    public var cozulduTarih: Date? { cozuldu.flatMap(Self.date) }

    /// Sunucu damgası mikro saniyeli (`…:00.123456+00:00`); ISO biçimleyici en çok milisaniye okur.
    static func date(_ s: String) -> Date? {
        if let d = DefterJSON.parseDate(s) { return d }
        let trimmed = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return DefterJSON.parseDate(trimmed)
    }

    /// Kaynağın okunur adı.
    public var kaynakAdi: String {
        switch kaynak {
        case "mail-uyari": "Posta"
        case "saglik-kontrolu": "Sunucu sağlığı"
        case "durum-raporu", "status-report": "Durum"
        case "sabah-ozeti": "Sabah özeti"
        case "aksam-ozeti": "Akşam özeti"
        case "haftalik-degerlendirme": "Haftalık"
        case "ime-tarama", "IME-Staj-Sabah-Tarama": "İME"
        case "film-platform": "Film"
        case "letterboxd": "Letterboxd"
        case "yedek-bekcisi": "Mac yedeği"
        case "sunucu-restic-yedek", "osmanos-drive-yedek": "Sunucu yedeği"
        case "hermes", "hermes-gateway": "Hermes"
        case "notion-agent-bot": "Not botu"
        default: kaynak.replacingOccurrences(of: "-", with: " ").capitalized(with: Locale(identifier: "tr_TR"))
        }
    }
}

public struct BildirimListe: Codable, Hashable, Sendable {
    public var acik: [Bildirim]
    public var digerleri: [Bildirim]
    public init(acik: [Bildirim] = [], digerleri: [Bildirim] = []) { self.acik = acik; self.digerleri = digerleri }
}
