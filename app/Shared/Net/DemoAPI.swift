import Foundation
import CryptoKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

private final class BundleToken {}

/// Gömülü `demo.json`: API.md v1 biçiminde İstanbul'da bir gün ve iki önceki gün.
/// Tarihler `{D0}` (bugün), `{D-1}` (dün), `{D0+1}` (ertesi takvim günü, gece yarısı
/// sonrası) yer tutucularıyla yazılıdır; yüklerken gerçek gün anahtarına çevrilir.
public enum DemoData {
    public static var bundle: Bundle { Bundle(for: BundleToken.self) }

    public struct AskCanned: Decodable, Sendable {
        public var match: [String]
        public var question: String
        public var answer: String
        public var sources: [AskSource]
    }

    public struct File: Decodable, Sendable {
        public var days: [String: Day]
        public var daysList: DaysResponse
        public var places: [String: [Place]]
        public var ask: [AskCanned]
        public var askFallback: AskResponse
        enum CodingKeys: String, CodingKey {
            case days, places, ask
            case daysList = "days_list"
            case askFallback = "ask_fallback"
        }
    }

    public static func rawJSON(bundle: Bundle = DemoData.bundle) throws -> String {
        guard let url = bundle.url(forResource: "demo", withExtension: "json") else {
            throw APIError.decoding("demo.json paketlenmemiş")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// `{D-1}` → `2026-11-18` (bugün 19 Kasım ise). `{D-1+1}` → bir sonraki gün.
    public static func substitute(_ raw: String, today: String) -> String {
        let re = try! NSRegularExpression(pattern: #"\{D(-?\d+)(\+1)?\}"#)
        let ns = raw as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let n = Int(ns.substring(with: m.range(at: 1))) ?? 0
            let plus = m.range(at: 2).location != NSNotFound ? 1 : 0
            out += DayLogic.shift(today, by: n + plus)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    public static func load(today: String, bundle: Bundle = DemoData.bundle) throws -> File {
        let json = substitute(try rawJSON(bundle: bundle), today: today)
        return try DefterJSON.decoder.decode(File.self, from: Data(json.utf8))
    }
}

/// Sunucusuz çalışan sahte API. Okumalar gömülü günden gelir; düzeltmeler ve
/// yeni kayıtlar uygulama açık kaldıkça bellekte tutulur.
public actor DemoAPI: DefterAPI {
    private var file: DemoData.File
    private var extraEntries: [Entry] = []
    private let notes: DemoNotes
    // v1.3 demo: düzenlenen gün belgeleri, sürümleri, silinenler (bellekte).
    private var docs: [String: DayDoc] = [:]
    private var versions: [String: [DayDoc]] = [:]
    private var deletedDays: Set<String> = []
    private var deletedEntries: Set<String> = []
    // v1.8 demo: fotoğraflar bellekte (baytlarıyla), silinenler ayrı.
    private var photos: [String: (Photo, Data)] = [:]
    private var deletedPhotos: Set<String> = []
    // Defter sayfaları (demo, bellekte): ref → sayfa; sıra; silinenler (geri alma için).
    private var pages: [String: Note] = [:]
    private var pageOrder: [String] = []
    private var deletedPages: [String: Note] = [:]
    public let today: String

    public init(today: String = DayLogic.dayKey(for: Date()), samplePhotos: Bool = false) throws {
        self.today = today
        self.file = try DemoData.load(today: today)
        self.notes = try DemoNotes.load(today: today)
        seedPages()
        if samplePhotos { seedPhotos() }
    }

    /// Demo: bugünün ilk iki kaydına renkli örnek fotoğraflar (Akış'ta kayıt fotoğrafları görünsün).
    private func seedPhotos() {
        let entries = (file.days[today]?.entries ?? []).sorted { $0.createdAt < $1.createdAt }
        let tones: [(CGFloat, CGFloat, CGFloat)] = [(0.85, 0.55, 0.30), (0.30, 0.50, 0.75), (0.40, 0.65, 0.45)]
        for (n, (e, count)) in zip(entries.prefix(2), [2, 1]).enumerated() {
            for k in 0..<count {
                let t = tones[(n + k) % tones.count]
                guard let data = Self.sampleJPEG(t) else { continue }
                let id = "demo-foto-\(n)-\(k)"
                photos[id] = (Photo(id: id, day: today, entryId: e.id, width: 1200, height: 800,
                                    takenAt: e.createdAt, createdAt: e.createdAt), data)
            }
        }
    }

    static func sampleJPEG(_ c: (CGFloat, CGFloat, CGFloat)) -> Data? {
        let w = 600, h = 400
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                    colors: [CGColor(red: c.0, green: c.1, blue: c.2, alpha: 1),
                                             CGColor(red: c.0 * 0.45, green: c.1 * 0.45, blue: c.2 * 0.45, alpha: 1)] as CFArray,
                                    locations: [0, 1]) else { return nil }
        ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: w, y: h), options: [])
        guard let img = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    public func health() async throws -> Health { Health(ok: true, version: "demo", engine: "demo") }
    public func postLocations(_ points: [LocationPoint]) async throws -> LocationsResult {
        LocationsResult(accepted: points.count, duplicates: 0)
    }
    public func postActivities(_ segments: [ActivitySegment]) async throws -> ActivitiesResult {
        ActivitiesResult(accepted: segments.count)
    }

    public func postEntry(meta: EntryMeta, audio: URL?) async throws -> Entry {
        if let e = extraEntries.first(where: { $0.id == meta.id }) { return e }
        let key = DayLogic.dayKey(for: meta.createdAt)
        var e = Entry(id: meta.id, day: key, createdAt: meta.createdAt, kind: meta.kind, text: meta.text,
                      status: meta.kind == .voice ? .transcribing : .done, durationS: meta.durationS,
                      audio: meta.kind == .voice ? EntryAudio(state: .local, driveId: nil) : nil,
                      location: meta.lat.flatMap { la in meta.lon.map { GeoPoint(lat: la, lon: $0, acc: meta.acc) } })
        if meta.kind == .voice {
            // Demo: döküm sunucuda çıkar; kısa bir süre "dökülüyor" görünsün.
            e.transcript = nil
        }
        extraEntries.append(e)
        if let audio { try? FileManager.default.removeItem(at: audio) }
        return e
    }

    /// Demo kayıtların dökümünü "tamamlar" (ekranda durum akışını göstermek için).
    public func completePending() {
        for i in extraEntries.indices where extraEntries[i].status == .transcribing {
            extraEntries[i].status = .done
            extraEntries[i].transcriptKind = "whisper"
            extraEntries[i].transcript = "(Demo kip: bu kaydın sesi bu cihazda kaldı; gerçek döküm sunucudaki Whisper'dan gelir.)"
        }
    }

    public func entry(id: String) async throws -> Entry {
        if let e = allEntries().first(where: { $0.id == id }) { return e }
        throw APIError.notFound
    }

    public func downloadAudio(id: String) async throws -> URL {
        throw APIError.http(status: 404, code: "demo", message: "Demo kipte asıl ses yok; ses gerçek sunucuda Drive'dan gelir.")
    }

    public func patchEntry(id: String, text: String?, transcript: String?) async throws -> Entry {
        for (k, var d) in file.days {
            if let i = d.entries.firstIndex(where: { $0.id == id }) {
                if let text { d.entries[i].text = text }
                if let transcript { d.entries[i].transcript = transcript; d.entries[i].transcriptKind = "whisper+duzeltildi" }
                file.days[k] = d
                return d.entries[i]
            }
        }
        throw APIError.notFound
    }

    private func allEntries() -> [Entry] { file.days.values.flatMap(\.entries) + extraEntries }

    public func day(_ key: String) async throws -> Day {
        var d = file.days[key] ?? Day(day: key, grid: [])
        d.entries += extraEntries.filter { $0.day == key }
        if let j = notes.journal[key] {
            d.journal = j.1
            // Sözleşme: fields boşsa journal'daki alanlarla doldurulur.
            if d.fields.ozet == nil { d.fields.ozet = j.0.ozet }
            if d.fields.kisiler.isEmpty { d.fields.kisiler = j.0.kisiler }
            if d.fields.yerler.isEmpty { d.fields.yerler = j.0.yerler }
            if d.fields.etiketler.isEmpty { d.fields.etiketler = j.0.etiketler }
        }
        if deletedDays.contains(key) { d.journal = []; d.doc = nil }
        else { d.doc = docs[key] ?? baseDoc(key, d.journal) }
        d.entries.removeAll { deletedEntries.contains($0.id) }
        d.photos = photos.values.map(\.0).filter { $0.day == key && !deletedPhotos.contains($0.id) }
            .sorted { ($0.takenAt ?? $0.createdAt, $0.id) < ($1.takenAt ?? $1.createdAt, $1.id) }
        return d
    }

    private func baseDoc(_ key: String, _ blocks: [JournalBlock]) -> DayDoc? {
        guard !blocks.isEmpty else { return nil }
        let body = blocks.map(\.bodyMd).filter { !$0.isEmpty }.joined(separator: "\n\n## Mesajlardan\n\n")
        return DayDoc(day: key, bodyMd: body, ozet: blocks.first?.ozet ?? "", origin: "notion", version: 1, edited: false)
    }

    public func putDoc(day: String, body: String, baseVersion: Int?) async throws -> DayDoc {
        let cur = deletedDays.contains(day) ? nil : (try await self.day(day)).doc
        if let cur, let baseVersion, baseVersion != cur.version {
            throw APIError.http(status: 409, code: "version_conflict", message: "gün başka yerde değişti")
        }
        if let cur { versions[day, default: []].append(cur) }
        var n = cur ?? DayDoc(day: day, bodyMd: "", version: 0)
        n.bodyMd = body; n.version += 1; n.edited = true
        docs[day] = n; deletedDays.remove(day)
        return n
    }

    public func deleteDay(_ day: String) async throws {
        if let cur = (try await self.day(day)).doc { versions[day, default: []].append(cur) }
        deletedDays.insert(day)
        for e in allEntries() where e.day == day { deletedEntries.insert(e.id) }
    }

    public func restoreDay(_ day: String, version: Int?) async throws -> DayDoc {
        guard let v = versions[day]?.last(where: { version == nil || $0.version == version }) else { throw APIError.notFound }
        deletedDays.remove(day)
        for e in allEntries() where e.day == day { deletedEntries.remove(e.id) }
        let cur = docs[day]
        var n = v; n.version = (cur?.version ?? v.version) + 1
        docs[day] = n
        return n
    }

    public func docVersions(_ day: String) async throws -> [DocVersion] {
        (versions[day] ?? []).reversed().map {
            DocVersion(version: $0.version, savedAt: "", reason: "duzenleme", preview: String($0.bodyMd.prefix(200)), length: $0.bodyMd.count)
        }
    }

    // MARK: v1.8 — fotoğraflar, özet sayılar

    public func uploadPhoto(meta: PhotoMeta, data: Data, thumb: Data?) async throws -> Photo {
        if let p = photos[meta.id] { return p.0 }
        var day = meta.day
        if let eid = meta.entryId {
            guard let e = allEntries().first(where: { $0.id == eid && !deletedEntries.contains($0.id) }) else { throw APIError.notFound }
            day = e.day
        }
        let p = Photo(id: meta.id, day: day, entryId: meta.entryId, width: meta.width, height: meta.height,
                      takenAt: meta.takenAt, createdAt: Date())
        photos[meta.id] = (p, data)
        return p
    }

    public func photoData(id: String, small: Bool) async throws -> Data {
        guard let p = photos[id], !deletedPhotos.contains(id) else { throw APIError.notFound }
        return p.1
    }

    public func deletePhoto(id: String) async throws {
        guard photos[id] != nil, !deletedPhotos.contains(id) else { throw APIError.notFound }
        deletedPhotos.insert(id)
    }

    public func restorePhoto(id: String) async throws {
        guard photos[id] != nil else { throw APIError.notFound }
        deletedPhotos.remove(id)
    }

    // MARK: Bildirimler (örnek: Hermes'in gerçek bildirim türlerinden)

    private var demoBildirim: [Bildirim] = DemoAPI.ornekBildirimler()

    public func bildirimler() async throws -> BildirimListe {
        BildirimListe(acik: demoBildirim.filter { $0.durum == "acik" },
                      digerleri: demoBildirim.filter { $0.durum != "acik" })
    }

    public func bildirimEylem(anahtar: String, eylem: String) async throws -> Bildirim {
        guard let i = demoBildirim.firstIndex(where: { $0.anahtar == anahtar }) else { throw APIError.notFound }
        demoBildirim[i].durum = "cozuldu"; demoBildirim[i].eylem = eylem
        demoBildirim[i].cozuldu = ISO8601DateFormatter().string(from: Date())
        return demoBildirim[i]
    }

    static func ornekBildirimler() -> [Bildirim] {
        let f = ISO8601DateFormatter()
        func t(_ h: Double) -> String { f.string(from: Date().addingTimeInterval(-h * 3600)) }
        func b(_ k: String, _ kaynak: String, _ tur: String, _ durum: String, _ sev: String, _ baslik: String,
               yap: String? = nil, metin: String? = nil, ey: [(String, String)] = [], ilk: Double, son: Double,
               sayac: Int = 1, coz: Double? = nil) -> Bildirim {
            Bildirim(anahtar: k, kaynak: kaynak, tur: tur, durum: durum, seviye: sev, baslik: baslik, yapilacak: yap,
                     metin: metin, baglanti: kaynak == "mail-uyari" ? "https://mail.google.com" : nil,
                     eylemler: ey.map { .init(id: $0.0, etiket: $0.1) }, ilk: t(ilk), son: t(son), sayac: sayac,
                     cozuldu: coz.map(t), eylem: nil)
        }
        return [
            b("saglik:swap", "saglik-kontrolu", "sistem", "acik", "uyari", "Swap %94 dolu",
              yap: "Belleği şişiren süreçlere bak", metin: "Eşik %80.", ilk: 6, son: 0.3, sayac: 4),
            b("mail-uyari:23", "mail-uyari", "yapilacak", "acik", "uyari", "GitHub'da iki adımlı doğrulama açıldı",
              yap: "Kurtarma kodlarını indirip güvenli bir yere kaydet", ey: [("tamam", "Tamam")], ilk: 75, son: 2, sayac: 8),
            b("mail-uyari:22", "mail-uyari", "yapilacak", "acik", "bilgi", "Örnek kanal üyeliği yenilendi · ₺10,00",
              yap: "Hâlâ kullanıyor musun?", ey: [("tamam", "İptal ettim"), ("kullaniyorum", "Kullanıyorum")], ilk: 99, son: 2, sayac: 9),
            b("yedek:mac-masaustu", "yedek-bekcisi", "sistem", "acik", "hata", "Mac masaüstü yedeği hata verdi",
              yap: "Yedek kaydına bak", ilk: 20, son: 1, sayac: 3),
            b("ozet:aksam:bugun", "aksam-ozeti", "ozet", "bilgi", "bilgi", "Akşam özeti",
              metin: "Acil madde yok.\n\nDaha sonrası için: örnek abonelik yenilemesi alındı (₺99,99). Dersler yarın 10:00'da başlıyor.",
              ilk: 1.5, son: 1.5),
            b("ozet:hafta:15", "haftalik-degerlendirme", "ozet", "bilgi", "bilgi", "Haftalık değerlendirme · 8–15 Kasım",
              metin: "İlerleyenler: örnek masaüstü uygulaması, dönem ödevi.\nTakılanlar: film gözlemcisinde 2 kayıt hata durumunda.",
              ilk: 150, son: 150),
            b("ilan:tarama", "ilan-tarama", "tarama", "bilgi", "bilgi", "yeni ilan yok", ilk: 400, son: 12, sayac: 19),
            b("film:shutter-island:netflix", "film-platform", "tarama", "bilgi", "bilgi", "Shutter Island Netflix'e geldi",
              ilk: 30, son: 30),
            b("durum:hermes-view-drift", "durum-raporu", "sistem", "cozuldu", "uyari", "Hermes görünümü kaydı",
              ilk: 9, son: 3, sayac: 2, coz: 3),
            b("yedek:sunucu-restic", "sunucu-restic-yedek", "sistem", "cozuldu", "hata", "Sunucu yedeği başarısız",
              ilk: 150, son: 126, coz: 126),
        ]
    }

    public func insights() async throws -> JournalInsights {
        var bodies: [String: String] = [:]
        for k in notes.journal.keys { if let doc = try await day(k).doc, !doc.bodyMd.isEmpty { bodies[k] = doc.bodyMd } }
        for (k, v) in docs where !v.bodyMd.isEmpty { bodies[k] = v.bodyMd }
        for k in deletedDays { bodies[k] = nil }
        let written = Set(bodies.keys)
        let st = InsightsLogic.streaks(written, today: today)
        let places = Set(file.days.values.flatMap { $0.stays.map(\.place.id) }).count
        return JournalInsights(daysWritten: written.count,
                               daysThisYear: written.filter { $0.hasPrefix(String(today.prefix(4))) }.count,
                               streakCurrent: st.current, streakLongest: st.longest,
                               words: bodies.values.reduce(0) { $0 + InsightsLogic.words($1) },
                               places: places,
                               entries: allEntries().filter { !deletedEntries.contains($0.id) }.count,
                               photos: photos.keys.filter { !deletedPhotos.contains($0) }.count,
                               firstDay: written.min(), todayWritten: written.contains(today))
    }

    public func deleteEntry(id: String) async throws { deletedEntries.insert(id) }
    public func restoreEntry(id: String) async throws { deletedEntries.remove(id) }

    public func days(from: String, to: String) async throws -> [DaySummary] {
        file.daysList.days.filter { $0.day >= from && $0.day <= to }.map { s in
            var s = s
            let extra = extraEntries.filter { $0.day == s.day }
            s.entryCount += extra.count
            s.voiceCount += extra.filter { $0.kind == .voice }.count
            return s
        }
    }

    public func places() async throws -> [Place] { file.places["places"] ?? [] }

    public func placeDays() async throws -> [PlaceDays] {
        var out: [String: PlaceDays] = [:]
        for (day, d) in file.days {
            for s in d.stays {
                out[s.place.id, default: PlaceDays(id: s.place.id, name: s.place.name, namedBy: s.place.namedBy,
                                                   lat: s.place.lat, lon: s.place.lon, days: [])].days.append(day)
            }
        }
        return out.values.map { p in var p = p; p.days = Array(Set(p.days)).sorted(by: >); return p }
            .sorted { ($0.days.first ?? "") > ($1.days.first ?? "") }
    }

    public func locationDays(from: String, to: String) async throws -> [String] {
        file.days.values.filter { !$0.timeline.isEmpty && $0.day >= from && $0.day <= to }.map(\.day).sorted()
    }

    public func renamePlace(id: String, name: String) async throws {
        func fix(_ p: inout Place) { if p.id == id { p.name = name; p.namedBy = "osman" } }
        for (k, var d) in file.days {
            d.timeline = d.timeline.map { item in
                guard case .stay(var s) = item else { return item }
                fix(&s.place); return .stay(s)
            }
            d.grid = d.grid.map { var g = $0; if g.placeId == id { g.label = name }; return g }
            file.days[k] = d
        }
        if var list = file.places["places"] {
            for i in list.indices { fix(&list[i]) }
            file.places["places"] = list
        }
    }

    public func fixStay(id: String, placeId: String?, name: String?) async throws {
        let known = file.places["places"] ?? []
        for (k, var d) in file.days {
            d.timeline = d.timeline.map { item in
                guard case .stay(var s) = item, s.id == id else { return item }
                if let placeId, let p = known.first(where: { $0.id == placeId }) {
                    s.place = p
                } else if let name {
                    s.place = Place(id: UUID().uuidString.lowercased(), name: name, namedBy: "osman",
                                    lat: s.place.lat, lon: s.place.lon)
                    file.places["places", default: []].append(s.place)
                }
                return .stay(s)
            }
            file.days[k] = d
        }
    }

    public func ask(question: String, day: String?) async throws -> AskResponse {
        try? await Task.sleep(nanoseconds: 600_000_000)
        let q = question.lowercased(with: Locale(identifier: "tr_TR"))
        // v1.8 eylem önerisi: gerçek motor gibi cevabın sonunda ```ikarus-eylem bloğu (uygulama ayrıştırır).
        if q.contains("davetiye") {
            // 21 Kas: fotoğraftaki davetiyeden etkinlik kartı (gerçek motor fotoğrafı okur).
            let block = #"{"kind":"event","title":"Ece & Mert Nikahı","start":"2026-12-06T19:30","location":"Örnek Düğün Salonu, Kadıköy / İstanbul"}"#
            return AskResponse(answer: "Davetiyeyi okudum: Ece & Mert'in nikahı, 6 Aralık Cumartesi 19.30, Örnek Düğün Salonu. Takvimine ekleyeyim mi?\n```ikarus-eylem\n\(block)\n```",
                               sources: [], engine: "demo")
        }
        if q.contains("düzelt") {
            // 22 Kas: var olan kaydı düzeltme kartı (gerçek sunucu ref'i ve eski değerleri kendisi bulur).
            let block = #"{"kind":"collection_edit","collection":"filmler","title":"Dehşet Bey","ref":"demo","changes":[{"key":"yil","label":"Yıl","from":"","to":"2025"},{"key":"yonetmen","label":"Yönetmen","from":"","to":"Mehmet Ada Öztekin"},{"key":"platformlar","label":"Platformlar","from":"","to":"Prime Video"}]}"#
            return AskResponse(answer: "Dehşet Bey'in yılı boştu; Prime Video'daki bilgiyle düzeltme kartını hazırladım. Uygula dersen kayıt güncellenir.\n```ikarus-eylem\n\(block)\n```",
                               sources: [], engine: "demo")
        }
        if q.contains("taslak") {
            let d = day ?? DayLogic.dayKey(for: Date())
            let body = "Sabah Moda'dan iskeleye yürüdüm, vapurda kitabı yine evde unuttuğumu fark ettim. Köşe Kahve'de Defter fikri netleşti: her şey tek bir yerde, kendi sunucumda. Öğlen Ali'ye konum kısmını anlattım. Akşam Moda sahilinde ışıklar suya vuruyordu; yarın erken kalkıp koşmak istiyorum."
            let block = #"{"kind":"journal_append","day":"\#(d)","title":"Günlüğe ek","body":"\#(body)"}"#
            return AskResponse(answer: "Kayıtlarından ve duraklarından kısa bir taslak çıkardım. Beğenirsen günlüğün sonuna ekleyeyim; önce düzeltebilirsin.\n```ikarus-eylem\n\(block)\n```",
                               sources: [], engine: "demo")
        }
        if let c = file.ask.first(where: { $0.match.contains { q.contains($0) } }) {
            return AskResponse(answer: c.answer, sources: c.sources, engine: "demo")
        }
        return file.askFallback
    }

    /// Ekran görüntüsü ve ilk açılış için hazır soru–cevap.
    public func cannedExchange() -> (String, AskResponse)? {
        file.ask.first.map { ($0.question, AskResponse(answer: $0.answer, sources: $0.sources, engine: "demo")) }
    }
}

// MARK: - v1.1 Notlarım (demo)


/// Gömülü `demo-notlar.json`: Notion aynasıyla aynı yapıda nötr örnekler.
/// `ref`, `subtitle`, `facets` ve sayılar sözleşme kuralıyla burada hesaplanır.
public struct DemoNotes: Sendable {
    struct RawItem: Decodable, Sendable {
        var title: String
        var fields: NoteFields?
        var parentPath: [String]?
        var bodyMd: String?
        var pdfs: [CoursePdf]?
        var emoji: String?
        var cover: String?
        enum CodingKeys: String, CodingKey { case title, fields, pdfs, emoji, cover; case parentPath = "parent_path"; case bodyMd = "body_md" }
    }
    struct RawCollection: Decodable, Sendable {
        var key: String, label: String, icon: String
        var emoji: String?, color: String?, cover: String?
        var kind: CollectionKind
        var columns: [String]?
        var intro: String?
        var items: [RawItem]
        /// Şema dosyasının demo karşılığı: seçenek renkleri ve adlı görünümler.
        var schema: [FieldSchema]?
        var views: [NamedView]?
    }
    struct RawJournal: Decodable, Sendable {
        var day: String
        var ozet: String?
        var kisiler: [String], yerler: [String], etiketler: [String]
        var blocks: [JournalBlock]
    }
    struct Raw: Decodable, Sendable {
        var mirrorExported: Date?
        var `continue`: [ContinueItem]
        var collections: [RawCollection]
        var journal: [RawJournal]
        var cover: String?
        enum CodingKeys: String, CodingKey { case `continue`, collections, journal, cover; case mirrorExported = "mirror_exported" }
    }

    public struct Collection: Sendable {
        public var card: CollectionCard
        public var response: CollectionResponse
        public var notes: [String: Note]
    }

    public var collections: [String: Collection] = [:]
    public var order: [String] = []
    public var continueItems: [ContinueItem] = []
    public var journal: [String: (JournalDay, [JournalBlock])] = [:]
    public var mirrorExported: Date?
    public var cover: String?

    /// Sözleşme: `<koleksiyon>:<sha1(başlık + konum yolu)[:12]>`.
    public static func ref(_ key: String, title: String, path: [String]) -> String {
        let digest = Insecure.SHA1.hash(data: Data((title + path.joined(separator: " › ")).utf8))
        return key + ":" + digest.map { String(format: "%02x", $0) }.joined().prefix(12)
    }

    public static func load(today: String, bundle: Bundle = DemoData.bundle) throws -> DemoNotes {
        guard let url = bundle.url(forResource: "demo-notlar", withExtension: "json") else {
            throw APIError.decoding("demo-notlar.json paketlenmemiş")
        }
        let json = DemoData.substitute(try String(contentsOf: url, encoding: .utf8), today: today)
        let raw = try DefterJSON.decoder.decode(Raw.self, from: Data(json.utf8))
        var out = DemoNotes()
        out.mirrorExported = raw.mirrorExported
        out.cover = raw.cover
        for c in raw.collections {
            var items: [NoteItem] = []
            var notes: [String: Note] = [:]
            let columns = c.columns ?? []
            for it in c.items {
                let path = it.parentPath ?? []
                let ref = ref(c.key, title: it.title, path: path)
                let fields = it.fields ?? NoteFields()
                let body = it.bodyMd ?? ""
                let subtitle: String?
                switch c.kind {
                case .table:
                    let parts = fields.ordered(by: columns, excluding: [columns.first ?? ""]).prefix(2).map(\.value)
                    subtitle = parts.isEmpty ? nil : parts.joined(separator: " · ")
                case .pages:
                    subtitle = path.count > 1 ? path.joined(separator: " › ") : (body.isEmpty ? nil : MarkdownBlocks.plain(body, limit: 80))
                }
                let emoji = it.emoji ?? NoteIcon.leading(it.title)
                items.append(NoteItem(ref: ref, title: it.title, fields: fields, subtitle: subtitle,
                                      snippet: nil, hasBody: !body.isEmpty, pdfCount: it.pdfs?.count, emoji: emoji))
                var note = Note(ref: ref, collection: c.key, title: it.title, parentPath: path,
                                fields: fields, bodyMd: body, source: "notion-aynasi")
                note.pdfs = it.pdfs ?? []
                note.emoji = emoji
                note.cover = it.cover
                notes[ref] = note
            }
            var facets: [String: [String]] = [:]
            if c.kind == .table, columns.contains("Durum") {
                var freq: [String: Int] = [:]
                var first: [String] = []
                for i in items { if let d = i.fields["Durum"] { if freq[d] == nil { first.append(d) }; freq[d, default: 0] += 1 } }
                facets["Durum"] = first.sorted { (freq[$0]!, -first.firstIndex(of: $0)!) > (freq[$1]!, -first.firstIndex(of: $1)!) }
            }
            out.collections[c.key] = Collection(
                card: CollectionCard(key: c.key, label: c.label, icon: c.icon, count: items.count,
                                     emoji: c.emoji, color: c.color, cover: c.cover),
                response: CollectionResponse(key: c.key, label: c.label, kind: c.kind, columns: columns,
                                             facets: facets, intro: c.intro, items: items,
                                             schema: c.schema ?? [],
                                             emoji: c.emoji, color: c.color, cover: c.cover),
                notes: notes)
            out.collections[c.key]?.response.views = c.views ?? []
            out.order.append(c.key)
        }
        out.continueItems = raw.continue.map { item in
            var item = item
            if item.ref == nil {
                item.ref = out.collections.values.flatMap(\.response.items).first { $0.title == item.title }?.ref
            }
            return item
        }
        for j in raw.journal {
            let sources = Array(NSOrderedSet(array: j.blocks.map(\.source))) as! [String]
            out.journal[j.day] = (JournalDay(day: j.day, ozet: j.ozet, kisiler: j.kisiler, yerler: j.yerler,
                                             etiketler: j.etiketler, sources: sources, entryCount: 0), j.blocks)
        }
        return out
    }
}

extension DemoAPI {
    public func home() async throws -> HomeResponse {
        let n = notes
        let todaySummary = file.daysList.days.first { $0.day == today }
        let extra = extraEntries.filter { $0.day == today }
        let card = { (k: String) in n.collections[k]?.card }
        return HomeResponse(
            today: HomeToday(day: today, entryCount: (todaySummary?.entryCount ?? 0) + extra.count,
                             firstLine: todaySummary?.firstLine ?? extra.first?.body,
                             hasJournal: n.journal[today] != nil),
            continue: n.continueItems,
            collections: ["kisisel", "kitaplar", "filmler", "siirler", "ders", "arastirmalar"].compactMap(card),
            links: ["yer-imleri"].compactMap(card),
            archive: ["arsiv"].compactMap(card) + [CollectionCard(key: "gunluk", label: "Günlükler", icon: "calendar",
                                                                   count: mergedJournal().count,
                                                                   emoji: "📅", color: "yellow")],
            mirrorExported: n.mirrorExported, cover: n.cover)
    }

    public func collection(_ key: String, q: String?, status: String?) async throws -> CollectionResponse {
        guard var r = notes.collections[key]?.response else { throw APIError.notFound }
        r = withPages(r)
        if let status, !status.isEmpty { r.items = r.items.filter { $0.fields["Durum"] == status } }
        if let q, !q.trimmingCharacters(in: .whitespaces).isEmpty {
            r.items = r.items.filter { i in
                TurkishText.contains(i.title, q) || i.fields.values.values.contains { TurkishText.contains($0, q) }
            }
        }
        return r
    }

    public func note(ref: String) async throws -> Note {
        let key = String(ref.split(separator: ":").first ?? "")
        let found = key == PageLinks.pagesKey ? pages[ref] : notes.collections[key]?.notes[ref]
        guard var n = found else { throw APIError.notFound }
        // Sunucuyla aynı çıktı: ham gövde, çözülmüş bağlantılar, özet, geri bağlantılar.
        let idx = linkIndex()
        n.bodyRaw = n.bodyMd
        n.bodyHash = PageLinks.bodyHash(n.bodyMd)
        n.bodyMd = idx.linked(n.bodyMd)
        n.backlinks = idx.backlinks[ref] ?? []
        if n.source == nil { n.source = "notion-aynasi" }
        return n
    }

    private func mergedJournal() -> [JournalDay] {
        var byDay: [String: JournalDay] = [:]
        for (k, v) in notes.journal { byDay[k] = v.0 }
        for s in file.daysList.days {
            var j = byDay[s.day] ?? JournalDay(day: s.day, ozet: s.firstLine, yerler: s.places)
            j.entryCount = s.entryCount + extraEntries.filter { $0.day == s.day }.count
            if !j.sources.contains("defter") { j.sources.append("defter") }
            byDay[s.day] = j
        }
        return byDay.values.sorted { $0.day > $1.day }
    }

    public func journal(from: String?, to: String?, q: String?) async throws -> [JournalDay] {
        let all = mergedJournal()
        if let q, !q.trimmingCharacters(in: .whitespaces).isEmpty {
            return Array(all.filter { j in
                TurkishText.contains(j.ozet ?? "", q) || (notes.journal[j.day]?.1 ?? []).contains { TurkishText.contains($0.bodyMd, q) }
            }.prefix(100))
        }
        let hi = to ?? today
        let lo = from ?? DayLogic.shift(hi, by: -59)
        return all.filter { $0.day >= lo && $0.day <= hi }
    }

    public func search(_ q: String) async throws -> [SearchResult] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        func snippet(_ text: String) -> String {
            let plain = MarkdownBlocks.plain(text, limit: 100_000)
            let folded = TurkishText.fold(plain)
            guard let r = folded.range(of: TurkishText.fold(q)) else { return String(plain.prefix(120)) }
            let start = folded.distance(from: folded.startIndex, to: r.lowerBound)
            let s = plain.index(plain.startIndex, offsetBy: max(0, start - 50))
            let e = plain.index(s, offsetBy: min(120, plain.distance(from: s, to: plain.endIndex)))
            return (s > plain.startIndex ? "…" : "") + plain[s..<e] + (e < plain.endIndex ? "…" : "")
        }
        var out: [SearchResult] = []
        for key in notes.order {
            guard let c = notes.collections[key] else { continue }
            for i in c.response.items {
                let n = c.notes[i.ref]
                let hay = ([i.title] + Array(i.fields.values.values) + [n?.bodyMd ?? ""])
                if hay.contains(where: { TurkishText.contains($0, q) }) {
                    let body = n?.bodyMd ?? ""
                    let snip = TurkishText.contains(body, q) ? snippet(body) : i.subtitle
                    out.append(SearchResult(kind: .note, ref: i.ref, title: i.title, snippet: snip,
                                            collection: key, day: nil))
                }
            }
        }
        for (day, v) in notes.journal.sorted(by: { $0.key > $1.key }) {
            if let b = v.1.first(where: { TurkishText.contains($0.bodyMd, q) }) {
                out.append(SearchResult(kind: .day, ref: "gun:\(day)", title: DefterFormat.dayTitleWithYear(day),
                                        snippet: snippet(b.bodyMd), collection: nil, day: day))
            }
        }
        for e in allEntries().sorted(by: { $0.createdAt > $1.createdAt }) {
            if let b = e.body, TurkishText.contains(b, q) {
                out.append(SearchResult(kind: .entry, ref: e.id, title: DefterFormat.dayTitleWithYear(e.day) + " · " + DefterFormat.clock(e.createdAt),
                                        snippet: snippet(b), collection: nil, day: e.day))
            }
        }
        return Array(out.prefix(50))
    }
}

// MARK: - v1.2 Bağlamlı Sor (demo)

extension DemoAPI {
    public func askModels() async throws -> AskModelsResponse {
        AskModelsResponse(models: [AskModelOption(id: "opus", label: "Opus 5.5"),
                                   AskModelOption(id: "sonnet", label: "Sonnet 5.5"),
                                   AskModelOption(id: "haiku", label: "Haiku 5.5")], default: "opus")
    }

