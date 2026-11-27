import Foundation
import Security

/// Sunucu token'ı yalnız Keychain'de durur (UserDefaults'a yazılmaz).
public enum Keychain {
    #if DEBUG
    /// Yalnız geliştirme: ayrı paket kimliğiyle açılan deneme kopyası (ekran görüntüsü) asıl token'a
    /// dokunmasın diye servis adı ortam değişkeniyle değiştirilebilir.
    static let service = ProcessInfo.processInfo.environment["DEFTER_KEYCHAIN_SERVICE"] ?? "com.osmanevski.defter"
    #else
    static let service = "com.osmanevski.defter"
    #endif

    /// Telefonda widget'la paylaşılan anahtarlık grubu (25 Kas 2026): widget sunucuya kendi bağlanır,
    /// token'ı buradan okur. Grup iki hedefin `keychain-access-groups` yetkisinde aynı.
    #if os(iOS)
    /// Takım öneki koda yazılmaz: Info.plist'e derlemede `$(AppIdentifierPrefix)` ile girer.
    public static let sharedGroup: String? = {
        guard let g = Bundle.main.object(forInfoDictionaryKey: "DefterKeychainGroup") as? String,
              !g.hasPrefix("$"), !g.hasPrefix(".") else { return nil }
        return g
    }()
    #else
    public static let sharedGroup: String? = nil
    #endif

    public static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public static func write(_ account: String, _ value: String?) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return true }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        // Arka planda (kilitli ekranda) konum gönderimi de token'a ihtiyaç duyar.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if let g = sharedGroup { add[kSecAttrAccessGroup as String] = g }
        if SecItemAdd(add as CFDictionary, nil) == errSecSuccess { return true }
        // Paylaşım yetkisi olmayan derleme (ör. imzasız deneme): eski yere yaz.
        add.removeValue(forKey: kSecAttrAccessGroup as String)
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// Paylaşım grubundan önce yazılmış kaydı gruba taşır (widget okuyabilsin); değer aynı kalır.
    public static func share(_ account: String) {
        guard let g = sharedGroup, let v = read(account) else { return }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecAttrAccessGroup as String: g,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        if SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess { return }
        write(account, v)
    }
}
