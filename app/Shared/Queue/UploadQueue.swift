import Foundation

/// Sunucuya henüz gitmemiş bir kayıt. Kimlik istemcide üretilir; aynı kimlikle
/// tekrar gönderim sunucuda idempotenttir, yani yarıda kalan yükleme güvenle
/// baştan denenir.
public struct PendingEntry: Codable, Hashable, Sendable {
    public var meta: EntryMeta
    /// Kuyruğun ses klasöründeki dosya adı (`<id>.m4a`); yazılı notta nil.
    public var audioFile: String?
    /// Sunucu kaydı kabul etti (202). Ses dosyası yine de durur: yalnız
    /// `audio.state == uploaded` görülünce silinir.
    public var accepted: Bool = false
    public var attempts: Int = 0
    public var lastError: String?
}

public struct QueueSnapshot: Equatable, Sendable {
    public var points: Int
    public var segments: Int
    /// Sunucuya hiç ulaşmamış kayıtlar.
    public var entries: Int
    /// Sunucuya ulaşmış, asıl sesi Drive'a yüklenene kadar telefonda tutulan kayıtlar.
    public var awaitingAudio: Int
    public var lastError: String?
    public var lastFlush: Date?
    public var total: Int { points + segments + entries }
}

/// Sunucunun kalıcı olarak reddettiği (4xx) ve kuyruktan atılan öğenin kaydı.
public struct DroppedItem: Codable, Hashable, Sendable {
    public var kind: String      // "point" | "segment"
    public var id: String
    public var error: String
    public var at: Date
}

public struct FlushReport: Equatable, Sendable {
    public var sentPoints = 0
    public var sentSegments = 0
    public var droppedPoints = 0
    public var droppedSegments = 0
    public var sentEntries = 0
    public var deletedAudio = 0
    public var error: String?
}

