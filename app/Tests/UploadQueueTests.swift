import XCTest

/// Sahte sunucu: çağrıları kaydeder, cevabı test belirler.
actor MockAPI: DefterAPI {
    var postedEntryIds: [String] = []
    var postedAudio: [String: Bool] = [:]
    var locationBatches: [Int] = []
    var segmentBatches: [Int] = []
    var audioState: AudioState = .pending
    var failNetwork = false
    var rejectIds: Set<String> = []
    var rejectPointIds: Set<String> = []
    var rejectSegmentStarts: Set<Date> = []
    var serverError = false

    func set(audio: AudioState) { audioState = audio }
    func set(failNetwork f: Bool) { failNetwork = f }
    func reject(_ id: String) { rejectIds.insert(id) }
    func rejectPoint(_ id: String) { rejectPointIds.insert(id) }
    func rejectSegment(start: Date) { rejectSegmentStarts.insert(start) }
    func set(serverError e: Bool) { serverError = e }

    private func net() throws { if failNetwork { throw APIError.network("çevrimdışı") } }

    func health() async throws -> Health { Health(ok: true, version: "t", engine: "stub") }
    func postLocations(_ points: [LocationPoint]) async throws -> LocationsResult {
        try net()
        if serverError { throw APIError.http(status: 503, code: nil, message: "bakım") }
        if points.contains(where: { rejectPointIds.contains($0.id) }) {
            throw APIError.http(status: 422, code: "invalid_id", message: "kimlik UUID değil")
        }
        locationBatches.append(points.count); return LocationsResult(accepted: points.count, duplicates: 0)
    }
    func postActivities(_ segments: [ActivitySegment]) async throws -> ActivitiesResult {
        try net()
        if segments.contains(where: { rejectSegmentStarts.contains($0.start) }) {
            throw APIError.http(status: 400, code: "bad_segment", message: "geçersiz")
        }
        segmentBatches.append(segments.count); return ActivitiesResult(accepted: segments.count)
    }
    func postEntry(meta: EntryMeta, audio: URL?) async throws -> Entry {
        try net()
        if rejectIds.contains(meta.id) { throw APIError.http(status: 400, code: "bad_meta", message: "geçersiz") }
        postedEntryIds.append(meta.id)
        postedAudio[meta.id] = audio.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        return make(meta.id, meta.kind)
    }
    func entry(id: String) async throws -> Entry { try net(); return make(id, .voice) }
    private func make(_ id: String, _ kind: EntryKind) -> Entry {
        Entry(id: id, day: "2026-11-19", createdAt: Date(), kind: kind, status: .queued,
              audio: kind == .voice ? EntryAudio(state: audioState, driveId: nil) : nil)
    }
    func downloadAudio(id: String) async throws -> URL { throw APIError.notFound }
    func patchEntry(id: String, text: String?, transcript: String?) async throws -> Entry { throw APIError.notFound }
    func day(_ key: String) async throws -> Day { Day(day: key) }
    func days(from: String, to: String) async throws -> [DaySummary] { [] }
    func places() async throws -> [Place] { [] }
    func renamePlace(id: String, name: String) async throws {}
    func fixStay(id: String, placeId: String?, name: String?) async throws {}
    func ask(question: String, day: String?) async throws -> AskResponse { AskResponse(answer: "", sources: [], engine: "stub") }
}

