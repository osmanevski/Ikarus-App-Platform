import SwiftUI

/// Yazı boyutu (Osman, 20 Kas: "yazılar küçük, zoom in zoom out mı yapsak"): Görüntü menüsünde
/// Büyüt ⌘+, Küçült ⌘−, Gerçek Boyut ⌘0. Mac'te sistem yazı stilleri sabit boyutta çizildiği
/// (`dynamicTypeSize` etkisiz) için bütün yazılar `Theme.f(_:)` üzerinden `Theme.zoomScale` ile
/// ölçeklenir; düzenleyici ve tablo satır yüksekliği de aynı ölçeği kullanır. Seçim kalıcıdır.
enum MacZoom {
    static let scales: [CGFloat] = [0.85, 0.92, 1.0, 1.08, 1.16, 1.3, 1.45]
    /// Gerçek boyut: gövde ~14 pt (Mac'in 13 pt'u yerine; Notion gövdesine yakın).
    static let defaultIndex = 3
    static let key = "mac.yazi.boyut"

    static func load() -> Int {
        let d = UserDefaults.standard
        guard d.object(forKey: key) != nil else { return defaultIndex }
        return clamp(d.integer(forKey: key))
    }
    static func save(_ i: Int) { UserDefaults.standard.set(i, forKey: key) }
    static func clamp(_ i: Int) -> Int { min(max(0, i), scales.count - 1) }
    static func apply(_ i: Int) { Theme.zoomScale = scales[clamp(i)] }
}
