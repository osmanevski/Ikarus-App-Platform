import Foundation
import SwiftUI
import Observation
#if os(iOS)
import UIKit
import CoreLocation
#endif

public enum AppTab: String, CaseIterable, Identifiable, Hashable {
    /// `settings` artık sekme değil (beş sekme sınırı): Notlar'ın sağ üstündeki dişliden açılır.
    case capture, today, page, notes, timeline, journal, alerts, ask, settings
    public var id: String { rawValue }
    var title: String {
        switch self {
        case .capture: "Kayıt"
        case .today: "Bugün"
        case .page: "Sayfa"
        case .notes: "Notlar"
        case .timeline: "Takvim"
        case .journal: "Günlük"
        case .alerts: "Bildirimler"
        case .ask: "İkarus"
        case .settings: "Ayarlar"
        }
    }
    var symbol: String {
        switch self {
        case .capture: "mic"
        case .today: "sun.max"
        case .page: "text.book.closed"
        case .notes: "note.text"
        case .timeline: "calendar"
        case .journal: "book.closed"
        case .alerts: "bell"
        case .ask: "bubble.left.and.text.bubble.right"
        case .settings: "gearshape"
        }
    }
}

/// Notlar sekmesinin gezinme yolu.
public enum NotesRoute: Hashable {
    case collection(String, status: String?)
    case note(String)
    case day(String)
    /// v1.5: ders PDF'i görüntüleyici.
    case pdf(CoursePdf)
}

/// Üç akış seçeneği: aynı veri ve servisler, farklı açılış ekranı.
public enum FlowStyle: String, CaseIterable, Identifiable, Hashable, Sendable {
    /// A · Mikrofon önce: hızlı yakalama (yürürken, araba dururken).
    case capture = "A"
    /// B · Gün akışı önce: akşam "bugün ne oldu".
    case day = "B"
    /// C · Defter sayfası: günlük tutma.
    case page = "C"
    public var id: String { rawValue }
    var title: String {
        switch self {
        case .capture: "Mikrofon önce"
        case .day: "Gün akışı önce"
        case .page: "Defter sayfası"
        }
    }
    var subtitle: String {
        switch self {
        case .capture: "Aç, dokun, konuş."
        case .day: "Duraklar, yolculuklar, kayıtlar."
        case .page: "Bugünün sayfası, paragraf paragraf."
        }
    }
    var symbol: String {
        switch self {
        case .capture: "mic"
        case .day: "list.bullet.below.rectangle"
        case .page: "text.book.closed"
        }
    }
    var home: AppTab {
        switch self { case .capture: .capture; case .day: .today; case .page: .page }
    }
    /// 21 Kas (Osman): İkarus her sayfadaki düğmede; telefonun beşinci sekmesi Bildirimler.
    /// Mac'in kenar çubuğunda yer sınırı yok, İkarus sayfası da kalır.
    var tabs: [AppTab] {
        #if os(iOS)
        [home, .notes, .timeline, .journal, .alerts]
        #else
        [home, .notes, .timeline, .journal, .alerts, .ask]
        #endif
    }
}


/// Uygulamanın tek durumu. Ekranlar yalnız bunu okur; servisler buradan sürülür.
@MainActor
@Observable
public final class AppModel {
    // MARK: Ayarlar
    public var demoMode: Bool {
        didSet { UserDefaults.standard.set(demoMode, forKey: Keys.demo); modeChanged() }
    }
    public var serverURL: String {
        didSet {
            UserDefaults.standard.set(serverURL, forKey: Keys.server)
            #if os(iOS)
            Keychain.write(WidgetSnapshot.serverAccount, serverURL)
            WidgetLink.reload()
            #endif
        }
    }
    public private(set) var hasToken: Bool
    /// Seçilmemişse nil: ilk açılışta seçim ekranı.
    public var flow: FlowStyle? {
        didSet {
            UserDefaults.standard.set(flow?.rawValue, forKey: Keys.flow)
            if let f = flow, !f.tabs.contains(tab) { tab = f.home }
        }
    }
    /// Görünüm seçimleri (TASARIM §0): Sade/Cam · renk · açık/koyu · arka plan.
    public var look = Look() {
        didSet {
            let ud = UserDefaults.standard
            ud.set(look.stil.rawValue, forKey: Keys.stil)
            ud.set(look.renk.rawValue, forKey: Keys.renk)
            ud.set(look.arka?.rawValue ?? "yok", forKey: Keys.arka)
            if let k = look.koyu { ud.set(k ? "koyu" : "acik", forKey: Keys.ic) } else { ud.removeObject(forKey: Keys.ic) }
            LookStore.shared.look = look
        }
    }
    public var tabs: [AppTab] { (flow ?? .day).tabs }

