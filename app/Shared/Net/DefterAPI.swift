import Foundation

/// Defter sunucusunun API.md v1 yüzeyi. Gerçek istemci (`HTTPAPI`), demo
/// (`DemoAPI`) ve testlerdeki sahte istemci bu protokolü uygular.
public protocol DefterAPI: Sendable {
    func health() async throws -> Health
    func postLocations(_ points: [LocationPoint]) async throws -> LocationsResult
    func postActivities(_ segments: [ActivitySegment]) async throws -> ActivitiesResult
    /// `kind=voice` ise `audio` m4a dosyasının yolu. Aynı `meta.id` ile tekrar
    /// gönderim idempotenttir (sunucu mevcut kaydı döner).
    func postEntry(meta: EntryMeta, audio: URL?) async throws -> Entry
    func entry(id: String) async throws -> Entry
    /// Asıl sesi geçici bir dosyaya indirir ve yolunu döner.
    func downloadAudio(id: String) async throws -> URL
    func patchEntry(id: String, text: String?, transcript: String?) async throws -> Entry
    func day(_ key: String) async throws -> Day
    func days(from: String, to: String) async throws -> [DaySummary]
    func places() async throws -> [Place]
    func renamePlace(id: String, name: String) async throws
    /// Haritadan bulunan ad: sunucu yalnız adsız yere yazar.
    func autoNamePlace(id: String, name: String) async throws
    /// Konum verisi olan günler (takvim işaretleri).
    func locationDays(from: String, to: String) async throws -> [String]
    func fixStay(id: String, placeId: String?, name: String?) async throws
    func ask(question: String, day: String?) async throws -> AskResponse

    // v1.1 — Notlarım
    func home() async throws -> HomeResponse
    func collection(_ key: String, q: String?, status: String?) async throws -> CollectionResponse
    func note(ref: String) async throws -> Note
    func journal(from: String?, to: String?, q: String?) async throws -> [JournalDay]
    func search(_ q: String) async throws -> [SearchResult]

    // v1.2 — Bağlamlı Sor
    func askModels() async throws -> AskModelsResponse
    func ask(_ request: AskRequest) async throws -> AskResponse
    /// Ö5 (21 Kas): cevap yazıldıkça. Desteklemeyen API'de tek parça (`done`).
    func askStream(_ request: AskRequest) -> AsyncThrowingStream<AskStreamEvent, Error>

    // v1.3 — Günlük Defter'in: yazma, silme, sürümler
    func putDoc(day: String, body: String, baseVersion: Int?) async throws -> DayDoc
    func deleteDay(_ day: String) async throws
    func restoreDay(_ day: String, version: Int?) async throws -> DayDoc
    func docVersions(_ day: String) async throws -> [DocVersion]
    func deleteEntry(id: String) async throws
    func restoreEntry(id: String) async throws

    // v1.4 — Koleksiyon kayıtları (vault dosyaları)
    func createItem(_ key: String, _ edit: CollectionItemEdit) async throws -> Note
    func patchItem(_ key: String, ref: String, _ edit: CollectionItemEdit) async throws -> Note
    func deleteItem(_ key: String, ref: String) async throws
    func restoreItem(_ key: String, ref: String) async throws -> Note

    // v1.5 — Ders PDF'leri
    /// PDF'i geçici bir dosyaya indirir ve yolunu döner (önbellek: `CoursePdfCache`).
    func downloadCoursePdf(_ pdf: CoursePdf) async throws -> URL

    // v1.6 — Notion kapak görselleri
    /// Kapağın baytları (`GET /v1/kapak/{id}`); kimlik içeriğe bağlı, önbellek `CoverImage`'da.
    func coverImage(id: String) async throws -> Data

    // v1.7 — Kayıtlardan eser önerisi
    func suggestions() async throws -> [EserSuggestion]
    /// 25 Kas: kayıttaki açık komutlar (anımsatıcı/olay), telefon yazar.
    func commands() async throws -> [DeviceCommand]
    func commandResult(id: String, done: Bool, message: String?) async throws
    /// 26 Kas: sessiz bildirim için cihaz anahtarı (APNs). sandbox: geliştirme kurulumu.
    func registerPush(token: String, sandbox: Bool) async throws
    func acceptSuggestion(id: String) async throws -> EserSuggestion
    func dismissSuggestion(id: String) async throws -> EserSuggestion

    // v1.8 — Fotoğraflar ve günlüğün özet sayıları
    /// `data`: gönderilecek görsel (istemci önceden 2560 px JPEG'e indirir). Aynı `meta.id` idempotent.
    /// `thumb`: küçük önizleme JPEG'i (sunucuda kalır; aslı Drive'a gider).
    func uploadPhoto(meta: PhotoMeta, data: Data, thumb: Data?) async throws -> Photo
    /// `small`: önizleme (gün ızgarası); false: tam boy (sunucu gerekirse Drive'dan getirir).
    func photoData(id: String, small: Bool) async throws -> Data
    func deletePhoto(id: String) async throws
    func restorePhoto(id: String) async throws
    func insights() async throws -> JournalInsights
    func bildirimler() async throws -> BildirimListe
    func bildirimEylem(anahtar: String, eylem: String) async throws -> Bildirim

    // v1.9 — Yerler haritası
    func placeDays() async throws -> [PlaceDays]

