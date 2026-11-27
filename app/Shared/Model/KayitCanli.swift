#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import AppIntents
import Foundation

/// Arka planda sesli kayıt (Osman, 25 Kas 2026): Siri/Kestirmeler'den başlayan kayıt uygulama
/// açılmadan sürer; iOS bunu yalnız görünür bir Canlı Etkinlik varken izin verir. Kart kilit
/// ekranında (ve Dynamic Island'lı telefonlarda adada) süreyi gösterir, "Bitir" kaydı kapatıp gönderir.
/// Uygulama ve widget ortak dosyası: kartı widget çizer, kaydı uygulama yapar.
public struct KayitAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var baslangic: Date
        public init(baslangic: Date) { self.baslangic = baslangic }
    }
    public init() {}
}

/// Karttaki "Bitir": uygulamanın sürecinde çalışır (LiveActivityIntent), kaydı uygulama bitirir.
public struct KayitBitirIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Kaydı bitir"
    public static let openAppWhenRun = false
    public init() {}

    /// Uygulama açılışta bağlar (ArkaKayit); widget sürecinde boş kalır.
    @MainActor public static var bitir: (() async -> Void)?

    @MainActor
    public func perform() async throws -> some IntentResult {
        await Self.bitir?()
        return .result()
    }
}
#endif