/// Çevrimdışı kalıcı gönderim kuyruğu. Durum tek bir JSON dosyasında, sesler
/// yanındaki `Audio/` klasöründe durur; uygulama kapanıp açılınca kaldığı yerden sürer.
public actor UploadQueue {
    struct State: Codable {
        var points: [LocationPoint] = []
        var segments: [ActivitySegment] = []
        var entries: [PendingEntry] = []
        var lastError: String?
        var lastFlush: Date?
        /// Atılan öğelerin son 50 kaydı (eski kuyruk dosyasında yok: isteğe bağlı).
        var dropped: [DroppedItem]?
    }

    public nonisolated let directory: URL
    public nonisolated let audioDirectory: URL
    private let stateURL: URL
    private let apiProvider: @Sendable () async -> DefterAPI?
    private var state = State()
    private var flushing = false

    public static let pointBatch = 500

    public init(directory: URL, api: @escaping @Sendable () async -> DefterAPI?) {
        self.directory = directory
        self.audioDirectory = directory.appendingPathComponent("Audio", isDirectory: true)
        self.stateURL = directory.appendingPathComponent("queue.json")
        self.apiProvider = api
        try? FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: stateURL),
           let s = try? DefterJSON.decoder.decode(State.self, from: data) {
            state = s
        }
    }

    /// Varsayılan konum: Application Support/Defter/Queue.
    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Defter/Queue", isDirectory: true)
    }

    private func persist() {
        do {
            let data = try DefterJSON.encoder.encode(state)
            try data.write(to: stateURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            state.lastError = "Kuyruk diske yazılamadı: \(error.localizedDescription)"
        }
    }

    // MARK: Ekleme

    public func enqueue(points: [LocationPoint]) {
        let known = Set(state.points.map(\.id))
        state.points += points.filter { !known.contains($0.id) }
        persist()
    }

    /// Aynı `start`+`type` sunucuda üzerine yazılır; kuyrukta da öyle.
    public func enqueue(segments: [ActivitySegment]) {
        for s in segments {
            if let i = state.segments.firstIndex(where: { $0.start == s.start && $0.type == s.type }) {
                state.segments[i] = s
            } else {
                state.segments.append(s)
            }
        }
        persist()
    }

    /// Kaydı kuyruğa alır. Ses dosyası kuyruğun klasörüne taşınır.
    @discardableResult
    public func enqueueEntry(meta: EntryMeta, audioAt source: URL?) throws -> PendingEntry {
        if let existing = state.entries.first(where: { $0.meta.id == meta.id }) { return existing }
        var fileName: String?
        if let source {
            let name = "\(meta.id).m4a"
            let dest = audioDirectory.appendingPathComponent(name)
            if source.standardizedFileURL != dest.standardizedFileURL {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: source, to: dest)
            }
            fileName = name
        }
        let p = PendingEntry(meta: meta, audioFile: fileName)
        state.entries.append(p)
        persist()
        return p
    }

    /// Henüz sunucuya ulaşmamış kaydı kuyruktan ve sesiyle birlikte atar.
    /// Sunucu kabul ettiyse dokunmaz (orada silinir). Atıldıysa true.
    @discardableResult
    public func discardUnsent(id: String) -> Bool {
        guard let i = index(of: id), !state.entries[i].accepted else { return false }
        if let f = state.entries[i].audioFile {
            try? FileManager.default.removeItem(at: audioDirectory.appendingPathComponent(f))
        }
        state.entries.remove(at: i)
        persist()
        return true
    }

    // MARK: Okuma

    public func snapshot() -> QueueSnapshot {
        QueueSnapshot(points: state.points.count, segments: state.segments.count,
                      entries: state.entries.filter { !$0.accepted }.count,
                      awaitingAudio: state.entries.filter { $0.accepted }.count,
                      lastError: state.lastError, lastFlush: state.lastFlush)
    }

    public func pendingEntries() -> [PendingEntry] { state.entries }

    public func localAudioURL(for id: String) -> URL? {
        guard let p = state.entries.first(where: { $0.meta.id == id }), let f = p.audioFile else { return nil }
        let u = audioDirectory.appendingPathComponent(f)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Henüz sunucuya ulaşmamış kayıtlar, ekranda gösterilmek için `Entry` biçiminde.
    public func unsentAsEntries() -> [Entry] {
        state.entries.filter { !$0.accepted }.map { p in
            let m = p.meta
            return Entry(id: m.id, day: DayLogic.dayKey(for: m.createdAt), createdAt: m.createdAt,
                         kind: m.kind, text: m.text, status: .queued, error: p.lastError,
                         durationS: m.durationS,
                         audio: m.kind == .voice ? EntryAudio(state: .local, driveId: nil) : nil,
                         location: m.lat.flatMap { lat in m.lon.map { GeoPoint(lat: lat, lon: $0, acc: m.acc) } })
        }
    }

    // MARK: Gönderim

    /// Kuyruğu sırayla boşaltır: noktalar → hareket → kayıtlar → ses onayı.
    /// Ağ hatasında durur ve her şeyi diskte bırakır.
    @discardableResult
    /// Grubu gönderir; kalıcı hatada ikiye bölüp yeniden dener, tek kalan kötü öğeyi
    /// hatasıyla döndürür. Geçici hata yukarı fırlar (tur durur, hiçbir şey atılmaz).
    static func sendIsolating<T: Sendable>(_ items: [T], _ send: ([T]) async throws -> Void) async throws
        -> (sent: [T], dropped: [(T, String)]) {
        guard !items.isEmpty else { return ([], []) }
        do {
            try await send(items)
            return (items, [])
        } catch let e as APIError where !e.isRetryable {
            if items.count == 1 { return ([], [(items[0], e.localizedDescription)]) }
            let mid = items.count / 2
            let a = try await sendIsolating(Array(items[..<mid]), send)
            let b = try await sendIsolating(Array(items[mid...]), send)
            return (a.sent + b.sent, a.dropped + b.dropped)
        }
    }

    private func logDrop(_ kind: String, _ id: String, _ error: String) {
        var log = state.dropped ?? []
        log.append(DroppedItem(kind: kind, id: id, error: error, at: Date()))
        state.dropped = Array(log.suffix(50))
    }

    /// Atılan öğelerin kaydı (en yenisi sonda).
    public func droppedLog() -> [DroppedItem] { state.dropped ?? [] }

    public func flush(now: Date = Date()) async -> FlushReport {
        var report = FlushReport()
        guard !flushing else { return report }
        guard let api = await apiProvider() else { return report }
        flushing = true
        defer { flushing = false }

        var dropNote: String?
        do {
            // 1. Konum noktaları, toplu. Sunucu bir grubu kalıcı olarak reddederse (4xx)
            //    grup bölünerek kötü nokta ayıklanır ve atılır; kuyruk tıkanmaz (H2).
            //    Geçici hata (ağ, 5xx) eskisi gibi turu durdurur, hiçbir şey atılmaz.
            while !state.points.isEmpty {
                let batch = Array(state.points.prefix(Self.pointBatch))
                let r = try await Self.sendIsolating(batch) { _ = try await api.postLocations($0) }
                let done = Set((r.sent + r.dropped.map(\.0)).map(\.id))
                state.points.removeAll { done.contains($0.id) }
                report.sentPoints += r.sent.count
                report.droppedPoints += r.dropped.count
                for (p, e) in r.dropped { logDrop("point", p.id, e) }
                persist()
            }
            // 2. Hareket segmentleri: aynı ayıklama.
            if !state.segments.isEmpty {
                let batch = state.segments
                let r = try await Self.sendIsolating(batch) { _ = try await api.postActivities($0) }
                let done = r.sent + r.dropped.map(\.0)
                state.segments.removeAll { s in done.contains { $0.start == s.start && $0.type == s.type && $0.end == s.end } }
                report.sentSegments += r.sent.count
                report.droppedSegments += r.dropped.count
                for (s, e) in r.dropped { logDrop("segment", "\(s.type.rawValue)@\(s.start.timeIntervalSince1970)", e) }
                persist()
            }
            if report.droppedPoints + report.droppedSegments > 0 {
                dropNote = "Sunucu reddettiği için atıldı: \(report.droppedPoints) konum noktası, \(report.droppedSegments) hareket parçası."
            }
            // 3. Kayıtlar.
            for id in state.entries.filter({ !$0.accepted }).map(\.meta.id) {
                guard let i = index(of: id) else { continue }
                let p = state.entries[i]
                let audioURL = p.audioFile.map { audioDirectory.appendingPathComponent($0) }
                if p.meta.kind == .voice, audioURL.map({ !FileManager.default.fileExists(atPath: $0.path) }) ?? true {
                    mark(id, error: "Ses dosyası telefonda bulunamadı.")
                    continue
                }
                do {
                    let entry = try await api.postEntry(meta: p.meta, audio: audioURL)
                    guard let j = index(of: id) else { continue }
                    state.entries[j].accepted = true
                    state.entries[j].lastError = nil
                    report.sentEntries += 1
                    if settle(id, with: entry) { report.deletedAudio += 1 }
                    persist()
                } catch let e as APIError where !e.isRetryable {
                    mark(id, error: e.localizedDescription)   // sıradakini dene
                }
            }
            // 4. Kabul edilmiş seslerin Drive onayı.
            for id in state.entries.filter({ $0.accepted }).map(\.meta.id) {
                do {
                    let entry = try await api.entry(id: id)
                    if settle(id, with: entry) { report.deletedAudio += 1 }
                } catch let e as APIError where !e.isRetryable {
                    mark(id, error: e.localizedDescription)
                }
            }
            state.lastError = dropNote
        } catch {
            let msg = (error as? APIError)?.localizedDescription ?? error.localizedDescription
            state.lastError = msg
            report.error = msg
        }
        state.lastFlush = now
        persist()
        return report
    }

    private func index(of id: String) -> Int? { state.entries.firstIndex { $0.meta.id == id } }

    private func mark(_ id: String, error: String) {
        guard let i = index(of: id) else { return }
        state.entries[i].attempts += 1
        state.entries[i].lastError = error
        persist()
    }

    /// Sunucunun cevabına göre kaydı kapatır. Yerel ses **yalnız**
    /// `audio.state == uploaded` iken silinir. Silindiyse true.
    private func settle(_ id: String, with entry: Entry) -> Bool {
        guard let i = index(of: id) else { return false }
        let p = state.entries[i]
        let done: Bool
        switch p.meta.kind {
        case .text: done = true
        case .voice: done = entry.audio?.state == .uploaded
        }
        guard done else { return false }
        var deleted = false
        if let f = p.audioFile {
            let u = audioDirectory.appendingPathComponent(f)
            if (try? FileManager.default.removeItem(at: u)) != nil { deleted = true }
        }
        state.entries.remove(at: i)
        persist()
        return deleted
    }
}