    // MARK: Durum
    public var tab: AppTab = .today
    /// "Sesli not bırak" niyeti ya da `-record`: uygulama öne gelince kayıt başlar.
    public var pendingRecord = false
    public var journalPath: [String] = []
    /// Günlük sekmesinde takvimin altında açık gün (nil: bugün).
    public var journalDay: String? {
        // Çizelge ve Günlük aynı günü gösterir (Osman, 19 Kas).
        didSet { let k = journalDay ?? todayKey; if timelineDay != k { timelineDay = k } }
    }
    public var notesPath: [NotesRoute] = []
    /// Notlar'ın arama kutusu (`-notesQuery` ile ekran görüntüsü için doldurulabilir).
    public var notesQuery = ""
    public var showSettings = false
    /// Mac: Dosya > Yeni Yazılı Not (⇧⌘N).
    public var composeOpen = false
    /// Widget'ın "Yaz" düğmesi: Bugün ekranı yazma sayfasını açar (ikarus://yaz).
    public var pendingWrite = false
    public private(set) var home: HomeResponse?
    public private(set) var homeError: String?
    /// Koleksiyonların sütun sırası: not sayfasında alanları bu sırayla göstermek için.
    public var columnsByCollection: [String: [String]] = [:]
    /// Koleksiyon kaydı eklenince/düzenlenince artar; açık ekranlar yeniden yükler.
    public var collectionsVersion = 0
    public private(set) var journalDays: [JournalDay] = []
    public private(set) var journalError: String?
    public private(set) var journalLoading = false
    /// Yüklenen en eski günün bir öncesi: sonraki sayfa buradan geriye 60 gün.
    public private(set) var journalCursor: String?
    public private(set) var journalExhausted = false
    private var journalEmptyPages = 0
    public var askPath: [NotesRoute] = []
    // MARK: Sor (v1.2)
    /// İkarus sekmesi: bağlamsız, tüm vault.
    public let tabAsk = AskSession(usesContext: false)
    /// Her ekrandaki çubuk: açık ekran bağlam çipi olur.
    public let barAsk = AskSession(usesContext: true)
    /// Açık ekranın bağlamı (ekranlar `.askContext(...)` ile bildirir).
    public var screenContext: AskContextItem?
    public var askComposerOpen = false
    public var askSheetOpen = false
    public private(set) var askModels: [AskModelOption] = []
    public var askModel: String? {
        didSet { UserDefaults.standard.set(askModel, forKey: Keys.askModel) }
    }
    public var timelineDay: String {
        didSet {
            let j: String? = timelineDay == todayKey ? nil : timelineDay
            if journalDay != j { journalDay = j }
        }
    }
    public private(set) var days: [String: Day] = [:]
    public private(set) var dayErrors: [String: String] = [:]
    public private(set) var loadingDays: Set<String> = []
    public private(set) var summaries: [DaySummary] = []
    public private(set) var summariesError: String?
    public private(set) var places: [Place] = []
    public private(set) var localEntries: [Entry] = []
    /// Kayıtlardan çıkan eser önerileri ("Filmlere ekleyeyim mi?"); Bugün'de kart olur.
    public private(set) var suggestions: [EserSuggestion] = []
    /// Bildirimler sekmesi (21 Kas): açık kartlar + son 30 günün kapananları.
    public private(set) var bildirim = BildirimListe()
    public private(set) var bildirimYuklendi = false
    public private(set) var queueSnapshot = QueueSnapshot(points: 0, segments: 0, entries: 0, awaitingAudio: 0)
    public var banner: String?
    /// Bandın "Geri al" düğmesi (silme sonrası). Bant kapanınca düşer.
    public var bannerUndo: (@MainActor () async -> Void)?
    /// v1.8: gönderilmekte olan fotoğraf sayısı (gün başına) ve günlüğün özet sayıları.
    public var photoUploads: [String: Int] = [:]
    public internal(set) var insights: JournalInsights?
    /// v1.9 Yerler haritası: günü olan yerler ve haritadaki satırlar için bütün günlüğün özetleri.
    public internal(set) var placeMap: [PlaceDays]?
    public internal(set) var placeMapError: String?
    public internal(set) var journalIndex: [String: JournalDay] = [:]
    @ObservationIgnored var placeMapLoading = false
    /// Gün belgesi düzenleyicileri (gün başına bir tane; ekranlar arası paylaşılır).
    @ObservationIgnored var docEditors: [String: DocEditor] = [:]
    @ObservationIgnored let draftStore = DraftStore()
    public private(set) var healthText: String?

    // MARK: Servisler
    public let recorder = Recorder()
    public let player = AudioPlayer()
    public let queue: UploadQueue
    private let placeNamer = PlaceNamer()
    #if os(iOS)
    public private(set) var location: LocationService!
    /// Fotoğraf çekimlerinin saati ve konumu (Ayarlar'dan açılır; görüntü gönderilmez).
    public private(set) var photoLocations: PhotoLocations!
    let motion = MotionService()
    /// Günün kalan takvim etkinlikleri ve anımsatıcılar: cihazda okunur, sunucuya gitmez.
    let agenda = AgendaService()
    private var fixTask: Task<CLLocation?, Never>?
    #endif
    private var demoAPI: DemoAPI?
    private var timer: Timer?

    enum Keys {
        static let demo = "settings.demo"
        static let server = "settings.server"
        static let token = "token"
        static let flow = "ui.flow"
        static let stil = "ui.stil"
        static let renk = "ui.renk"
        static let arka = "ui.arka"
        static let ic = "ui.ic"
        /// Eski Açık/koyu ayarı (Klasik/Kâğıt dönemi); yalnız ilk açılışta `ui.ic`e taşınır.
        static let appearance = "ui.appearance"
        static let askModel = "ask.model"
    }

    public static let intentRecordKey = "intent.record"
    /// Niyetin (App Intent) ulaştığı canlı model.
    public static weak var current: AppModel?
    /// Tek model: uygulama arka planda (Siri kaydı) açıldığında da aynısı kullanılır.
    public static let shared = AppModel()
    /// Kayıt Siri'den arka planda başladı (Canlı Etkinlik açık): arka plana geçince kesilmez.
    public var backgroundRecording = false

    /// Varsayılan sunucu derleme ayarından gelir (Config/Yerel.xcconfig, izlenmez); boşsa Ayarlar'dan girilir.
    public static let defaultServer: String = {
        let s = (Bundle.main.object(forInfoDictionaryKey: "DefterServer") as? String ?? "").trimmingCharacters(in: .whitespaces)
        return s.hasPrefix("http") ? s : ""
    }()

