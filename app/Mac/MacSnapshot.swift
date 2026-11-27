#if DEBUG
import SwiftUI
import AppKit

/// Yalnız geliştirme: `-macSnapshot <ad>` ile arayüz ekrana gelmeyen bir pencerede kurulur, veri
/// yüklenince PNG olarak uygulamanın geçici klasörüne yazılır ve uygulama kapanır. Ekrandaki
/// pencereye, odağa ve ekran boyutuna bağlı değildir. Araç çubuğu ve başlık da çizilir.
/// `-macWidth` / `-macHeight` ölçü (varsayılan 1440 × 900), `-macWait` bekleme (sn).
enum MacSnapshot {
    @MainActor private static var window: NSWindow?

    @MainActor static func runIfAsked(model: AppModel, nav: MacNav) {
        guard let name = AppModel.arg("-macSnapshot"), window == nil else { return }
        let w = AppModel.arg("-macWidth").flatMap(Double.init) ?? MacLayout.defaultWindow.width
        let h = AppModel.arg("-macHeight").flatMap(Double.init) ?? MacLayout.defaultWindow.height
        let wait = AppModel.arg("-macWait").flatMap(Double.init) ?? 5
        let rect = NSRect(x: 0, y: 0, width: w, height: h)
        // Gerçek pencere parçalarıyla: başlık çubuğu, birleşik araç çubuğu ve arama da çizilir.
        let win = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.toolbarStyle = .unified
        if let scheme = model.look.scheme { win.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua) }
        let hc = NSHostingController(rootView: MacRoot().environment(model).environment(nav).tint(Theme.accent)
            .frame(width: w, height: h))
        hc.sceneBridgingOptions = [.toolbars, .title]
        win.contentViewController = hc
        win.setContentSize(rect.size)
        let host: NSView = win.contentView?.superview ?? hc.view
        // Ekranın dışında ama sıralı: harita ve cam yüzeyler yalnız sıralı pencerede çizilir.
        win.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        win.orderBack(nil)
        window = win
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png"))
            }
            NSApp.terminate(nil)
        }
    }
}
#endif
