import AppIntents
import Foundation

/// Siri (Osman, 25 Kas 2026: "siri'yi entegre edebilir miyiz"): uygulamayı açmadan not ve soru.
/// "Hey Siri, İkarus'a not al" → Siri "Ne yazayım?" der, söylenen metin günlüğe kayıt olur
/// ("… hatırlatıcı ekle" dendiyse sunucunun komut yolu onu da ekler). "Hey Siri, İkarus'a sor" →
/// cevap Siri'de okunur; uzun sürerse soru uygulamaya bırakılır, açınca cevaplanır.
/// Aynı niyetler Kestirmeler'de, Eylem Düğmesi'nde ve Spotlight'ta da görünür.

enum SiriLink {
    /// Siri'nin okuyacağı hata: LocalizedError yetmiyor, Siri onu "Bir sorun oluştu"ya çeviriyor
    /// (26 Kas); CustomLocalizedStringResourceConvertible ile metin aynen söylenir.
    struct Hata: LocalizedError, CustomLocalizedStringResourceConvertible {
        var errorDescription: String?
        init(_ s: String) { errorDescription = s }
        var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: errorDescription ?? "Bilinmeyen hata") }
    }

    /// Uygulama açıksa onun istemcisi; değilse paylaşılan anahtarlıktaki adres ve token.
    @MainActor static func api(timeout: TimeInterval? = nil) -> HTTPAPI? {
        let base: URL?, token: String?
        if let m = AppModel.current, let a = m.httpAPI {
            base = a.base; token = a.token
        } else {
            base = Keychain.read(WidgetSnapshot.serverAccount).flatMap(URL.init(string:))
            token = Keychain.read(WidgetSnapshot.tokenAccount)
        }
        guard let base, let token, !token.isEmpty else { return nil }
        let cfg = URLSessionConfiguration.default
        if let timeout { cfg.timeoutIntervalForRequest = timeout; cfg.timeoutIntervalForResource = timeout }
        return HTTPAPI(base: base, token: token, session: URLSession(configuration: cfg))
    }

    /// Siri'nin okuyacağı düz metin: Markdown işaretleri ve bağlantı adresleri atılır, uzun cevap kısalır.
    static func sade(_ md: String, limit: Int = 700) -> String {
        var s = md
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[\[([^\]|]+)(\|[^\]]+)?\]\]"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?m)^\s{0,3}(#{1,6}|[-*•]|\d+\.)\s+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[*_`>]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\n{2,}"#, with: "\n", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count > limit else { return s }
        let kes = String(s.prefix(limit))
        if let son = kes.lastIndex(where: { ".!?".contains($0) }) { return String(kes[...son]) + " Devamı İkarus'ta." }
        return kes + "… Devamı İkarus'ta."
    }

    /// Siri'de yetişmeyen soru: uygulama açılınca İkarus çubuğunda sorulur.
    static let bekleyenSoruKey = "intent.ask"
}

struct NotAlIntent: AppIntent {
    static let title: LocalizedStringResource = "İkarus'a not al"
    static let description = IntentDescription("Söylediğin ya da yazdığın notu uygulamayı açmadan günlüğe ekler.")
    static let openAppWhenRun = false

    @Parameter(title: "Not", requestValueDialog: "Ne yazayım?")
    var metin: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = metin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw SiriLink.Hata("Not boş kaldı.") }
        // Önce doğrudan sunucuya (26 Kas: kuyruğa bırakılan not, uygulama arka planda durunca
        // gönderilmeden telefonda kaldı). Ağ yoksa kuyruk: uygulama açılınca gider.
        let meta = EntryMeta(createdAt: Date(), kind: .text, text: t)
        if let api = SiriLink.api(timeout: 15) {
            do {
                _ = try await api.postEntry(meta: meta, audio: nil)
                #if os(iOS)
                WidgetLink.reload()
                #endif
                return .result(dialog: "Günlüğe yazdım.")
            } catch {}
        }
        guard let m = AppModel.current, !m.demoMode else {
            throw SiriLink.Hata("Not gönderilemedi; İkarus'u açıp yeniden dene.")
        }
        await m.saveText(t)
        return .result(dialog: "Ağ yok; not telefonda bekliyor, İkarus'u açınca gider.")
    }
}

struct IkarusaSorIntent: AppIntent {
    static let title: LocalizedStringResource = "İkarus'a sor"
    static let description = IntentDescription("Soruyu İkarus'a sorar, cevabı Siri okur. Uzun sürerse cevap uygulamada.")
    static let openAppWhenRun = false

    @Parameter(title: "Soru", requestValueDialog: "Ne soracaksın?")
    var soru: String

    /// Siri bundan uzun beklemez; geçerse soru uygulamaya bırakılır.
    static let sure: TimeInterval = 25

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let q = soru.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { throw SiriLink.Hata("Soru boş kaldı.") }
        guard let api = SiriLink.api(timeout: Self.sure) else {
            throw SiriLink.Hata("İkarus'un sunucu anahtarı yok. Uygulamayı bir kez aç.")
        }
        let req = AskRequest(question: q, day: DayLogic.dayKey(for: Date()), context: nil, model: nil, history: [])
        do {
            let a = try await api.ask(req)
            var cevap = SiriLink.sade(a.answer)
            if !(a.actions ?? []).isEmpty { cevap += " Önerdiğim iş için İkarus'ta onay kartı var." }
            if !(a.actions ?? []).isEmpty { UserDefaults.standard.set(q, forKey: SiriLink.bekleyenSoruKey) }
            return .result(dialog: IntentDialog(stringLiteral: cevap.isEmpty ? "Cevap boş geldi." : cevap))
        } catch {
            // Zaman aşımı ya da ağ: soru kaybolmasın, uygulama açılınca sorulsun.
            UserDefaults.standard.set(q, forKey: SiriLink.bekleyenSoruKey)
            return .result(dialog: "Cevap uzun sürüyor. Soruyu İkarus'a bıraktım; uygulamayı açınca cevap orada.")
        }
    }
}
