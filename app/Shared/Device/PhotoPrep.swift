import Foundation
import ImageIO
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Gönderilecek fotoğrafı hazırlar: uzun kenarı en çok 2560 px, yönü düzeltilmiş JPEG.
/// Yeni görsel üretildiği için EXIF (konum, cihaz) taşınmaz; yalnız çekilme zamanı ayrı alan olur.
public enum PhotoPrep {
    public struct Prepared: Sendable {
        public var data: Data
        public var width: Int
        public var height: Int
        public var takenAt: Date?
        /// Gün ızgarası için küçük JPEG (uzun kenar `thumbPixel`); sunucuda kalır, aslı Drive'a gider.
        public var thumb: Data?
    }

    public static let maxPixel = 2560
    public static let quality = 0.85
    public static let thumbPixel = 720

    public static func prepare(url: URL) -> Prepared? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return prepare(src)
    }

    public static func prepare(data: Data) -> Prepared? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return prepare(src)
    }

    static func prepare(_ src: CGImageSource) -> Prepared? {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard CGImageSourceGetCount(src) > 0,
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
              let data = jpeg(img) else { return nil }
        let small = CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbPixel,
        ] as CFDictionary).flatMap { jpeg($0, quality: 0.7) }
        return Prepared(data: data, width: img.width, height: img.height, takenAt: takenAt(src), thumb: small)
    }

    public static func jpeg(_ img: CGImage, quality q: Double = quality) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// EXIF `DateTimeOriginal` (saat dilimsiz yerel saat) → İstanbul saatiyle tarih.
    static func takenAt(_ src: CGImageSource) -> Date? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = DayLogic.timeZone
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: s)
    }

    /// Ekranda gösterilecek küçük görsel (ızgara için; tam boy gerekmez).
    public static func thumbnail(_ data: Data, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

/// Demo kip: bugüne uygulamadaki arka plan fotoğraflarından birkaç örnek fotoğraf koyar
/// (biri akşamki Moda kaydına bağlı). Yalnız demo istemcisine yazar.
public enum DemoPhotos {
    @MainActor public static func seed(_ api: DemoAPI, today: String) async {
        guard let day = try? await api.day(today), day.photos.isEmpty else { return }
        let moda = day.entries.first { ($0.transcript ?? $0.text ?? "").contains("Moda sahilinde") }
        let plan: [(String, String?, Int)] = [("arka-kizkulesi", nil, 8), ("arka-bogaz", nil, 13), ("arka-suleymaniye", moda?.id, 19)]
        for (i, (name, entry, hour)) in plan.enumerated() {
            guard let cg = cgImage(name), let p = PhotoPrep.prepare(data: PhotoPrep.jpeg(cg) ?? Data()) else { continue }
            let taken = at(today, hour: hour)
            let meta = PhotoMeta(id: "demo-foto-\(i + 1)", day: today, entryId: entry, width: p.width, height: p.height, takenAt: taken)
            _ = try? await api.uploadPhoto(meta: meta, data: p.data, thumb: p.thumb)
        }
    }

    static func at(_ day: String, hour: Int) -> Date? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = DayLogic.timeZone
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: hour))
    }

    @MainActor static func cgImage(_ name: String) -> CGImage? {
        #if canImport(AppKit)
        NSImage(named: name)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        UIImage(named: name)?.cgImage
        #endif
    }
}
