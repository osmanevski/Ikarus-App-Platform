import Foundation

/// API.md v1'in HTTP istemcisi. Taban adres `{BASE}`; uçlar `{BASE}/v1/...`.
public struct HTTPAPI: DefterAPI {
    public let base: URL
    public let token: String
    let session: URLSession

    public init(base: URL, token: String, session: URLSession = .shared) {
        self.base = HTTPAPI.normalize(base)
        self.token = token
        self.session = session
    }

    /// Kullanıcı `/v1` ile ya da sonda eğik çizgiyle yazmış olabilir.
    static func normalize(_ url: URL) -> URL {
        var s = url.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix("/v1") { s.removeLast(3) }
        return URL(string: s) ?? url
    }

    func url(_ path: String, query: [URLQueryItem] = []) -> URL {
        var c = URLComponents(url: base.appendingPathComponent("v1").appendingPathComponent(path),
                              resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query }
        return c.url!
    }

    func request(_ method: String, _ path: String, query: [URLQueryItem] = [],
                 json: Data? = nil, auth: Bool = true) -> URLRequest {
        var r = URLRequest(url: url(path, query: query))
        r.httpMethod = method
        r.timeoutInterval = 30
        if auth { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let json { r.httpBody = json; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    func send(_ req: URLRequest) async throws -> Data {
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) }
        catch { throw APIError.network(error.localizedDescription) }
        try Self.check(resp, data)
        return data
    }

    static func check(_ resp: URLResponse, _ data: Data) throws {
        guard let http = resp as? HTTPURLResponse else { throw APIError.network("HTTP cevabı yok") }
        switch http.statusCode {
        case 200..<300: return
        case 401: throw APIError.unauthorized
        case 404: throw APIError.notFound
        default:
            let body = try? DefterJSON.decoder.decode(APIErrorBody.self, from: data)
            throw APIError.http(status: http.statusCode, code: body?.error.code, message: body?.error.message)
        }
    }

    func decode<T: Decodable>(_ t: T.Type, _ data: Data) throws -> T {
        do { return try DefterJSON.decoder.decode(t, from: data) }
        catch { throw APIError.decoding(String(describing: error)) }
    }

    func body<T: Encodable>(_ v: T) throws -> Data { try DefterJSON.encoder.encode(v) }

    // MARK: Uçlar

    public func health() async throws -> Health {
        try decode(Health.self, try await send(request("GET", "health", auth: false)))
    }

    public func postLocations(_ points: [LocationPoint]) async throws -> LocationsResult {
        struct B: Encodable { let points: [LocationPoint] }
        return try decode(LocationsResult.self, try await send(request("POST", "locations", json: try body(B(points: points)))))
    }

    public func postActivities(_ segments: [ActivitySegment]) async throws -> ActivitiesResult {
        struct B: Encodable { let segments: [ActivitySegment] }
        return try decode(ActivitiesResult.self, try await send(request("POST", "activities", json: try body(B(segments: segments)))))
    }

    public func postEntry(meta: EntryMeta, audio: URL?) async throws -> Entry {
        var form = Multipart()
        form.add(name: "meta", data: try body(meta), contentType: "application/json")
        if let audio {
            let data: Data
            do { data = try Data(contentsOf: audio) } catch { throw APIError.decoding("Ses dosyası okunamadı: \(audio.lastPathComponent)") }
            form.add(name: "audio", filename: "\(meta.id).m4a", data: data, contentType: "audio/m4a")
        }
        var r = request("POST", "entries")
        r.timeoutInterval = 300
        r.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.upload(for: r, from: form.finish()) }
        catch { throw APIError.network(error.localizedDescription) }
        try Self.check(resp, data)
        return try decode(Entry.self, data)
    }

    public func entry(id: String) async throws -> Entry {
        try decode(Entry.self, try await send(request("GET", "entries/\(id)")))
    }