    /// Bağlamsız istek eski hazır cevaplara düşer; bağlamlı istekte çiplerden kaynak üretilir.
    public func ask(_ req: AskRequest) async throws -> AskResponse {
        let ctx = req.context ?? []
        let lq = req.question.lowercased(with: Locale(identifier: "tr_TR"))
        if ctx.isEmpty || lq.contains("taslak") || lq.contains("davetiye") || lq.contains("düzelt") {
            var r = try await ask(question: req.question, day: req.day)
            r.model = req.model
            return r
        }
        try await Task.sleep(nanoseconds: 900_000_000)
        var sources: [AskSource] = []
        for c in ctx {
            switch c.kind {
            case .note:
                if let ref = c.ref, let n = try? await note(ref: ref) {
                    sources.append(AskSource(kind: .note, ref: ref, title: n.title, collection: n.collection))
                }
            case .collection:
                if let k = c.key, let card = notes.collections[k]?.card {
                    sources.append(AskSource(kind: .collection, ref: k, title: card.label, collection: k))
                }
            case .day:
                if let d = c.day { sources.append(AskSource(kind: .day, ref: "gun:\(d)", title: DefterFormat.dayTitle(d), day: d)) }
            case .home, .alerts: break
            }
        }
        // Sözleşme: soru sözcükleriyle arama da bağlama girer (en çok 8; demo 2).
        let words = req.question.split(separator: " ").map(String.init).filter { $0.count >= 4 }
        for w in words {
            for hit in (try? await search(w)) ?? [] where sources.count < ctx.count + 2 {
                let s = AskSource(kind: hit.kind == .note ? .note : hit.kind == .day ? .day : .entry,
                                  ref: hit.ref, title: hit.title, collection: hit.collection, day: hit.day)
                if !sources.contains(where: { $0.ref == s.ref }) { sources.append(s) }
            }
        }
        let names = sources.prefix(2).map { "**\($0.title)**" }.joined(separator: " ve ")
        let turn = req.history.filter { $0.role == .user }.count + 1
        let answer = """
        Örnek cevap (demo kip, \(turn). soru). \(names.isEmpty ? "Bağlamda" : names + " içinde") bu sorunun karşılığı burada yer alır.

        - Gerçek cevap sunucudaki motordan gelir.
        - Kaynaklar yalnız bağlama giren öğelerdir.
        """
        return AskResponse(answer: answer, sources: sources, engine: "demo", model: req.model)
    }
}


// MARK: - Defter sayfaları (demo)

extension DemoAPI {
    private func newPageRef() -> String {
        DemoNotes.ref(PageLinks.pagesKey, title: UUID().uuidString, path: [])
    }