    static func arg(_ name: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    public init() {
        let args = ProcessInfo.processInfo.arguments
        let ud = UserDefaults.standard
        // Deneme argümanları (-demo, -real, görünüm) yalnız bu açılış içindir, kayda yazılmaz:
        // geliştirme derlemesi kurulu uygulamayla aynı ayarları paylaşır (20 Kas: kurulu İkarus
        // demo kipte ve başka temada kalmıştı). Ayarlar'dan yapılan seçim yine kaydedilir.
        let demoArg: Bool? = args.contains("-demo") ? true : (args.contains("-real") ? false : nil)
        if let f = Self.arg("-flow"), FlowStyle(rawValue: f) != nil { ud.set(f, forKey: Keys.flow) }
        if args.contains("-chooser") { ud.removeObject(forKey: Keys.flow) }
        #if DEBUG
        // Yalnız geliştirme: simülatörde yerel sunucuya karşı entegrasyon denemesi.
        if let s = Self.arg("-server") { ud.set(s, forKey: Keys.server) }
        if let t = Self.arg("-token") { Keychain.write(Keys.token, t) }
        #endif
        demoMode = demoArg ?? ud.bool(forKey: Keys.demo)
        serverURL = ud.string(forKey: Keys.server) ?? Self.defaultServer
        hasToken = Keychain.read(Keys.token) != nil
        #if os(iOS)
        // Widget sunucuya kendi bağlanır: token ve adres paylaşılan anahtarlık grubunda.
        Keychain.share(Keys.token)
        Keychain.write(WidgetSnapshot.serverAccount, ud.string(forKey: Keys.server) ?? Self.defaultServer)
        #endif
        // 22 Kas (Osman): tek açılış, Bugün. Eski A/C seçimi ve ilk açılış seçici kalktı.
        flow = .day
        if ud.string(forKey: Keys.ic) == nil, let old = ud.string(forKey: Keys.appearance) {
            if old == "light" { ud.set("acik", forKey: Keys.ic) } else if old == "dark" { ud.set("koyu", forKey: Keys.ic) }
            ud.removeObject(forKey: Keys.appearance)
        }
        // Görünüm: başlatma argümanı (ekran görüntüsü, test) kayıtlı seçimi bu açılış için ezer.
        let arka: Arka?
        if let v = Self.arg("-arka"), v == "yok" || Arka(rawValue: v) != nil { arka = Arka(rawValue: v) }
        else { arka = ud.string(forKey: Keys.arka).flatMap(Arka.init(rawValue:)) }
        let ic: String?
        if let v = Self.arg("-ic") { ic = (v == "acik" || v == "koyu") ? v : nil } else { ic = ud.string(forKey: Keys.ic) }
        let lk = Look(stil: (Self.arg("-stil") ?? ud.string(forKey: Keys.stil)).flatMap(Stil.init(rawValue:)) ?? .sade,
                      renk: (Self.arg("-renk") ?? ud.string(forKey: Keys.renk)).flatMap(Renk.init(rawValue:)) ?? .kahve,
                      arka: arka,
                      koyu: ic.map { $0 == "koyu" })
        look = lk
        LookStore.shared.look = lk
        askModel = ud.string(forKey: Keys.askModel)
        timelineDay = DayLogic.dayKey(for: Date())

        queue = UploadQueue(directory: UploadQueue.defaultDirectory) { await QueueBridge.shared.api() }

        #if os(iOS)
        location = LocationService(sink: queue)
        location.onNewPoints = { [weak self] in Task { await self?.flush() } }
        photoLocations = PhotoLocations(sink: queue)
        photoLocations.onNewPoints = { [weak self] in Task { await self?.flush() } }
        #endif

        tab = (flow ?? .day).home
        if let t = Self.arg("-tab").flatMap(AppTab.init(rawValue:)) { tab = t }
        if tab == .settings { tab = .notes; showSettings = true }
        if let q = Self.arg("-notesQuery") { notesQuery = q }
        if let c = Self.arg("-openCollection") {
            notesPath = [.collection(c, status: Self.arg("-status"))]
        }
        if let d = Self.arg("-openDay") {
            journalDay = d.count == 10 ? d : DayLogic.shift(todayKey, by: Int(d) ?? 0)
        }
        if let d = Self.arg("-timelineDay") { timelineDay = d }
        if args.contains("-record") || ud.bool(forKey: Self.intentRecordKey) { pendingRecord = true }
        ud.removeObject(forKey: Self.intentRecordKey)
        AppModel.current = self
        #if os(iOS)
        ArkaKayit.bagla()
        #endif
        recorder.onInterrupted = { [weak self] rec in Task { await self?.recordingInterrupted(rec) } }
        #if os(iOS)
        // scenePhase .background her zaman gelmiyor (simülatörde kayıt arka planda sürdü);
        // UIKit bildirimi kesin.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.enteredBackground() }
        }
        #endif
        let askDemo = args.contains("-askDemo")
        Task { await self.start(askDemo: askDemo) }
    }

    public var todayKey: String { DayLogic.dayKey(for: Date()) }

    // MARK: API seçimi

    /// Gerçek kipte sunucu ayarı eksikse kalıcı uyarı metni; kayıtlar sessizce
    /// kuyrukta beklemesin diye (19 Kas: anahtarsız telefon hiçbir şey göndermedi).
    public var setupWarning: String? {
        guard !demoMode, httpAPI == nil else { return nil }
        let waiting = queueSnapshot.entries
        let what = hasToken ? "Sunucu adresi eksik" : "Sunucu anahtarı girilmemiş"
        return waiting > 0
            ? "\(what) · \(waiting) kayıt telefonda bekliyor"
            : "\(what) · kayıtlar gönderilemez"
    }

