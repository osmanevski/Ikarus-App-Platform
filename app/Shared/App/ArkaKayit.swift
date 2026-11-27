#if os(iOS)
import ActivityKit
import UIKit
import AppIntents
import AVFoundation
import Foundation
import os

/// "Hey Siri, İkarus'la kayıt" (Osman, 25 Kas 2026): uygulamayı açmadan sesli not. Kayıt bilinen
/// yoldan (Recorder → kuyruk → sunucu, Whisper, Drive) gider; yalnız başlangıcı arka planda.
/// LiveActivityIntent: arka planda Canlı Etkinlik açma izni bundan gelir (26 Kas: yalnız AudioRecordingIntent iken
/// iOS "Target is not foreground" dedi).
struct ArkaKayitIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "İkarus'la sesli not"
    static let description = IntentDescription("Uygulamayı açmadan kaydı başlatır; kilit ekranındaki Bitir ile biter ve gönderilir. Kayıt sürerken çağrılırsa bitirir.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = AppModel.shared
        if m.recorder.isRecording {
            await ArkaKayit.bitir(m)
            return .result(dialog: "Kaydı aldım.")
        }
        guard AVAudioApplication.shared.recordPermission == .granted else {
            throw SiriLink.Hata("Mikrofon izni yok. İkarus'u açıp bir kez kayıt yaparak izin ver.")
        }
        try await ArkaKayit.baslat(m)
        return .result(dialog: "Dinliyorum.")
    }
}

@MainActor
enum ArkaKayit {
    /// Kayıt adımları sistem günlüğüne (Konsol'da `com.osmanevski.defter` / `kayit`); dosyaya yazılmaz.
    /// 26 Kas'taki tanı dosyası (`Documents/kayit-tani.log`) arka plan kaydı çözülünce kaldırıldı.
    private nonisolated static let log = Logger(subsystem: "com.osmanevski.defter", category: "kayit")
    nonisolated static func tani(_ s: String) {
        log.debug("\(s, privacy: .public)")
    }

    /// Açılışta: karttaki "Bitir" bu süreçte kaydı kapatsın.
    static func bagla() {
        KayitBitirIntent.bitir = { await ArkaKayit.bitir(AppModel.shared) }
        // Eski tanı dosyası (26 Kas) telefonda kalmasın.
        let eski = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("kayit-tani.log")
        try? FileManager.default.removeItem(at: eski)
    }

    /// Sıra önemli: iOS arka planda kayda yalnız Canlı Etkinlik açıkken izin verir; önce kart, sonra kayıt.
    /// Siri mikrofonu tutarken ses oturumu açılmayabilir (26 Kas: "Session activation failed"):
    /// önce eylemin içinde ~3 sn denenir; olmazsa eylem döner ve arka planda ~12 sn daha denenir.
    static func baslat(_ m: AppModel) async throws {
        tani("baslat: perform")
        let durum = KayitAttributes.ContentState(baslangic: Date())
        do {
            _ = try Activity.request(attributes: KayitAttributes(), content: .init(state: durum, staleDate: nil))
            tani("kart açıldı")
        } catch {
            tani("kart hatası: \(error.localizedDescription)")
            throw SiriLink.Hata("Kilit ekranı kartı açılamadı: \(error.localizedDescription).")
        }
        m.backgroundRecording = true
        for i in 0..<6 {
            if await dene(m, i) { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        let gorev = UIApplication.shared.beginBackgroundTask(withName: "siri-kayit") {
            tani("arka plan süresi bitti")
        }
        Task { @MainActor in
            defer { UIApplication.shared.endBackgroundTask(gorev) }
            for i in 6..<30 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard m.backgroundRecording else { tani("bekleme: Bitir'e basılmış"); return }
                if await dene(m, i) { return }
            }
            tani("kayıt başlamadı, kart kapatıldı")
            m.backgroundRecording = false
            await kapat()
        }
    }

    private static func dene(_ m: AppModel, _ i: Int) async -> Bool {
        if await m.recorder.start(mixable: true) {
            tani("kayıt başladı (deneme \(i))")
            m.recordingStartedInBackground()
            return true
        }
        tani("deneme \(i): \(m.recorder.lastError ?? "?")")
        return false
    }

    /// Düğme: kayıt yoksa başlat, varsa bitir.
    static func dugme(_ m: AppModel) async throws {
        tani("düğme: kayıt \(m.recorder.isRecording ? "sürüyor" : "yok")")
        if m.recorder.isRecording || m.backgroundRecording { await bitir(m) } else { try await baslat(m) }
    }

    static func bitir(_ m: AppModel) async {
        tani("bitir: kayıt \(m.recorder.isRecording ? "sürüyordu" : "yoktu")")
        if m.recorder.isRecording { await m.toggleRecording() }   // durdurur, kuyruğa yazar, gönderir
        m.backgroundRecording = false
        await kapat()
    }

    static func kapat() async {
        for a in Activity<KayitAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }
}
#endif