    public func downloadAudio(id: String) async throws -> URL {
        var r = request("GET", "entries/\(id)/audio")
        r.setValue("audio/*", forHTTPHeaderField: "Accept")
        r.timeoutInterval = 120
        let (tmp, resp): (URL, URLResponse)
        do { (tmp, resp) = try await session.download(for: r) }
        catch { throw APIError.network(error.localizedDescription) }
        try Self.check(resp, Data())
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(id).m4a")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    public func downloadCoursePdf(_ pdf: CoursePdf) async throws -> URL {
        var r = request("GET", "ders-pdf/\(pdf.id)")
        r.setValue("application/pdf", forHTTPHeaderField: "Accept")
        r.timeoutInterval = 120
        let (tmp, resp): (URL, URLResponse)
        do { (tmp, resp) = try await session.download(for: r) }
        catch { throw APIError.network(error.localizedDescription) }
        try Self.check(resp, Data())
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("ders-pdf-\(UUID().uuidString).pdf")
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    public func coverImage(id: String) async throws -> Data {
        var r = request("GET", "kapak/\(id)")
        r.setValue("image/*", forHTTPHeaderField: "Accept")
        r.timeoutInterval = 60
        return try await send(r)
    }

    // v1.8 — fotoğraflar, özet sayılar

    public func uploadPhoto(meta: PhotoMeta, data: Data, thumb: Data?) async throws -> Photo {
        var form = Multipart()
        form.add(name: "meta", data: try body(meta), contentType: "application/json")
        form.add(name: "photo", filename: "\(meta.id).jpg", data: data, contentType: "image/jpeg")
        if let thumb { form.add(name: "thumb", filename: "\(meta.id)-k.jpg", data: thumb, contentType: "image/jpeg") }
        var r = request("POST", "photos")
        r.timeoutInterval = 120
        r.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        let (out, resp): (Data, URLResponse)
        do { (out, resp) = try await session.upload(for: r, from: form.finish()) }
        catch { throw APIError.network(error.localizedDescription) }
        try Self.check(resp, out)
        return try decode(Photo.self, out)
    }

    public func photoData(id: String, small: Bool) async throws -> Data {
        var r = request("GET", "photos/\(id)", query: small ? [URLQueryItem(name: "boyut", value: "kucuk")] : [])
        r.setValue("image/*", forHTTPHeaderField: "Accept")
        r.timeoutInterval = 60
        return try await send(r)
    }

    public func deletePhoto(id: String) async throws { _ = try await send(request("DELETE", "photos/\(id)")) }
    public func restorePhoto(id: String) async throws { _ = try await send(request("POST", "photos/\(id)/restore")) }

    public func insights() async throws -> JournalInsights {
        try decode(JournalInsights.self, try await send(request("GET", "insights")))
    }

    public func patchEntry(id: String, text: String?, transcript: String?) async throws -> Entry {
        var dict: [String: String] = [:]
        if let text { dict["text"] = text }
        if let transcript { dict["transcript"] = transcript }
        return try decode(Entry.self, try await send(request("PATCH", "entries/\(id)", json: try body(dict))))
    }

    public func day(_ key: String) async throws -> Day {
        try decode(Day.self, try await send(request("GET", "days/\(key)")))
    }

    public func days(from: String, to: String) async throws -> [DaySummary] {
        let d = try await send(request("GET", "days", query: [.init(name: "from", value: from), .init(name: "to", value: to)]))
        return try decode(DaysResponse.self, d).days
    }

    public func places() async throws -> [Place] {
        let d = try await send(request("GET", "places"))
        // Sözleşme cevap biçimini yazmıyor: `{"places": [...]}` ya da düz dizi kabul.
        struct Wrapped: Decodable { let places: [Place] }
        if let w = try? DefterJSON.decoder.decode(Wrapped.self, from: d) { return w.places }
        return try decode([Place].self, d)
    }

    public func istatistik(yil: String?) async throws -> Istatistik {
        var r = request("GET", "istatistik", query: yil.map { [URLQueryItem(name: "yil", value: $0)] } ?? [])
        r.timeoutInterval = 120   // ilk çağrıda sunucu bütün günleri özetler
        return try decode(Istatistik.self, try await send(r))
    }

    public func placeDays() async throws -> [PlaceDays] {
        struct R: Decodable { let places: [PlaceDays] }
        var r = request("GET", "places/days")
        r.timeoutInterval = 120   // ilk çağrıda sunucu eski günlerin duraklarını türetir
        return try decode(R.self, try await send(r)).places
    }

    public func renamePlace(id: String, name: String) async throws {
        _ = try await send(request("PATCH", "places/\(id)", json: try body(["name": name])))
    }

    public func locationDays(from: String, to: String) async throws -> [String] {
        struct R: Decodable { let days: [String] }
        let r = request("GET", "timeline/days", query: Self.items([("from", from), ("to", to)]))
        return try decode(R.self, try await send(r)).days
    }

    public func autoNamePlace(id: String, name: String) async throws {
        _ = try await send(request("PATCH", "places/\(id)", json: try body(["name": name, "named_by": "map"])))
    }

    public func fixStay(id: String, placeId: String?, name: String?) async throws {
        var dict: [String: String] = [:]
        if let placeId { dict["place_id"] = placeId }
        if let name { dict["name"] = name }
        _ = try await send(request("PATCH", "timeline/stays/\(id)", json: try body(dict)))
    }

    public func ask(question: String, day: String?) async throws -> AskResponse {
        struct B: Encodable { let question: String; let day: String? }
        var r = request("POST", "ask", json: try body(B(question: question, day: day)))
        r.timeoutInterval = 180
        return try decode(AskResponse.self, try await send(r))
    }
}

// MARK: - v1.1 Notlarım

extension HTTPAPI {
    static func items(_ pairs: [(String, String?)]) -> [URLQueryItem] {
        pairs.compactMap { k, v in
            guard let v, !v.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return URLQueryItem(name: k, value: v)
        }
    }

