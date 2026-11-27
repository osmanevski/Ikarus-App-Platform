import Foundation
import CoreGraphics
import CoreText
import ImageIO

/// Demo kip: ders PDF'i yerine telefon boyutunda (360×640 pt) üç sayfalık nötr bir örnek
/// çizer. Gerçek ders içeriği pakete girmez.
enum DemoPdf {
    static func render(title: String, to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 360, height: 640)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box,
                                  [kCGPDFContextTitle as String: title] as CFDictionary) else {
            throw APIError.decoding("demo PDF yazılamadı")
        }
        let pages: [(String, [String])] = [
            (title, ["Demo kip: örnek sayfa.", "", "1. Transfer fonksiyonu",
                     "G(s) = Y(s) / U(s)", "", "2. Kapalı çevrim", "T(s) = G / (1 + G·H)"]),
            ("Kararlılık", ["Routh tablosu: ilk sütunda", "işaret değişimi = sağ yarı", "düzlemdeki kök sayısı.", "",
                            "Kök yer eğrisi: K 0 → ∞", "kutuplardan sıfırlara."]),
            ("Özet", ["Bu PDF demo verisidir.", "Gerçek dosyalar sunucudan", "indirilir ve önbelleğe alınır."]),
        ]
        for (i, page) in pages.enumerated() {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 0.98, green: 0.97, blue: 0.94, alpha: 1))
            ctx.fill(box)
            draw(page.0, at: CGPoint(x: 24, y: 590), size: 22, bold: true, in: ctx)
            for (k, line) in page.1.enumerated() {
                draw(line, at: CGPoint(x: 24, y: 548 - CGFloat(k) * 24), size: 15, bold: false, in: ctx)
            }
            if i == 0 { diagram(ctx, y: 230) }
            draw("\(i + 1) / \(pages.count)", at: CGPoint(x: 300, y: 24), size: 11, bold: false, in: ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    private static func draw(_ text: String, at p: CGPoint, size: CGFloat, bold: Bool, in ctx: CGContext) {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.17, green: 0.15, blue: 0.13, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        ctx.textPosition = p
        CTLineDraw(line, ctx)
    }

    /// Basit blok diyagram: U → [G] → Y, H geri besleme.
    private static func diagram(_ ctx: CGContext, y: CGFloat) {
        ctx.setStrokeColor(CGColor(red: 0.55, green: 0.33, blue: 0.2, alpha: 1))
        ctx.setLineWidth(2)
        ctx.stroke(CGRect(x: 140, y: y + 60, width: 80, height: 44))
        ctx.stroke(CGRect(x: 140, y: y, width: 80, height: 36))
        ctx.strokeEllipse(in: CGRect(x: 80, y: y + 70, width: 24, height: 24))
        ctx.move(to: CGPoint(x: 30, y: y + 82)); ctx.addLine(to: CGPoint(x: 80, y: y + 82))
        ctx.move(to: CGPoint(x: 104, y: y + 82)); ctx.addLine(to: CGPoint(x: 140, y: y + 82))
        ctx.move(to: CGPoint(x: 220, y: y + 82)); ctx.addLine(to: CGPoint(x: 330, y: y + 82))
        ctx.move(to: CGPoint(x: 280, y: y + 82)); ctx.addLine(to: CGPoint(x: 280, y: y + 18))
        ctx.addLine(to: CGPoint(x: 220, y: y + 18))
        ctx.move(to: CGPoint(x: 140, y: y + 18)); ctx.addLine(to: CGPoint(x: 92, y: y + 18))
        ctx.addLine(to: CGPoint(x: 92, y: y + 70))
        ctx.strokePath()
        draw("G(s)", at: CGPoint(x: 164, y: y + 76), size: 15, bold: true, in: ctx)
        draw("H(s)", at: CGPoint(x: 164, y: y + 12), size: 15, bold: true, in: ctx)
        draw("U", at: CGPoint(x: 30, y: y + 90), size: 13, bold: false, in: ctx)
        draw("Y", at: CGPoint(x: 320, y: y + 90), size: 13, bold: false, in: ctx)
    }
}

extension DemoAPI {
    public func downloadCoursePdf(_ pdf: CoursePdf) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString).pdf")
        try DemoPdf.render(title: pdf.title, to: url)
        return url
    }
}

/// Demo kip: Notion kapağı yerine çizilen nötr bir görsel (gece göğü: noktalar ve ince çizgiler).
/// Gerçek kapaklar pakete girmez; sunucudan gelir.
enum DemoCover {
    static func png(seed: String) throws -> Data {
        let w = 1200, h = 400
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw APIError.decoding("demo kapak çizilemedi")
        }
        var rng = UInt64(truncatingIfNeeded: seed.unicodeScalars.reduce(1469598103934665603) { ($0 ^ UInt64($1.value)) &* 1099511628211 })
        func next() -> CGFloat { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(rng >> 33) / CGFloat(1 << 31) }
        let warm = seed.hasPrefix("kitap")
        ctx.setFillColor(warm ? CGColor(red: 0.20, green: 0.13, blue: 0.09, alpha: 1)
                              : CGColor(red: 0.05, green: 0.07, blue: 0.14, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for _ in 0..<14 {   // yumuşak lekeler
            let r = 60 + next() * 140
            ctx.setFillColor(warm ? CGColor(red: 0.75, green: 0.48, blue: 0.25, alpha: 0.10)
                                  : CGColor(red: 0.35, green: 0.45, blue: 0.75, alpha: 0.10))
            ctx.fillEllipse(in: CGRect(x: next() * CGFloat(w) - r, y: next() * CGFloat(h) - r, width: r * 2, height: r * 2))
        }
        var pts: [CGPoint] = []
        for _ in 0..<70 { pts.append(CGPoint(x: next() * CGFloat(w), y: next() * CGFloat(h))) }
        ctx.setStrokeColor(CGColor(red: 0.85, green: 0.85, blue: 0.95, alpha: 0.18))
        ctx.setLineWidth(1)
        for i in 1..<pts.count where next() < 0.5 { ctx.move(to: pts[i - 1]); ctx.addLine(to: pts[i]) }
        ctx.strokePath()
        for p in pts {
            let r = 1 + next() * 2.5
            ctx.setFillColor(CGColor(red: 0.95, green: 0.92, blue: 0.85, alpha: 0.5 + next() * 0.5))
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
        guard let img = ctx.makeImage() else { throw APIError.decoding("demo kapak çizilemedi") }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw APIError.decoding("demo kapak yazılamadı")
        }
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }
}

extension DemoAPI {
    public func coverImage(id: String) async throws -> Data {
        guard id.hasPrefix("demo-") else { throw APIError.notFound }
        return try DemoCover.png(seed: String(id.dropFirst(5)))
    }
}