    /// Demo açılışında bir sayfa: bağlantıları ve geri bağlantıları görünür olsun.
    fileprivate func seedPages() {
        let ref = newPageRef()
        var n = Note(ref: ref, collection: "kisisel", title: "Okuma planı",
                     bodyMd: "Bu ay [[Ulysses]] bitecek; her akşam **30 sayfa**, hafta sonu *serbest*.\n\n"
                        + "## Düzen\n\n- Sabah: [[Haftalık plan]] gözden geçir\n- Akşam: okuma, sonra kısa not\n\n"
                        + "### Bu hafta\n\n- [x] Ulysses 1–3. bölüm\n- [ ] Ulysses 4. bölüm\n- [ ] Notları `Okuma` etiketiyle topla\n\n"
                        + "> Yavaş oku, çok düşün.\n\n"
                        + "Bitince [[Kürk Mantolu Madonna]].", source: "sayfa")
        n.editable = true
        n.emoji = "📖"
        n.data = ["koleksiyon": .text("kisisel")]
        pages[ref] = n
        pageOrder.append(ref)
    }

    private func linkIndex() -> PageLinks.Index {
        var all: [(link: NoteLink, body: String)] = pageOrder.compactMap { pages[$0] }.map {
            (NoteLink(ref: $0.ref, title: $0.title, collection: $0.collection), $0.bodyMd)
        }
        for key in notes.order {
            guard let c = notes.collections[key] else { continue }
            for i in c.response.items {
                all.append((NoteLink(ref: i.ref, title: i.title, collection: key), c.notes[i.ref]?.bodyMd ?? ""))
            }
        }
        return PageLinks.Index(all)
    }