    /// Gerçek sunucu istemcisi; ayar eksikse nil.
    var httpAPI: HTTPAPI? {
        guard let url = URL(string: serverURL.trimmingCharacters(in: .whitespaces)), url.scheme != nil,
              let token = Keychain.read(Keys.token), !token.isEmpty else { return nil }
        return HTTPAPI(base: url, token: token)
    }

    var api: DefterAPI? {
        if demoMode {
            if demoAPI == nil, let d = try? DemoAPI(today: todayKey, samplePhotos: true) {
                demoAPI = d
                let today = todayKey
                // Demo: bugünün örnek fotoğrafları (uygulamanın arka plan görsellerinden).
                Task { @MainActor [weak self] in await DemoPhotos.seed(d, today: today); await self?.load(today) }
            }
            return demoAPI
        }
        return httpAPI
    }

    /// Kuyruğun kullandığı: demo kipte nil (demo kayıtları kuyruğa girmez).
    nonisolated func uploadAPI() async -> DefterAPI? {
        await MainActor.run { self.demoMode ? nil : self.httpAPI }
    }

    // MARK: Yaşam döngüsü

    private func start(askDemo: Bool) async {
        await QueueBridge.shared.attach(self)
        if askDemo, demoMode, let demo = api as? DemoAPI, let (q, a) = await demo.cannedExchange() {
            tabAsk.messages = [AskMessage(role: .osman, text: q), AskMessage(role: .ikarus, text: a.answer, sources: a.sources)]
        }
        await loadAskModels()
        await startPendingRecording()
        askPendingIntentQuestion()
        await refreshAll()
        if !demoMode { await restoreDrafts() }
        await openNoteFromArgs()
        await askFromArgs()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-selftest") { await DebugSelfTest.run(self) }
        #endif
        #if os(iOS)
        if !demoMode { location.startMonitoring() }
        #endif
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.periodic() }
        }
    }

    public func becameActive() async {
        #if os(iOS)
        await SessizBildirim.gonder()
        #endif
        await startPendingRecording()
        askPendingIntentQuestion()
        await collectMotion()
        #if os(iOS)
        if !demoMode { await photoLocations.scan() }
        #endif
        await flush()
        await refreshAll()
    }

    private func periodic() async {
        guard !demoMode else { return }
        await flush()
        await loadSuggestions()
        await runCommands()
        // Döküm bekleyen kayıt varsa bugünü tazele.
        let today = days[todayKey]
        if today?.entries.contains(where: { $0.status == .queued || $0.status == .transcribing }) ?? false {
            await load(todayKey)
        }
    }

    private func modeChanged() {
        days = [:]; dayErrors = [:]; summaries = []; places = []; suggestions = []; bildirim = BildirimListe(); bildirimYuklendi = false
        placeMap = nil; placeMapError = nil; journalIndex = [:]
        home = nil; homeError = nil; journalDays = []; askModels = []; journalCursor = nil; journalExhausted = false
        demoAPI = nil
        #if os(iOS)
        if demoMode { location.stopMonitoring() } else { location.startMonitoring() }
        #endif
        Task { await refreshAll() }
    }

    public func refreshAll() async {
        await refreshLocal()
        await load(todayKey)
        if timelineDay != todayKey { await load(timelineDay) }
        await loadHome()
        await refreshJournalHead()
        if askModels.isEmpty { await loadAskModels() }
        await loadSuggestions()
        await runCommands()
    }

    func refreshLocal() async {
        localEntries = demoMode ? [] : await queue.unsentAsEntries()
        queueSnapshot = await queue.snapshot()
    }

    // MARK: Veri

    func setDay(_ d: Day) { days[d.day] = d }

    public func load(_ key: String) async {
        guard let api else {
            dayErrors[key] = APIError.notConfigured.localizedDescription
            return
        }
        loadingDays.insert(key)
        defer { loadingDays.remove(key) }
        do {
            let d = try await api.day(key)
            days[key] = d
            docEditors[key]?.adopt(d.doc)
            dayErrors[key] = nil
            if !demoMode { Task { await nameUnnamedPlaces(key) } }
        } catch {
            dayErrors[key] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func loadSummaries() async {
        guard let api else { summariesError = APIError.notConfigured.localizedDescription; return }
        do {
            summaries = try await api.days(from: DayLogic.shift(todayKey, by: -120), to: todayKey)
            summariesError = nil
        } catch {
            summariesError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: Notlar (v1.1)

    public func loadHome() async {
        guard let api else { homeError = APIError.notConfigured.localizedDescription; return }
        do {
            home = try await api.home()
            homeError = nil
        } catch {
            homeError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// `-openNote <koleksiyon>`: o koleksiyonun ilk notunu aç (ekran görüntüsü için).
    private func openNoteFromArgs() async {
        if let mode = Self.arg("-openPdf") { await openPdfFromArgs(mode); return }
        guard let key = Self.arg("-openNote"), let api else { return }
        guard let c = try? await api.collection(key, q: nil, status: nil) else { return }
        let item = c.items.first { $0.hasBody } ?? c.items.first
        guard let item else { return }
        columnsByCollection[key] = c.columns
        tab = .notes
        notesPath = [.collection(key, status: nil), .note(item.ref)]
    }

    /// `-openPdf note|view`: PDF'li ilk ders sayfasını (ve `view` ise ilk PDF'ini) aç.
    private func openPdfFromArgs(_ mode: String) async {
        guard let api, let c = try? await api.collection("ders", q: nil, status: nil),
              let item = c.items.first(where: { ($0.pdfCount ?? 0) > 0 }) else { return }
        columnsByCollection["ders"] = c.columns
        tab = .notes
        var path: [NotesRoute] = [.collection("ders", status: nil), .note(item.ref)]
        if mode == "view", let pdf = try? await api.note(ref: item.ref).pdfs.first { path.append(.pdf(pdf)) }
        notesPath = path
    }

    // MARK: Günlük listesi (v1.1 `/v1/journal`, 60 günlük sayfalar)

    static let journalPage = 60

    /// İlk sayfayı (son 60 gün) tazeler; daha önce yüklenmiş eski sayfaları korur.
    public func refreshJournalHead() async {
        guard let api else { journalError = APIError.notConfigured.localizedDescription; return }
        let to = todayKey, from = DayLogic.shift(to, by: -(Self.journalPage - 1))
        do {
            let head = try await api.journal(from: from, to: to, q: nil)
            let older = journalDays.filter { $0.day < from }
            journalDays = (head + older).sorted { $0.day > $1.day }
            if journalCursor == nil { journalCursor = DayLogic.shift(from, by: -1) }
            journalError = nil
        } catch APIError.notFound {
            // v1 sunucusu: `/v1/journal` yok → yalnız Defter günleri.
            await loadSummaries()
            journalDays = summaries.map(JournalDay.init(summary:))
            journalExhausted = true
            journalError = summariesError
        } catch {
            journalError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Sonsuz kaydırma: imleçten geriye bir sayfa daha. Üst üste 12 boş sayfa (~2 yıl) → son.
    public func loadMoreJournal() async {
        guard !journalLoading, !journalExhausted, let api, let to = journalCursor else { return }
        journalLoading = true
        defer { journalLoading = false }
        let from = DayLogic.shift(to, by: -(Self.journalPage - 1))
        do {
            let page = try await api.journal(from: from, to: to, q: nil)
            let known = Set(journalDays.map(\.day))
            journalDays += page.filter { !known.contains($0.day) }.sorted { $0.day > $1.day }
            journalCursor = DayLogic.shift(from, by: -1)
            journalEmptyPages = page.isEmpty ? journalEmptyPages + 1 : 0
            if journalEmptyPages >= 12 { journalExhausted = true }
        } catch {
            journalError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Günün adsız yerlerine Apple Haritalar'dan ad; yazıldıysa gün yeniden yüklenir.
    func nameUnnamedPlaces(_ key: String) async {
        guard let api, let d = days[key] else { return }
        if await placeNamer.nameUnnamed(in: d, api: api) {
            if let fresh = try? await api.day(key) { days[key] = fresh }
        }
    }

    public func loadPlaces() async {
        guard let api else { return }
        places = (try? await api.places()) ?? places
    }

    public func flow(for key: String) -> DayFlow? {
        guard let d = days[key] else { return nil }
        return DayFlow.build(day: d, extra: localEntries.filter { $0.day == key })
    }

    // MARK: Kayıt

    /// Niyetten gelen kayıt isteği: akışın ana ekranına geç ve kaydı başlat.
    public func startPendingRecording() async {
        guard pendingRecord else { return }
        pendingRecord = false
        if flow == nil { flow = .capture }
        tab = (flow ?? .capture).home
        if !recorder.isRecording { await toggleRecording() }
    }

    /// "Şu an: Ev" — bugünün süren (ya da son) durağı.
    public var currentPlace: (name: String, since: Date, ongoing: Bool)? {
        guard let s = days[todayKey]?.stays.last else { return nil }
        return (s.place.name ?? "Adsız yer", s.start, s.end == nil)
    }

    /// Bugünün son kayıtları (yeniden eskiye).
    public func recentEntries(_ n: Int) -> [Entry] {
        let all = (days[todayKey]?.entries ?? []) + localEntries.filter { e in !(days[todayKey]?.entries.contains { $0.id == e.id } ?? false) }
        return Array(all.sorted { $0.createdAt > $1.createdAt }.prefix(n))
    }

    /// Kaydın bağlı olduğu yerin adı (Sayfa kenar notu, son kayıtlar).
    public func placeName(for e: Entry) -> String? {
        guard let d = days[e.day] else { return nil }
        for item in d.timeline {
            if item.entryIds.contains(e.id) || item.id == e.stayId {
                if case .stay(let s) = item { return s.place.name }
                if case .move(let m) = item { return DefterFormat.modeName(m.mode) }
            }
        }
        return d.stays.last(where: { $0.start <= e.createdAt && ($0.end.map { e.createdAt < $0 } ?? true) })?.place.name
    }

    /// Siri'den arka planda başlayan kayıt (ArkaKayit): toggleRecording'in başlangıç yarısı;
    /// kayıt Recorder'da zaten başladı, konum ve durum burada kurulur.
    func recordingStartedInBackground() {
        #if os(iOS)
        fixTask = demoMode ? nil : Task { await location.currentFix() }
        #endif
        setIdle(true)
    }

    public func toggleRecording() async {
        if recorder.isRecording {
            setIdle(false)
            #if os(iOS)
            if backgroundRecording { backgroundRecording = false; Task { await ArkaKayit.kapat() } }
            #endif
            guard let rec = recorder.stop() else { return }
            await handle(rec)
        } else {
            #if os(iOS)
            fixTask = demoMode ? nil : Task { await location.currentFix() }
            #endif
            if await recorder.start() { setIdle(true) }
            else { banner = recorder.lastError }
        }
    }

    /// Bas-konuşta yanlışlıkla kısa dokunuş: kaydı saklamadan atar.
    public func cancelRecording() {
        guard recorder.isRecording else { return }
        recorder.cancel()
        setIdle(false)
        banner = "Basılı tut, konuş; bırakınca kaydedilir."
    }

    /// Kayıt dışarıdan kesildi (arama, başka uygulama): o ana kadarki kısım kaydedilir.
    func recordingInterrupted(_ rec: Recording?) async {
        setIdle(false)
        #if os(iOS)
        ArkaKayit.tani("kesinti: \(rec.map { DefterFormat.timer($0.duration) } ?? "kayıt yok")")
        #endif
        #if os(iOS)
        if backgroundRecording { backgroundRecording = false; await ArkaKayit.kapat() }
        #endif
        guard let rec else { banner = "Kayıt kesildi."; return }
        banner = "Kayıt kesildi; \(DefterFormat.timer(rec.duration)) kaydedildi."
        await handle(rec)
    }

    /// Uygulama arka plana geçiyor: arka planda ses kipi yok, iOS kaydı keser.
    /// Kesilmeden önce o ana kadarkini kapatıp kuyruğa yazarız.
    /// Arka plana geçerken: süren ses kaydını bitirip saklar, bekleyen günlük yazılarını
    /// beklemeden gönderir (taslaklar zaten diskte; gönderim olmazsa açılışta tekrar denenir).
    public func enteredBackground() {
        let dirtyDocs = docEditors.values.contains { $0.isDirty }
        let stopRecording = recorder.isRecording && !backgroundRecording
        #if os(iOS)
        if recorder.isRecording || backgroundRecording { ArkaKayit.tani("arka plana geçti; kayıt \(recorder.isRecording), siri \(backgroundRecording)") }
        #endif
        guard stopRecording || dirtyDocs else { return }
        #if os(iOS)
        let task = UIApplication.shared.beginBackgroundTask(withName: "kayit-sakla")
        #endif
        var rec: Recording?
        if stopRecording {
            setIdle(false)
            rec = recorder.stop()
        }
        Task {
            if let rec {
                banner = "Uygulamadan çıkınca kayıt durdu; \(DefterFormat.timer(rec.duration)) kaydedildi."
                await handle(rec)
            }
            if dirtyDocs { await flushDocEditors() }
            #if os(iOS)
            UIApplication.shared.endBackgroundTask(task)
            #endif
        }
    }

    #if os(iOS)
    /// Konum (ve onunla birlikte hareket) iznini bağlamında ister; ret sonrası Ayarlar'ı açar.
    public func requestLocationAccess() {
        location.requestPermission()
        motion.requestAccess()
    }
    #endif

    private func setIdle(_ recording: Bool) {
        #if os(iOS)
        // Kayıt sürerken ekran kendiliğinden kilitlenmesin (kilit kaydı keser).
        UIApplication.shared.isIdleTimerDisabled = recording
        #endif
    }

    private func handle(_ rec: Recording) async {
        // Kayıt bırakıldığı an Akış'ta durağın altında görünür (Osman, 21 Kas): konum ve kuyruk
        // beklenmez; kuyruğa yazılınca aynı kimlikli kayıt bunun yerine geçer.
        if !demoMode {
            let key = DayLogic.dayKey(for: rec.startedAt)
            localEntries.append(Entry(id: rec.id, day: key, createdAt: rec.startedAt, kind: .voice,
                                      status: .queued, durationS: (rec.duration * 10).rounded() / 10,
                                      stayId: days[key]?.stays.last(where: { $0.end == nil })?.id))
        }
        var lat: Double?, lon: Double?, acc: Double?
        #if os(iOS)
        if let fix = await fixTask?.value {
            lat = fix.coordinate.latitude; lon = fix.coordinate.longitude; acc = fix.horizontalAccuracy
            location.recordPoint(fix)
        }
        fixTask = nil
        #endif
        let meta = EntryMeta(id: rec.id, createdAt: rec.startedAt, kind: .voice,
                             lat: lat, lon: lon, acc: acc, durationS: (rec.duration * 10).rounded() / 10)
        await submit(meta, audio: rec.url)
    }

    public func saveText(_ text: String) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var lat: Double?, lon: Double?, acc: Double?
        #if os(iOS)
        if !demoMode, let fix = await location.currentFix() {
            lat = fix.coordinate.latitude; lon = fix.coordinate.longitude; acc = fix.horizontalAccuracy
        }
        #endif
        await submit(EntryMeta(createdAt: Date(), kind: .text, text: t, lat: lat, lon: lon, acc: acc), audio: nil)
    }

    private func submit(_ meta: EntryMeta, audio: URL?) async {
        if demoMode, let demo = api as? DemoAPI {
            _ = try? await demo.postEntry(meta: meta, audio: audio)
            await load(todayKey)
            if meta.kind == .voice {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                await demo.completePending()
                await load(todayKey)
            }
            return
        }
        do {
            try await queue.enqueueEntry(meta: meta, audioAt: audio)
        } catch {
            banner = "Kayıt kuyruğa yazılamadı: \(error.localizedDescription)"
        }
        await refreshLocal()
        await flush()
        await load(todayKey)
    }

    // MARK: Gönderim

    public func flush() async {
        guard !demoMode else { return }
        let report = await queue.flush()
        // Önce gün tazelenir, sonra yerel kopya düşer: gönderilen kayıt Akış'tan bir an kaybolmasın.
        if report.sentEntries > 0 || report.deletedAudio > 0 { await load(todayKey) }
        await refreshLocal()
        #if os(iOS)
        // Yeni konum ya da kayıt sunucuya ulaştı: widget günün durağını yeniden çeksin.
        if report.sentPoints > 0 || report.sentSegments > 0 || report.sentEntries > 0 { WidgetLink.reload() }
        #endif
    }

    func collectMotion() async {
        #if os(iOS)
        guard !demoMode else { return }
        let segs = await motion.collect()
        guard !segs.isEmpty else { return }
        await queue.enqueue(segments: segs)
        motion.markCollected(segs)
        #endif
    }

    public func localAudio(for id: String) async -> URL? { await queue.localAudioURL(for: id) }

    public func playAudio(_ entry: Entry) async {
        guard let api else { return }
        let local = await queue.localAudioURL(for: entry.id)
        await player.toggle(id: entry.id, local: local, api: api)
        if let m = player.message { banner = m; player.message = nil }
    }

    // MARK: Düzeltme

    public func renamePlace(_ place: Place, to name: String, day: String) async {
        guard await mutate(day, { try await $0.renamePlace(id: place.id, name: name) }) else { return }
        if let old = place.name, old != name {
            banner = "Yer adı \"\(name)\" oldu"
            bannerUndo = { [weak self] in
                _ = await self?.mutate(day) { try await $0.renamePlace(id: place.id, name: old) }
            }
        }
    }

    public func fixStay(_ stay: Stay, placeId: String?, name: String?, day: String) async {
        guard await mutate(day, { try await $0.fixStay(id: stay.id, placeId: placeId, name: name) }) else { return }
        // Düzeltme kalıcıdır; yanlış dokunuş tek hamlede geri alınabilsin.
        let oldPlace = stay.place.id
        banner = "Durak düzeltildi"
        bannerUndo = { [weak self] in
            _ = await self?.mutate(day) { try await $0.fixStay(id: stay.id, placeId: oldPlace, name: nil) }
        }
    }

    /// Sohbeti sıfırlar; "Geri al" eski mesajları geri getirir.
    public func newConversation(_ session: AskSession) {
        let old = session.messages
        guard !old.isEmpty else { session.reset(); return }
        session.reset()
        banner = "Yeni sohbet"
        bannerUndo = { session.messages = old }
    }

    @discardableResult
    private func mutate(_ day: String, _ op: (DefterAPI) async throws -> Void) async -> Bool {
        guard let api else { banner = APIError.notConfigured.localizedDescription; return false }
        do {
            try await op(api)
            await load(day)
            if day != todayKey { await load(todayKey) }
            await loadPlaces()
            return true
        } catch {
            banner = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    // MARK: Bildirimler

    public func loadBildirimler() async {
        guard let api else { return }
        do { bildirim = try await api.bildirimler(); bildirimYuklendi = true }
        catch { if !bildirimYuklendi { banner = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
    }

    /// Kartın düğmesi: kart hemen "Çözüldü"ye iner; sunucu reddederse geri gelir.
    public func bildirimEylem(_ b: Bildirim, _ eylem: Bildirim.Eylem) async {
        guard let api else { return }
        let before = bildirim
        if let i = bildirim.acik.firstIndex(of: b) {
            var c = bildirim.acik.remove(at: i)
            c.durum = "cozuldu"; c.eylem = eylem.id; c.cozuldu = ISO8601DateFormatter().string(from: Date())
            bildirim.digerleri.insert(c, at: 0)
        }
        do { _ = try await api.bildirimEylem(anahtar: b.anahtar, eylem: eylem.id) }
        catch {
            bildirim = before
            banner = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: Kayıttaki açık komutlar (25 Kas)

    private var runningCommands = false

    /// "… hatırlatıcı ekle" dediğin kaydın işi: kart beklemeden yazılır (yalnız telefonda; Mac
    /// yazmaz, iki cihaz aynı işi iki kez yapmasın). İzin yoksa iş bekler, izin verilince yapılır.
    public func runCommands() async {
        #if os(iOS)
        guard !demoMode, !runningCommands, let api, let list = try? await api.commands(), !list.isEmpty else { return }
        runningCommands = true
        defer { runningCommands = false }
        for cmd in list where cmd.action.kind == .reminder || cmd.action.kind == .event {
            do {
                let res = try await IkarusActions.perform(cmd.action, model: self)
                try? await api.commandResult(id: cmd.id, done: true, message: res)
                let ne = cmd.action.kind == .reminder ? "Anımsatıcı" : "Takvim olayı"
                let ne_zaman = (cmd.action.due ?? cmd.action.start).map {
                    cmd.action.allDay == true
                        ? $0.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "tr_TR"))) + ", tüm gün"
                        : $0.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Locale(identifier: "tr_TR")))
                }
                banner = "\(ne) eklendi: \(cmd.action.title)" + (ne_zaman.map { " · \($0)" } ?? "")
            } catch IkarusActions.Failure.denied(let why) {
                banner = why            // iş bekler; izin verilince bir sonraki turda yapılır
                return
            } catch {
                let why = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                try? await api.commandResult(id: cmd.id, done: false, message: why)
                banner = "\(cmd.action.title) eklenemedi: \(why)"
            }
        }
        #endif
    }

    // MARK: Eser önerisi (v1.7)

    public func loadSuggestions() async {
        guard let api, let s = try? await api.suggestions() else { return }
        suggestions = s
    }

    /// "Ekle": yalnız Osman'ın onayıyla koleksiyona yazılır.
    public func acceptSuggestion(_ s: EserSuggestion) async {
        await resolveSuggestion(s) { try await $0.acceptSuggestion(id: s.id) }
    }

    /// "Yoksay": kalıcı; aynı kayıttan bu eser için bir daha sorulmaz.
    public func dismissSuggestion(_ s: EserSuggestion) async {
        await resolveSuggestion(s) { try await $0.dismissSuggestion(id: s.id) }
    }

    private func resolveSuggestion(_ s: EserSuggestion, _ op: (DefterAPI) async throws -> EserSuggestion) async {
        guard let api else { banner = APIError.notConfigured.localizedDescription; return }
        let before = suggestions
        suggestions.removeAll { $0.id == s.id }
        do {
            let r = try await op(api)
            if r.status == "accepted" {
                banner = r.result?.message ?? "\(s.title) \(s.collectionLabel) listesine eklendi"
                await loadHome()
            }
        } catch {
            suggestions = before
            banner = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: İkarus

    public func loadAskModels() async {
        guard let api, let r = try? await api.askModels() else { return }
        askModels = r.models
        if askModel == nil || !r.models.contains(where: { $0.id == askModel }) {
            askModel = r.default ?? r.models.first?.id
        }
    }

    public var askModelLabel: String {
        askModels.first { $0.id == askModel }?.label ?? askModels.first?.label ?? "İkarus"
    }

    /// Çubuğu açar; çipler açık ekranın bağlamından yeniden kurulur.
    public func openComposer() {
        // Yeni sohbette bağlam açık sayfadır; süren sohbet bağlamını korur.
        if barAsk.messages.isEmpty || barAsk.context.isEmpty { barAsk.context = screenContext.map { [$0] } ?? [] }
        #if os(iOS)
        // 21 Kas (Osman, Notion mobil: "ekranı tamamen kapatmadan"): yeni soru sayfanın üstünde yüzen
        // çubukla başlar, sayfa görünür kalır; pencere soru gidince açılır. Süren sohbet pencerede sürer.
        if barAsk.messages.isEmpty { askComposerOpen = true } else { askSheetOpen = true }
        #else
        askComposerOpen = true
        #endif
    }

    public func sendBar() {
        barAsk.send(barAsk.draft, api: api, model: askModel, day: todayKey)
        askComposerOpen = false
        askSheetOpen = true
    }

    /// Siri'de yetişmeyen soru (SiriIntents): açılışta İkarus çubuğunda sorulur.
    func askPendingIntentQuestion() {
        let ud = UserDefaults.standard
        guard let q = ud.string(forKey: SiriLink.bekleyenSoruKey), !q.isEmpty else { return }
        ud.removeObject(forKey: SiriLink.bekleyenSoruKey)
        tab = .today
        openComposer()
        barAsk.draft = q
        sendBar()
    }

    public func sendTab(_ text: String) {
        tabAsk.send(text, api: api, model: askModel, day: todayKey)
    }

    /// Kaynak çipine dokunma: ilgili not/gün ekranına git.
    public func open(_ s: AskSource, fromTab: Bool) async {
        var route: NotesRoute?
        switch s.kind {
        case .note: route = .note(s.ref)
        case .collection: route = .collection(s.collection ?? s.ref, status: nil)
        case .day, .entry: route = (await dayKey(for: s)).map { NotesRoute.day($0) }
        }
        guard let route else { return }
        if fromTab { askPath.append(route); return }
        askSheetOpen = false
        tab = .notes
        notesPath.append(route)
    }

    #if DEBUG
    /// `-askBar "soru"` (ve isteğe bağlı `-askOpen`): ekran görüntüsü için çubuk/cevap.
    private func askFromArgs() async {
        if ProcessInfo.processInfo.arguments.contains("-askOpen") {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            openComposer()
            if let d = Self.arg("-askDraft") { barAsk.draft = d }
        }
        if let q = Self.arg("-askBar") {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            openComposer()
            barAsk.draft = q
            sendBar()
        }
    }
    #else
    private func askFromArgs() async {}
    #endif

    /// Kaynak çipinin gideceği gün.
    public func dayKey(for source: AskSource) async -> String? {
        if let d = source.day { return d }
        switch source.kind {
        case .day: return source.ref.hasPrefix("gun:") ? String(source.ref.dropFirst(4)) : source.ref
        case .note, .collection: return nil
        case .entry:
            if let d = days.values.first(where: { $0.entries.contains { $0.id == source.ref } }) { return d.day }
            return try? await api?.entry(id: source.ref).day
        }
    }

    // MARK: Ayarlar

    public func setToken(_ token: String) {
        Keychain.write(Keys.token, token.trimmingCharacters(in: .whitespacesAndNewlines))
        hasToken = Keychain.read(Keys.token) != nil
        #if os(iOS)
        WidgetLink.reload()
        #endif
    }

    public func checkHealth() async {
        healthText = "Deneniyor…"
        guard let api = httpAPI else { healthText = APIError.notConfigured.localizedDescription; return }
        do {
            let h = try await api.health()
            healthText = h.ok ? "Bağlandı · sürüm \(h.version ?? "?") · motor \(h.engine ?? "?")" : "Sunucu sağlıksız"
        } catch {
            healthText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// Kuyruğun API sağlayıcısı ile model arasındaki köprü (kuyruk init'te modeli
/// yakalayamaz; model hazır olunca buraya bağlanır).
actor QueueBridge {
    static let shared = QueueBridge()
    private weak var model: AppModel?
    func attach(_ m: AppModel) { model = m }
    func api() async -> DefterAPI? { await model?.uploadAPI() }
}
