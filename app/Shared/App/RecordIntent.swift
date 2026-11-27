import AppIntents
import Foundation

/// "Sesli not bırak": Kısayollar, Eylem Düğmesi ve Siri'den uygulamayı
/// doğrudan kayıtla açar. Ses kaydı ön planda olmalı, o yüzden uygulama açılır.
struct RecordNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Sesli not bırak"
    static let description = IntentDescription("İkarus'u açar ve sesli kaydı hemen başlatır.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        // Soğuk açılışta model henüz yok olabilir: bayrak diske, model açılışta okur.
        UserDefaults.standard.set(true, forKey: AppModel.intentRecordKey)
        if let m = AppModel.current {
            m.pendingRecord = true
            UserDefaults.standard.removeObject(forKey: AppModel.intentRecordKey)
            await m.startPendingRecording()
        }
        return .result()
    }
}

struct DefterShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NotAlIntent(),
                    phrases: ["\(.applicationName)'a not al",
                              "\(.applicationName) not al",
                              "\(.applicationName)'a yaz",
                              "\(.applicationName)'a not",
                              "\(.applicationName) not",
                              "\(.applicationName)'a kaydet",
                              "\(.applicationName) kaydet",
                              "\(.applicationName)'a günlüğe yaz",
                              "\(.applicationName) günlük"],
                    shortTitle: "Not al",
                    systemImageName: "square.and.pencil")
        AppShortcut(intent: IkarusaSorIntent(),
                    phrases: ["\(.applicationName)'a sor",
                              "\(.applicationName)'a bir şey sor",
                              "\(.applicationName) sor",
                              "\(.applicationName) soru"],
                    shortTitle: "İkarus'a sor",
                    systemImageName: "bubble.left.and.text.bubble.right")
        #if os(iOS)
        AppShortcut(intent: ArkaKayitIntent(),
                    phrases: ["\(.applicationName)'la kayıt",
                              "\(.applicationName)'a sesli not",
                              "\(.applicationName) ile sesli not bırak",
                              "\(.applicationName)'la sesli not",
                              "\(.applicationName) kayıt",
                              "\(.applicationName) sesli not"],
                    shortTitle: "Sesli not",
                    systemImageName: "mic")
        #else
        AppShortcut(intent: RecordNoteIntent(),
                    phrases: ["\(.applicationName) ile sesli not bırak",
                              "\(.applicationName) sesli not",
                              "\(.applicationName)'a kaydet"],
                    shortTitle: "Sesli not bırak",
                    systemImageName: "mic")
        #endif
    }
}