    private func replaced() -> Set<String> {
        Set(pages.values.compactMap { if case .text(let r)? = $0.data?["onceki"] { r } else { nil } })
    }

    private func withPages(_ r: CollectionResponse) -> CollectionResponse {
        guard PageLinks.pageCollections.contains(r.key) else { return r }
        var r = r
        r.pages = true
        let gone = replaced()
        let own = pageOrder.compactMap { pages[$0] }.filter { $0.collection == r.key }.map {
            NoteItem(ref: $0.ref, title: $0.title, subtitle: "Sayfa", hasBody: !$0.bodyMd.isEmpty, emoji: $0.emoji)
        }
        r.items = own + r.items.filter { !gone.contains($0.ref) }
        return r
    }

    private func page(_ ref: String) throws -> Note {
        guard let n = pages[ref] else { throw APIError.notFound }
        return n
    }

    public func createItem(_ key: String, _ edit: CollectionItemEdit) async throws -> Note {
        guard key == PageLinks.pagesKey else { throw APIError.notFound }
        guard case .text(let col)? = edit.data?["koleksiyon"], PageLinks.pageCollections.contains(col) else {
            throw APIError.http(status: 422, code: "invalid_field", message: "sayfanın koleksiyonu gerekli")
        }
        let title = (edit.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw APIError.http(status: 422, code: "title_required", message: "başlık gerekli") }
        let ref = newPageRef()
        var n = Note(ref: ref, collection: col, title: title, bodyMd: edit.bodyMd ?? "", source: "sayfa")
        n.editable = true
        n.data = edit.data
        pages[ref] = n
        pageOrder.insert(ref, at: 0)
        return try await note(ref: ref)
    }