    public func home() async throws -> HomeResponse {
        try decode(HomeResponse.self, try await send(request("GET", "home")))
    }

    public func collection(_ key: String, q: String?, status: String?) async throws -> CollectionResponse {
        let r = request("GET", "collections/\(key)", query: Self.items([("q", q), ("status", status)]))
        return try decode(CollectionResponse.self, try await send(r))
    }

    public func createItem(_ key: String, _ edit: CollectionItemEdit) async throws -> Note {
        try decode(Note.self, try await send(request("POST", "collections/\(key)/items", json: try body(edit))))
    }

    public func patchItem(_ key: String, ref: String, _ edit: CollectionItemEdit) async throws -> Note {
        try decode(Note.self, try await send(request("PATCH", "collections/\(key)/items/\(ref)", json: try body(edit))))
    }

    public func deleteItem(_ key: String, ref: String) async throws {
        _ = try await send(request("DELETE", "collections/\(key)/items/\(ref)"))
    }

    public func restoreItem(_ key: String, ref: String) async throws -> Note {
        try decode(Note.self, try await send(request("POST", "collections/\(key)/items/\(ref)/restore")))
    }

    // MARK: v1.7 — Eser önerisi

    public func bildirimler() async throws -> BildirimListe {
        try decode(BildirimListe.self, try await send(request("GET", "bildirimler")))
    }

    public func bildirimEylem(anahtar: String, eylem: String) async throws -> Bildirim {
        // appendingPathComponent yolu kendisi kodlar; anahtar eğik çizgi taşımaz (sözleşme).
        try decode(Bildirim.self, try await send(request("POST", "bildirimler/\(anahtar)/eylem", json: try body(["eylem": eylem]))))
    }

    public func suggestions() async throws -> [EserSuggestion] {
        try decode(SuggestionsResponse.self, try await send(request("GET", "suggestions"))).suggestions
    }

    public func commands() async throws -> [DeviceCommand] {
        try decode(CommandsResponse.self, try await send(request("GET", "commands"))).commands
    }

    public func commandResult(id: String, done: Bool, message: String?) async throws {
        struct B: Encodable { let status: String; let message: String? }
        _ = try await send(request("POST", "commands/\(id)/result",
                                   json: try body(B(status: done ? "yapildi" : "hata", message: message))))
    }

    public func registerPush(token: String, sandbox: Bool) async throws {
        struct B: Encodable { let token: String; let ortam: String }
        _ = try await send(request("POST", "devices/push",
                                   json: try body(B(token: token, ortam: sandbox ? "sandbox" : "production"))))
    }

    public func acceptSuggestion(id: String) async throws -> EserSuggestion {
        try decode(EserSuggestion.self, try await send(request("POST", "suggestions/\(id)/accept")))
    }

    public func dismissSuggestion(id: String) async throws -> EserSuggestion {
        try decode(EserSuggestion.self, try await send(request("POST", "suggestions/\(id)/dismiss")))
    }

    public func note(ref: String) async throws -> Note {
        try decode(Note.self, try await send(request("GET", "notes/\(ref)")))
    }

    public func journal(from: String?, to: String?, q: String?) async throws -> [JournalDay] {
        let r = request("GET", "journal", query: Self.items([("from", from), ("to", to), ("q", q)]))
        return try decode(JournalResponse.self, try await send(r)).days
    }

