import SwiftUI
import LinkPresentation
#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
extension Image { init(platform i: NSImage) { self.init(nsImage: i) } }
#else
import UIKit
typealias PlatformImage = UIImage
extension Image { init(platform i: UIImage) { self.init(uiImage: i) } }
#endif

/// Apple'ın bağlantı önizlemesi (LinkPresentation): sayfa başlığı ve site simgesi. Uygulama
/// açık kaldıkça bellekte tutulur; alınamayan (X, giriş isteyen sayfa) bir kez denenir.
actor LinkPreview {
    static let shared = LinkPreview()
    struct Meta: @unchecked Sendable { var title: String?; var icon: PlatformImage? }
    private var cache: [URL: Meta] = [:]

    func meta(for url: URL) async -> Meta {
        if let m = cache[url] { return m }
        var m = Meta()
        if let lp = await Self.fetch(url) {
            m.title = lp.title.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            // Simge en çok 4 sn beklenir: gelmezse başlık yine görünür.
            if let p = lp.iconProvider {
                m.icon = await withTaskGroup(of: PlatformImage?.self) { g in
                    g.addTask { await Self.image(p) }
                    g.addTask { try? await Task.sleep(nanoseconds: 4_000_000_000); return nil }
                    let first = await g.next() ?? nil
                    g.cancelAll()
                    return first
                }
            }
        }
        cache[url] = m
        return m
    }

    /// Tamamlanma bloğu: önizleme çoğu zaman bir alt kaynak hatasıyla birlikte gelir (telefonda
    /// sertifika, simge); `async` sürümü o zaman veriyi atıp hata fırlatıyordu. Veri varsa alınır.
    @MainActor private static func fetch(_ url: URL) async -> LPLinkMetadata? {
        await withCheckedContinuation { c in
            let p = LPMetadataProvider()
            p.timeout = 8
            p.shouldFetchSubresources = true
            p.startFetchingMetadata(for: url) { meta, _ in c.resume(returning: meta) }
        }
    }

    private static func image(_ p: NSItemProvider) async -> PlatformImage? {
        await withCheckedContinuation { c in
            _ = p.loadObject(ofClass: PlatformImage.self) { obj, _ in c.resume(returning: obj as? PlatformImage) }
        }
    }
}

/// Önizleme gelmezse bağlantının okunur adı ve simgesi adresten çıkarılır.
enum LinkInfo {
    static func host(_ s: String) -> String? {
        guard let h = URL(string: s)?.host() else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    static func title(_ s: String) -> String {
        guard let u = URL(string: s), let host = host(s) else { return s }
        let parts = u.path().split(separator: "/").map(String.init)
        switch host {
        case "x.com", "twitter.com":
            return parts.first.map { "@\($0) gönderisi" } ?? "X"
        case "github.com":
            if parts.first == "orgs", parts.count > 1 { return "\(parts[1]) depoları" }
            return parts.last ?? "GitHub"
        case "drive.google.com": return "Drive klasörü"
        case "maps.app.goo.gl": return "Haritada konum"
        case "claude.ai": return "Claude artifact"
        default:
            if let last = parts.last, parts.count == 1, !last.contains(".") { return last.replacingOccurrences(of: "-", with: " ") }
            return host
        }
    }

    static func symbol(forURL s: String) -> String {
        switch host(s) ?? "" {
        case "x.com", "twitter.com": return "bubble.left"
        case "github.com": return "chevron.left.forwardslash.chevron.right"
        case "drive.google.com": return "folder"
        case "maps.app.goo.gl": return "mappin.and.ellipse"
        case let h where h.contains("youtube"): return "play.rectangle"
        default: return "globe"
        }
    }

    static func symbol(forKind kind: String?) -> String {
        let k = kind ?? ""
        if k.hasPrefix("Video") { return "play.rectangle" }
        if k.hasPrefix("X") { return "bubble.left" }
        if k.hasPrefix("Sayfa") { return "globe" }
        return "doc.text"
    }
}