final class UploadQueueTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("defter-q-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func makeAudio() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        try Data(repeating: 7, count: 2048).write(to: u)
        return u
    }

    func meta(_ kind: EntryKind = .voice, id: String = UUID().uuidString.lowercased()) -> EntryMeta {
        EntryMeta(id: id, createdAt: Date(), kind: kind, text: kind == .text ? "not" : nil, durationS: kind == .voice ? 3 : nil)
    }

    func testAudioIsDeletedOnlyAfterServerSaysUploaded() async throws {
        let api = MockAPI()
        let q = UploadQueue(directory: dir) { api }
        let m = meta()
        try await q.enqueueEntry(meta: m, audioAt: try makeAudio())
        let maybeLocal = await q.localAudioURL(for: m.id)
        let local = try XCTUnwrap(maybeLocal)

        // 202 geldi ama ses henüz Drive'da değil → dosya kalır.
        await api.set(audio: .pending)
        var r = await q.flush()
        XCTAssertEqual(r.sentEntries, 1)
        XCTAssertEqual(r.deletedAudio, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.path))
        var s = await q.snapshot()
        XCTAssertEqual(s.entries, 0)
        XCTAssertEqual(s.awaitingAudio, 1)

        // Sunucuda yerel (henüz Drive'a gitmedi) → yine kalır.
        await api.set(audio: .local)
        r = await q.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.path))

        // Drive'a yüklendi → şimdi silinir.
        await api.set(audio: .uploaded)
        r = await q.flush()
        XCTAssertEqual(r.deletedAudio, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.path))
        s = await q.snapshot()
        XCTAssertEqual(s.awaitingAudio, 0)
        // Kayıt yalnız bir kez gönderildi; sonrası GET ile kontrol.
        let posted = await api.postedEntryIds
        XCTAssertEqual(posted, [m.id])
    }

    func testOfflineKeepsEverythingAndSurvivesRestartWithSameIds() async throws {
        let api = MockAPI()
        await api.set(failNetwork: true)
        let m = meta()
        do {
            let q = UploadQueue(directory: dir) { api }
            try await q.enqueueEntry(meta: m, audioAt: try makeAudio())
            await q.enqueue(points: [LocationPoint(id: "p1", ts: Date(), lat: 41, lon: 29, acc: 20, source: .significant)])
            let r = await q.flush()
            XCTAssertNotNil(r.error)
            let s = await q.snapshot()
            XCTAssertEqual(s.points, 1)
            XCTAssertEqual(s.entries, 1)
            XCTAssertNotNil(s.lastError)
        }
        // Uygulama yeniden açıldı: kuyruk diskten gelir, aynı kimlikle gönderir.
        await api.set(failNetwork: false)
        await api.set(audio: .uploaded)
        let q2 = UploadQueue(directory: dir) { api }
        let before = await q2.snapshot()
        XCTAssertEqual(before.total, 2)
        let r = await q2.flush()
        XCTAssertNil(r.error)
        XCTAssertEqual(r.sentPoints, 1)
        let posted = await api.postedEntryIds
        XCTAssertEqual(posted, [m.id])
        let hadAudio = await api.postedAudio[m.id]
        XCTAssertEqual(hadAudio, true)
        let after = await q2.snapshot()
        XCTAssertEqual(after.total + after.awaitingAudio, 0)
    }

    func testPointsAreBatchedAndDeduplicated() async throws {
        let api = MockAPI()
        let q = UploadQueue(directory: dir) { api }
        let pts = (0..<1200).map { LocationPoint(id: "p\($0)", ts: Date(), lat: 41, lon: 29, acc: 10, source: .significant) }
        await q.enqueue(points: pts)
        await q.enqueue(points: Array(pts.prefix(10)))   // tekrar
        let s = await q.snapshot()
        XCTAssertEqual(s.points, 1200)
        _ = await q.flush()
        let batches = await api.locationBatches
        XCTAssertEqual(batches, [500, 500, 200])
    }

    func testSegmentsWithSameStartAndTypeOverwrite() async throws {
        let api = MockAPI()
        let q = UploadQueue(directory: dir) { api }
        let t0 = Date(timeIntervalSince1970: 1_000)
        await q.enqueue(segments: [ActivitySegment(start: t0, end: t0.addingTimeInterval(60), type: .walking, confidence: .low)])
        await q.enqueue(segments: [ActivitySegment(start: t0, end: t0.addingTimeInterval(600), type: .walking, confidence: .high)])
        let s = await q.snapshot()
        XCTAssertEqual(s.segments, 1)
        _ = await q.flush()
        let b = await api.segmentBatches
        XCTAssertEqual(b, [1])
    }

    func testRejectedEntryDoesNotBlockOthersAndKeepsAudio() async throws {
        let api = MockAPI()
        await api.set(audio: .uploaded)
        let q = UploadQueue(directory: dir) { api }
        let bad = meta(), good = meta(.text)
        await api.reject(bad.id)
        try await q.enqueueEntry(meta: bad, audioAt: try makeAudio())
        try await q.enqueueEntry(meta: good, audioAt: nil)
        _ = await q.flush()
        let s = await q.snapshot()
        XCTAssertEqual(s.entries, 1, "reddedilen kayıt kuyrukta kalır")
        let badAudio = await q.localAudioURL(for: bad.id)
        XCTAssertNotNil(badAudio, "reddedilen kaydın sesi silinmez")
        let posted = await api.postedEntryIds
        XCTAssertEqual(posted, [good.id])
        let pending = await q.unsentAsEntries()
        XCTAssertEqual(pending.first?.status, .queued)
        XCTAssertNotNil(pending.first?.error)
    }

    // H2: kalıcı olarak reddedilen nokta/parça atılır, geri kalanı ve kayıtlar gider.
    func testRejectedPointAndSegmentAreDroppedAndDoNotBlockEntries() async throws {
        let api = MockAPI()
        let q = UploadQueue(directory: dir) { api }
        let pts = (0..<7).map { LocationPoint(id: "p\($0)", ts: Date(), lat: 41, lon: 29, acc: 10, source: .significant) }
        await api.rejectPoint("p3")
        await q.enqueue(points: pts)
        let t0 = Date(timeIntervalSince1970: 2_000), t1 = Date(timeIntervalSince1970: 3_000)
        await q.enqueue(segments: [
            ActivitySegment(start: t0, end: t0.addingTimeInterval(60), type: .walking, confidence: .high),
            ActivitySegment(start: t1, end: t1.addingTimeInterval(60), type: .automotive, confidence: .high)])
        await api.rejectSegment(start: t1)
        let note = meta(.text)
        try await q.enqueueEntry(meta: note, audioAt: nil)

        let r = await q.flush()
        XCTAssertEqual(r.sentPoints, 6)
        XCTAssertEqual(r.droppedPoints, 1)
        XCTAssertEqual(r.sentSegments, 1)
        XCTAssertEqual(r.droppedSegments, 1)
        let posted = await api.postedEntryIds
        XCTAssertEqual(posted, [note.id], "kayıt adımı engellenmez")
        let s = await q.snapshot()
        XCTAssertEqual(s.points, 0, "kötü nokta kuyrukta sonsuza kadar kalmaz")
        XCTAssertEqual(s.segments, 0)
        XCTAssertNotNil(s.lastError, "atılan öğe görünür kalır")
        let log = await q.droppedLog()
        XCTAssertEqual(log.map(\.kind).sorted(), ["point", "segment"])
        XCTAssertEqual(log.first { $0.kind == "point" }?.id, "p3")
    }

    // H2: geçici sunucu hatasında hiçbir şey atılmaz (bugünkü davranış).
    func testTransientServerErrorDropsNothing() async throws {
        let api = MockAPI()
        await api.set(serverError: true)
        let q = UploadQueue(directory: dir) { api }
        await q.enqueue(points: (0..<3).map { LocationPoint(id: "t\($0)", ts: Date(), lat: 41, lon: 29, acc: 10, source: .significant) })
        let r = await q.flush()
        XCTAssertEqual(r.droppedPoints, 0)
        XCTAssertNotNil(r.error)
        let s = await q.snapshot()
        XCTAssertEqual(s.points, 3)
        let log = await q.droppedLog()
        XCTAssertTrue(log.isEmpty)
    }

    func testNoAPIMeansNoSend() async throws {
        let q = UploadQueue(directory: dir) { nil }
        try await q.enqueueEntry(meta: meta(.text), audioAt: nil)
        let r = await q.flush()
        XCTAssertEqual(r, FlushReport())
        let s = await q.snapshot()
        XCTAssertEqual(s.entries, 1)
    }
}