    // İstatistik paneli: yil nil = bütün zaman
    func istatistik(yil: String?) async throws -> Istatistik
}

/// v1.1 uçlarını uygulamayan istemciler (test sahteleri) için: "yok" sayılır.
public extension DefterAPI {
    func locationDays(from: String, to: String) async throws -> [String] { [] }
    func autoNamePlace(id: String, name: String) async throws { throw APIError.notFound }
    func home() async throws -> HomeResponse { throw APIError.notFound }
    func collection(_ key: String, q: String?, status: String?) async throws -> CollectionResponse { throw APIError.notFound }
    func note(ref: String) async throws -> Note { throw APIError.notFound }
    func journal(from: String?, to: String?, q: String?) async throws -> [JournalDay] { throw APIError.notFound }
    func search(_ q: String) async throws -> [SearchResult] { throw APIError.notFound }
    func askModels() async throws -> AskModelsResponse { throw APIError.notFound }
    func putDoc(day: String, body: String, baseVersion: Int?) async throws -> DayDoc { throw APIError.notFound }
    func deleteDay(_ day: String) async throws { throw APIError.notFound }
    func restoreDay(_ day: String, version: Int?) async throws -> DayDoc { throw APIError.notFound }
    func docVersions(_ day: String) async throws -> [DocVersion] { throw APIError.notFound }
    func deleteEntry(id: String) async throws { throw APIError.notFound }
    func restoreEntry(id: String) async throws { throw APIError.notFound }
    func createItem(_ key: String, _ edit: CollectionItemEdit) async throws -> Note { throw APIError.notFound }
    func patchItem(_ key: String, ref: String, _ edit: CollectionItemEdit) async throws -> Note { throw APIError.notFound }
    func deleteItem(_ key: String, ref: String) async throws { throw APIError.notFound }
    func restoreItem(_ key: String, ref: String) async throws -> Note { throw APIError.notFound }
    func downloadCoursePdf(_ pdf: CoursePdf) async throws -> URL { throw APIError.notFound }
    func coverImage(id: String) async throws -> Data { throw APIError.notFound }
    func suggestions() async throws -> [EserSuggestion] { [] }
    func commands() async throws -> [DeviceCommand] { [] }
    func commandResult(id: String, done: Bool, message: String?) async throws {}
    func registerPush(token: String, sandbox: Bool) async throws {}
    func acceptSuggestion(id: String) async throws -> EserSuggestion { throw APIError.notFound }
    func dismissSuggestion(id: String) async throws -> EserSuggestion { throw APIError.notFound }
    func uploadPhoto(meta: PhotoMeta, data: Data, thumb: Data?) async throws -> Photo { throw APIError.notFound }
    func photoData(id: String, small: Bool) async throws -> Data { throw APIError.notFound }
    func uploadPhoto(meta: PhotoMeta, data: Data) async throws -> Photo { try await uploadPhoto(meta: meta, data: data, thumb: nil) }
    func photoData(id: String) async throws -> Data { try await photoData(id: id, small: false) }
    func deletePhoto(id: String) async throws { throw APIError.notFound }
    func restorePhoto(id: String) async throws { throw APIError.notFound }
    func insights() async throws -> JournalInsights { throw APIError.notFound }
    func bildirimler() async throws -> BildirimListe { BildirimListe() }
    func bildirimEylem(anahtar: String, eylem: String) async throws -> Bildirim { throw APIError.notFound }
    func placeDays() async throws -> [PlaceDays] { throw APIError.notFound }
    func istatistik(yil: String?) async throws -> Istatistik { throw APIError.notFound }
    /// Eski istemciler: bağlam ve model yok sayılır.
    func ask(_ request: AskRequest) async throws -> AskResponse {
        try await ask(question: request.question, day: request.day)
    }
    func askStream(_ request: AskRequest) -> AsyncThrowingStream<AskStreamEvent, Error> {
        AsyncThrowingStream { cont in
            let t = Task {
                do { cont.yield(.done(try await self.ask(request))); cont.finish() }
                catch { cont.finish(throwing: error) }
            }
            cont.onTermination = { _ in t.cancel() }
        }
    }
}

public enum APIError: Error, LocalizedError, Equatable {
    case notConfigured
    case network(String)
    case unauthorized
    case http(status: Int, code: String?, message: String?)
    case decoding(String)
    case notFound

    /// Kuyruk için: aynı istek sonra tekrar denenmeli mi?
    /// Gün belgesi başka yerde değişti (409): yerel metin korunur, sunucudaki gösterilir.
    public var isConflict: Bool { if case .http(409, _, _) = self { true } else { false } }

    public var isRetryable: Bool {
        switch self {
        case .network, .unauthorized, .notConfigured: true
        case .http(let s, _, _): s >= 500 || s == 408 || s == 429
        case .decoding, .notFound: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .notConfigured: "Sunucu adresi ya da token girilmedi."
        case .network(let m): "Sunucuya ulaşılamadı. \(m)"
        case .unauthorized: "Token reddedildi (401)."
        case .http(let s, _, let m): m ?? "Sunucu hatası (\(s))."
        case .decoding(let m): "Cevap çözümlenemedi: \(m)"
        case .notFound: "Bulunamadı."
        }
    }
}
