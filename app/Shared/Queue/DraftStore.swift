import Foundation

/// Günlük belgesinin henüz sunucuya ulaşmamış taslağı (H1, Gemini incelemesi 19 Kas 2026).
/// Yazdıkça diske atomik yazılır; sunucu kabul edince silinir; açılışta geri yüklenir.
/// Böylece 1,2 sn'lik bekleme içinde uygulama kapanırsa ya da çevrimdışıyken kayıt
/// başarısız olursa metin kaybolmaz.
public struct DocDraft: Codable, Equatable, Sendable {
    public var day: String
    public var text: String
    /// Taslağın üstüne yazıldığı sunucu sürümü (çakışma denetimi için).
    public var baseVersion: Int?
    public var savedAt: Date
}

public struct DraftStore: Sendable {
    public let directory: URL

    public init(directory: URL = DraftStore.defaultDirectory) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Defter/Drafts", isDirectory: true)
    }

    func url(_ day: String) -> URL { directory.appendingPathComponent("\(day).json") }

    public func save(_ d: DocDraft) {
        guard let data = try? DefterJSON.encoder.encode(d) else { return }
        #if os(iOS)
        try? data.write(to: url(d.day), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: url(d.day), options: [.atomic])
        #endif
    }

    public func load(_ day: String) -> DocDraft? {
        guard let data = try? Data(contentsOf: url(day)) else { return nil }
        return try? DefterJSON.decoder.decode(DocDraft.self, from: data)
    }

    public func remove(_ day: String) { try? FileManager.default.removeItem(at: url(day)) }

    public func all() -> [DocDraft] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? DefterJSON.decoder.decode(DocDraft.self, from: Data(contentsOf: $0)) }
            .sorted { $0.day < $1.day }
    }
}