    public func patchItem(_ key: String, ref: String, _ edit: CollectionItemEdit) async throws -> Note {
        guard key == PageLinks.pagesKey else { throw APIError.notFound }
        var n = try page(ref)
        if let base = edit.baseHash, edit.bodyMd != nil, base != PageLinks.bodyHash(n.bodyMd) {
            throw APIError.http(status: 409, code: "conflict", message: "sayfa bu arada değişti")
        }
        if let t = edit.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { n.title = t }
        if let b = edit.bodyMd { n.bodyMd = b }
        pages[ref] = n
        return try await note(ref: ref)
    }

    public func deleteItem(_ key: String, ref: String) async throws {
        guard key == PageLinks.pagesKey else { throw APIError.notFound }
        deletedPages[ref] = try page(ref)
        pages[ref] = nil
        pageOrder.removeAll { $0 == ref }
    }

    public func restoreItem(_ key: String, ref: String) async throws -> Note {
        guard key == PageLinks.pagesKey, let n = deletedPages.removeValue(forKey: ref) else { throw APIError.notFound }
        pages[ref] = n
        pageOrder.insert(ref, at: 0)
        return try await note(ref: ref)
    }

    /// Demo sınaması için: sayfanın gövdesini "başka yerden" değiştirir (çakışma).
    public func touchPageElsewhere(_ ref: String, body: String) {
        pages[ref]?.bodyMd = body
    }
}