/// HTTP istemcisinin isteği sözleşmeye göre kurduğunu doğrular (ağsız).
final class HTTPAPITests: XCTestCase {
    final class Stub: URLProtocol {
        nonisolated(unsafe) static var last: URLRequest?
        nonisolated(unsafe) static var body: Data?
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Stub.last = request
            if let s = request.httpBodyStream {
                s.open(); var d = Data(); var buf = [UInt8](repeating: 0, count: 4096)
                while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; d.append(buf, count: n) }
                Stub.body = d
            } else { Stub.body = request.httpBody }
            let json = #"{"day": "2026-11-19", "entries": [], "timeline": [], "grid": [], "fields": {"ozet": null, "kisiler": [], "yerler": [], "etiketler": []}}"#
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(json.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [Stub.self]
        return URLSession(configuration: c)
    }

    func testDayRequestHasBearerAndV1Path() async throws {
        let api = HTTPAPI(base: URL(string: "http://127.0.0.1:8787/v1/")!, token: "t0k", session: session())
        let d = try await api.day("2026-11-19")
        XCTAssertEqual(d.day, "2026-11-19")
        XCTAssertEqual(Stub.last?.url?.absoluteString, "http://127.0.0.1:8787/v1/days/2026-11-19")
        XCTAssertEqual(Stub.last?.value(forHTTPHeaderField: "Authorization"), "Bearer t0k")
    }

    func testDaysQuery() async throws {
        let api = HTTPAPI(base: URL(string: "http://127.0.0.1:8787")!, token: "t", session: session())
        _ = try? await api.days(from: "2026-11-01", to: "2026-11-19")
        XCTAssertEqual(Stub.last?.url?.absoluteString, "http://127.0.0.1:8787/v1/days?from=2026-11-01&to=2026-11-19")
    }

    func testMultipartHasMetaAndAudio() {
        var m = Multipart()
        m.add(name: "meta", data: Data(#"{"id":"x"}"#.utf8), contentType: "application/json")
        m.add(name: "audio", filename: "x.m4a", data: Data([1, 2, 3]), contentType: "audio/m4a")
        let s = String(decoding: m.finish(), as: UTF8.self)
        XCTAssertTrue(s.contains(#"name="meta""#))
        XCTAssertTrue(s.contains(#"name="audio"; filename="x.m4a""#))
        XCTAssertTrue(s.contains("Content-Type: audio/m4a"))
        XCTAssertTrue(s.hasSuffix("--\(m.boundary)--\r\n"))
    }
}
