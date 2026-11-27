#if os(iOS)
import UIKit

/// Sessiz bildirim (26 Kas 2026, Osman "Sessiz bildirim okey"): sesli nottaki "hatırlatıcı ekle"
/// işi sunucuda hazır olunca uygulama kapalı da olsa uyanır ve işi EventKit'le yazar.
/// Görünür bildirim yok; izin penceresi açılmaz (sessiz bildirim izin istemez).
final class SessizBildirim: NSObject, UIApplicationDelegate {
    static let tokenKey = "push.token"
    static let sentKey = "push.token.gonderildi"

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(hex, forKey: Self.tokenKey)
        Task { @MainActor in await Self.gonder() }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        ArkaKayit.tani("sessiz bildirim kaydı olmadı: \(error.localizedDescription)")
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        Task { @MainActor in
            ArkaKayit.tani("sessiz bildirim: komutlar")
            await AppModel.shared.runCommands()
            completionHandler(.newData)
        }
    }

    /// Anahtar değiştiyse (ya da hiç gitmediyse) sunucuya bildirir; açılışta da denenir.
    @MainActor static func gonder() async {
        let d = UserDefaults.standard
        guard let hex = d.string(forKey: tokenKey), d.string(forKey: sentKey) != hex,
              let api = AppModel.shared.api else { return }
        #if DEBUG
        let sandbox = true
        #else
        let sandbox = false
        #endif
        do {
            try await api.registerPush(token: hex, sandbox: sandbox)
            d.set(hex, forKey: sentKey)
        } catch {
            ArkaKayit.tani("sessiz bildirim anahtarı gönderilemedi: \(error.localizedDescription)")
        }
    }
}
#endif