    public func search(_ q: String) async throws -> [SearchResult] {
        let r = request("GET", "search", query: Self.items([("q", q)]))
        return try decode(SearchResponse.self, try await send(r)).results
    }
}

// MARK: - v1.2 Bağlamlı Sor

extension HTTPAPI {
    // v1.3
    struct DocPutBody: Encodable { var body_md: String; var base_version: Int? }
    struct RestoreBody: Encodable { var version: Int? }

    public func putDoc(day: String, body: String, baseVersion: Int?) async throws -> DayDoc {
        try decode(DayDoc.self, try await send(request("PUT", "days/\(day)/doc",
                                                        json: try self.body(DocPutBody(body_md: body, base_version: baseVersion)))))
    }

    public func deleteDay(_ day: String) async throws {
        _ = try await send(request("DELETE", "days/\(day)"))
    }

    public func restoreDay(_ day: String, version: Int?) async throws -> DayDoc {
        try decode(DayDoc.self, try await send(request("POST", "days/\(day)/restore",
                                                        json: try self.body(RestoreBody(version: version)))))
    }

    public func docVersions(_ day: String) async throws -> [DocVersion] {
        try decode(DocVersionsResponse.self, try await send(request("GET", "days/\(day)/versions"))).versions
    }

    public func deleteEntry(id: String) async throws {
        _ = try await send(request("DELETE", "entries/\(id)"))
    }

    public func restoreEntry(id: String) async throws {
        _ = try await send(request("POST", "entries/\(id)/restore"))
    }

    public func askModels() async throws -> AskModelsResponse {
        try decode(AskModelsResponse.self, try await send(request("GET", "ask/models")))
    }

    public func ask(_ req: AskRequest) async throws -> AskResponse {
        var r = request("POST", "ask", json: try body(req))
        r.timeoutInterval = 150   // motor en çok 120 sn
        return try decode(AskResponse.self, try await send(r))
    }

    /// NDJSON akışı (`/v1/ask/stream`): her satır bir olay. Eski sunucuda (404) tek parça yola düşer.
    public func askStream(_ req: AskRequest) -> AsyncThrowingStream<AskStreamEvent, Error> {
        AsyncThrowingStream { cont in
            let t = Task {
                do {
                    var r = request("POST", "ask/stream", json: try body(req))
                    r.timeoutInterval = 260   // Hermes aracıyla tur 240 sn'ye kadar
                    r.setValue("application/x-ndjson", forHTTPHeaderField: "Accept")
                    let (bytes, resp): (URLSession.AsyncBytes, URLResponse)
                    do { (bytes, resp) = try await session.bytes(for: r) }
                    catch { throw APIError.network(error.localizedDescription) }
                    if let http = resp as? HTTPURLResponse, http.statusCode == 404 {
                        cont.yield(.done(try await ask(req))); cont.finish(); return
                    }
                    if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var data = Data()
                        for try await b in bytes { data.append(b) }
                        try Self.check(resp, data)
                    }
                    for try await line in bytes.lines {
                        guard let d = line.data(using: .utf8), !d.isEmpty,
                              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                              let type = obj["type"] as? String else { continue }
                        switch type {
                        case "delta":
                            if let text = obj["text"] as? String { cont.yield(.delta(text)) }
                        case "status":
                            if let text = obj["text"] as? String { cont.yield(.status(text)) }
                        case "done":
                            cont.yield(.done(try decode(AskResponse.self, d)))
                        case "error":
                            throw APIError.http(status: 502, code: obj["code"] as? String, message: obj["message"] as? String)
                        default: continue
                        }
                    }
                    cont.finish()
                } catch {
                    cont.finish(throwing: error)
                }
            }
            cont.onTermination = { _ in t.cancel() }
        }
    }
}

/// Basit multipart/form-data gövdesi.
struct Multipart {
    let boundary = "defter-\(UUID().uuidString)"
    private var data = Data()

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func add(name: String, filename: String? = nil, data part: Data, contentType: String) {
        var head = "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\""
        if let filename { head += "; filename=\"\(filename)\"" }
        head += "\r\nContent-Type: \(contentType)\r\n\r\n"
        data.append(Data(head.utf8)); data.append(part); data.append(Data("\r\n".utf8))
    }

    func finish() -> Data { var d = data; d.append(Data("--\(boundary)--\r\n".utf8)); return d }
}
