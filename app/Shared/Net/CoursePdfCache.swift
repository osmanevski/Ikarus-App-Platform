import Foundation

/// Ders PDF'lerinin cihazdaki önbelleği (v1.5).
///
/// Yol: `<Caches>/DersPDF/<id>-<sürüm>/<özgün dosya adı>`. Sürüm `size` + `modified`'dan
/// türer: sunucuda dosya değişince yeni klasör iner, aynı kimliğin eski sürümleri silinir.
/// Özgün ad korunur ki paylaşım menüsü dosyayı doğru adla göndersin. Caches klasörü
/// sistemce boşaltılabilir; o zaman bir sonraki açılışta yeniden iner.
public struct CoursePdfCache: Sendable {
    public let root: URL

    public init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DersPDF", isDirectory: true)
    }

    static func version(_ pdf: CoursePdf) -> String {
        let t = pdf.modified.map { String(Int($0.timeIntervalSince1970)) } ?? "0"
        return "\(pdf.size)-\(t)"
    }

    /// Kimlik sunucudan gelir; yine de yalnız güvenli karakterler klasör adına girer.
    static func safe(_ s: String) -> String {
        let ok = s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" }
        return String(String(String.UnicodeScalarView(ok)).prefix(64))
    }

    static func fileName(_ pdf: CoursePdf) -> String {
        var name = (pdf.file as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        if name.isEmpty || name.hasPrefix(".") { name = "\(safe(pdf.id)).pdf" }
        if !name.lowercased().hasSuffix(".pdf") { name += ".pdf" }
        return name
    }

    func folder(_ pdf: CoursePdf) -> URL {
        root.appendingPathComponent("\(Self.safe(pdf.id))-\(Self.version(pdf))", isDirectory: true)
    }

    /// Önbellekteki dosya (varsa).
    public func cached(_ pdf: CoursePdf) -> URL? {
        let u = folder(pdf).appendingPathComponent(Self.fileName(pdf))
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Önbellekte varsa onu, yoksa indirip yerleştirdiğini döner.
    public func file(for pdf: CoursePdf, api: DefterAPI) async throws -> URL {
        if let u = cached(pdf) { return u }
        let tmp = try await api.downloadCoursePdf(pdf)
        return try store(tmp, for: pdf)
    }

    /// İndirilmiş geçici dosyayı yerine taşır, aynı kimliğin eski sürümlerini siler.
    @discardableResult
    public func store(_ tmp: URL, for pdf: CoursePdf) throws -> URL {
        let fm = FileManager.default
        let dir = folder(pdf)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(Self.fileName(pdf))
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: tmp, to: dest)
        let prefix = "\(Self.safe(pdf.id))-"
        for old in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix(prefix) && old.lastPathComponent != dir.lastPathComponent {
            try? fm.removeItem(at: old)
        }
        return dest
    }
}
