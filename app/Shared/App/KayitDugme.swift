#if os(iOS)
import AppIntents
import Foundation

/// Kayıt düğmesi (Osman, 26 Kas 2026): Denetim Merkezi, kilit ekranı ve Hızlı not widget'ındaki
/// Konuş. Siri yok, mikrofon hemen açılır; basınca başlar, kayıt sürerken basınca bitirir.
/// LiveActivityIntent: düğme widget'ta dursa da iş uygulamanın sürecinde yapılır (kart + kayıt).
/// Bu dosya widget hedefine de girer (düğmenin türü orada bilinmeli); iş yalnız uygulamada.
public struct KayitDugmeIntent: AudioRecordingIntent, LiveActivityIntent {
    public static let title: LocalizedStringResource = "İkarus kayıt"
    public static let description = IntentDescription("Uygulamayı açmadan sesli not başlatır; kayıt sürerken bitirir.")
    public static let openAppWhenRun = false
    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        #if WIDGET_EXT
        return .result()
        #else
        try await ArkaKayit.dugme(AppModel.shared)
        return .result()
        #endif
    }
}
#endif
