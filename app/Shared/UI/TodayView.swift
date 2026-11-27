import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - Bas-konuş

/// Dokunma tepkisi: basış, kaydın başlaması, bitişi ve iptal.
enum Haptics {
    static func press() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }
    static func start() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 1)
        #endif
    }
    static func stop() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
    static func cancel() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }
}

/// Bas-konuş yüzeyi: basılı tutunca kayıt başlar, bırakınca biter (Osman, 20 Kas 2026).
/// - Çok kısa dokunuş (yanlışlıkla) kaydı atar ve "Basılı tut" der.
/// - Kayıt başka yoldan başladıysa (Eylem Düğmesi / Siri) dokunup bırakmak bitirir.
/// - VoiceOver'da basılı tutma gerekmez: çift dokunuş başlatır, bir daha çift dokunuş bitirir.
struct HoldToRecord<Label: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Etiket basılı durumu alır; görsel tepkiyi kendisi çizer.
    @ViewBuilder var label: (_ pressed: Bool) -> Label
    /// Kayıt bu basışla başladığında (soruya sesli cevap: soru günlüğe girer).
    var onStart: (() -> Void)? = nil

    @GestureState private var down = false
    @State private var downAt: Date?
    /// Bu basış kaydı kendisi mi başlattı (kısa dokunuş yalnız o zaman iptal sayılır).
    @State private var startedHere = false
    static var minimumHold: TimeInterval { 0.35 }

    var body: some View {
        label(down)
            .scaleEffect(down && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: down)
            .contentShape(Rectangle())
            // GestureState: hareket sistemce kesilse de (izin kutusu, arama) kendiliğinden sıfırlanır.
            .gesture(DragGesture(minimumDistance: 0).updating($down) { _, state, _ in state = true })
            .onChange(of: down) { _, isDown in
                if isDown { pressBegan() } else { pressEnded() }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(model.recorder.isRecording ? "Kaydı bitir" : "Sesli kayıt")
            .accessibilityValue(model.recorder.isRecording ? DefterFormat.timer(model.recorder.elapsed) : "")
            .accessibilityHint(model.recorder.isRecording ? "" : "Basılı tut, konuş, bırak")
            .accessibilityAction { Task { await model.toggleRecording() } }
    }

    private func pressBegan() {
        downAt = Date()
        Haptics.press()
        guard !model.recorder.isRecording else { startedHere = false; return }
        startedHere = true
        Task {
            await model.toggleRecording()
            guard model.recorder.isRecording else { startedHere = false; return }
            Haptics.start()
            onStart?()
            // Kayıt açılırken (izin sorusu, oturum kurulumu) parmak kalkmışsa bekletme.
            if downAt == nil { await finish(short: true) }
        }
    }

    private func pressEnded() {
        let held = downAt.map { Date().timeIntervalSince($0) } ?? 0
        downAt = nil
        // Kayıt henüz açılmadıysa bitişi pressBegan'daki görev halleder.
        guard model.recorder.isRecording else { return }
        Task { await finish(short: startedHere && held < Self.minimumHold) }
    }

    private func finish(short: Bool) async {
        startedHere = false
        if short {
            model.cancelRecording()
            Haptics.cancel()
        } else {
            await model.toggleRecording()
            Haptics.stop()
        }
    }
}

/// Büyük kayıt düğmesi (A açılışı). Seviye göstergesi gerçek mikrofon seviyesidir, süs değil.
struct RecordButton: View {
    static let hint = "Basılı tut, konuş"
    @Environment(AppModel.self) private var model
    var size: CGFloat = Theme.recordSize
    var showsCaption = true

    var body: some View {
        let rec = model.recorder
        VStack(spacing: Theme.Space.m) {
            HoldToRecord { pressed in
                // Dinlenirken mürekkep, basılı ve kayıtta kızıl (TASARIM §4).
                let live = pressed || rec.isRecording
                Image(systemName: rec.isRecording ? "waveform" : "mic.fill")
                    .font(.system(size: size * 0.34, weight: .semibold))
                    .foregroundStyle(live ? Theme.onRecord : Theme.onInk)
                    .frame(width: size, height: size)
                    .background(Circle().fill(live ? Theme.record : Theme.ink))
                    // Basılıyken ve kayıtta halka: dokunuşun algılandığı görülür.
                    .background(Circle().fill(Theme.record.opacity(0.18))
                        .scaleEffect(live ? 1.18 + 0.12 * min(1, rec.level) : 1))
                    .contentShape(Circle())
            }

            if showsCaption {
                if rec.isRecording {
                    VStack(spacing: Theme.Space.s) {
                        Text(DefterFormat.timer(rec.elapsed))
                            .font(Theme.f(.title3).monospacedDigit().weight(.medium))
                            .foregroundStyle(Theme.ink)
                        LevelMeter(level: rec.level).frame(width: size)
                        Text("Bırakınca kaydedilir").font(Theme.meta).foregroundStyle(Theme.free)
                    }
                } else {
                    Text(Self.hint).font(Theme.meta).foregroundStyle(Theme.free)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Gerçek mikrofon seviyesi: ince yatay çubuk.
struct LevelMeter: View {
    var level: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.rule)
                Capsule().fill(Theme.record).frame(width: max(4, g.size.width * min(1, level)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// Sekme çubuğunun üstündeki alt çubuk: büyük "Konuş" (bas-konuş) + "Yaz".
/// Bugün (B) ve Sayfa (C) açılışları paylaşır.
struct RecordWriteBar: View {
    @Environment(AppModel.self) private var model
    var onWrite: () -> Void
    /// Klavye açıkken çubuk yazılan alanın üstüne binmesin (Osman, 20 Kas: günlük kutusu örtülüyordu).
    @State private var keyboardUp = false

    var body: some View {
        Group {
            if keyboardUp && !model.recorder.isRecording { Color.clear.frame(height: 0) } else { bar }
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        #endif
    }

    @ViewBuilder private var bar: some View {
        let rec = model.recorder
        let shape = RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
        HStack(spacing: Theme.Space.m) {
            HoldToRecord { pressed in
                // Birincil düğme: dinlenirken mürekkep, basılı ve kayıtta kızıl.
                let live = pressed || rec.isRecording
                Label(rec.isRecording ? "Bırak \(DefterFormat.timer(rec.elapsed))" : (pressed ? "Dinliyorum…" : "Konuş"),
                      systemImage: rec.isRecording ? "waveform" : "mic.fill")
                    .font(Theme.ui.weight(.semibold).monospacedDigit())
                    .foregroundStyle(live ? Theme.onRecord : Theme.onInk)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(live ? Theme.record : Theme.ink, in: shape)
                    .overlay(alignment: .bottom) {
                        if rec.isRecording { LevelMeterOnRecord(level: rec.level).padding(.horizontal, Theme.Space.l).padding(.bottom, 6) }
                    }
            }
            Button(action: onWrite) { Label("Yaz", systemImage: "square.and.pencil") }
                .buttonStyle(.blockSecondary)
                .disabled(rec.isRecording)
            // İkarus düğmesi: her sayfada bu yerde (Osman, 21 Kas).
            IkarusButton().disabled(rec.isRecording)
        }
        .padding(.horizontal, Theme.edge)
        .padding(.top, Theme.Space.l)
        .padding(.bottom, Theme.Space.s)
        // İçerik düğmelerin arkasında okunmasın: zemin tonuna yumuşak geçiş (sekme çubuğunun altına kadar).
        .background {
            LinearGradient(stops: [.init(color: Theme.barFade.opacity(0), location: 0),
                                   .init(color: Theme.barFade.opacity(0.94), location: 0.3),
                                   .init(color: Theme.barFade, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
    }
}

/// Kayıt düğmesinin içindeki seviye çizgisi (kırmızı zemin üstünde beyaz).
struct LevelMeterOnRecord: View {
    var level: Double
    var body: some View {
        GeometryReader { g in
            Capsule().fill(Theme.onRecord.opacity(0.9))
                .frame(width: max(4, g.size.width * min(1, level)), height: 3)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// Mac araç çubuğundaki kayıt düğmesi.
struct RecordToolbarButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let rec = model.recorder
        Button {
            Task { await model.toggleRecording() }
        } label: {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: rec.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                    .foregroundStyle(Theme.record)
                Text(rec.isRecording ? DefterFormat.timer(rec.elapsed) : "Kaydet")
                    .font(Theme.meta)
            }
        }
        .help(rec.isRecording ? "Kaydı bitir (⇧⌘R)" : "Sesli kayıt başlat (⇧⌘R)")
    }
}

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @State private var composing = false
    @State private var writing = false
    @State private var stayToEdit: Stay?
    /// Gösterilen gün (22 Kas, Osman: "Bugün sayfasında önceki güne geçebilme"); nil = bugün.
    @State private var shown: String?
    @State private var pickingDay = false
    var body: some View {
        let today = model.todayKey
        let key = min(shown ?? today, today)
        let isToday = key == today
        let dayBinding = Binding(get: { key }, set: { shown = $0 >= today ? nil : $0 })
        let title = isToday ? "Bugün" : (DefterFormat.relativeDay(key, today: today) ?? DefterFormat.dayTitle(key))
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionGap) {
                PageHeader(eyebrow: DefterFormat.dayTitle(key) + " " + DefterFormat.weekdayName(key)
                                + (key.prefix(4) != today.prefix(4) ? " " + key.prefix(4) : ""), title: title) {
                    // Tarihe dokununca takvim: istenen güne tek hamlede (22 Kas, Osman: "25 Nisan 2025'e gitmem imkansız").
                    Button { pickingDay = true } label: { Image(systemName: "calendar") }
                        .buttonStyle(.plain).headerIcon()
                        .accessibilityLabel("Gün seç")
                    HStack(spacing: Theme.Space.s) {
                        Button { dayBinding.wrappedValue = DayLogic.shift(key, by: -1) } label: { Image(systemName: "chevron.left") }
                            .buttonStyle(.plain).headerIcon()
                            .accessibilityLabel("Önceki gün")
                        Button { dayBinding.wrappedValue = DayLogic.shift(key, by: 1) } label: { Image(systemName: "chevron.right") }
                            .buttonStyle(.plain).headerIcon()
                            .disabled(isToday).opacity(isToday ? 0.4 : 1)
                            .accessibilityLabel("Sonraki gün")
                        #if os(macOS)
                        DayMenu(key: key).headerIcon()
                        #endif
                    }
                }

                #if os(iOS)
                // 22 Kas (Osman): Bugün = ince harita → günün devamı → Akış. Fotoğraflar ve film
                // önerileri Akış'ta yerinde; serbest metin Günlük sekmesinde, zaman şeridi kalktı.
                if let day = model.days[key], !day.stays.isEmpty || !day.moves.isEmpty {
                    NavigationLink(value: DayRoute(key: key)) { TodayMapCard(day: day) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Günün rotası")
                }
                // Sunucudan bağımsız: gün yüklenemese de dersler ve anımsatıcılar görünür.
                if isToday { AgendaSection() } else { PastAgendaSection(key: key) }
                content(key)
                if let day = model.days[key] { closing(day, isToday: isToday) }
                #else
                // Kayıtta izlenen film: sorar, Osman "Ekle" demeden yazmaz (v1.7).
                if isToday { ForEach(model.suggestions) { SuggestionCard(suggestion: $0, today: key) } }
                if let day = model.days[key], !day.grid.isEmpty { DayStrip(grid: day.grid).cardPadded() }
                if model.days[key] != nil { DayDocSection(key: key, editing: $writing) }
                content(key)
                #endif
            }
            .padding(.horizontal, Theme.edge)
            #if os(iOS)
            .padding(.bottom, Theme.Space.xl)
            #else
            .padding(.top, Theme.Space.l)
            .padding(.bottom, Theme.Space.xxl)
            #endif
            .readableWidth()
        }
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .daySwipe(dayBinding, today: today)
        .screenBackground()
        .pageBar(title)
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                DayMenu(key: key)
            }
        }
        // Alt çubuk: büyük "Konuş" + "Yaz" (Osman, 20 Kas). Sor kompozitörü açıkken gizli.
        // Geçmiş günde kayıt bugüne düşeceği için çubuk yerine "Bugüne dön" + İkarus.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !model.askComposerOpen {
                if isToday {
                    RecordWriteBar { composing = true }
                } else {
                    IkarusRow {
                        Button { withAnimation(.snappy) { shown = nil } } label: {
                            Label("Bugüne dön", systemImage: "arrow.uturn.forward")
                                .font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                                .padding(.horizontal, Theme.Space.l).frame(height: IkarusButton.size)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain).glassCapsule()
                    }
                }
            }
        }
        #endif
        .askContext(.day(key, title: isToday ? "Bugün" : DefterFormat.dayTitle(key)))
        .task(id: key) { if model.days[key] == nil { await model.load(key) } }
        .onChange(of: today) { shown = nil }
        .refreshable { await model.refreshAll() }
        .sheet(isPresented: $composing) { ComposeSheet(day: key) }
        .onChange(of: model.pendingWrite, initial: true) { _, v in
            if v { composing = true; model.pendingWrite = false }
        }
        .sheet(isPresented: $pickingDay) {
            DayPickerSheet(selected: key) { d in dayBinding.wrappedValue = min(d, today); pickingDay = false }
        }
        #if os(iOS)
        .navigationDestination(for: DayRoute.self) { r in
            TimelineScreen(pinned: r.key).askContext(.day(r.key, title: DefterFormat.dayTitle(r.key)))
        }
        #endif
        .sheet(item: $stayToEdit) { StaySheet(stay: $0, day: key) }
    }

    /// Satırın zaman aralığında çekilmiş (kayda bağlı olmayan) fotoğraflar.
    static func photos(_ list: [Photo], in r: FlowRow) -> [Photo] {
        list.filter { p in
            let t = p.takenAt ?? p.createdAt
            return t >= r.item.start && t < (r.item.end ?? .distantFuture)
        }
        .sorted { ($0.takenAt ?? $0.createdAt) < ($1.takenAt ?? $1.createdAt) }
    }

    #if os(iOS)
    /// Akış'ın sonu: günü kapatan tek soru (Osman seçti: sakin, tek) ve Günlük'e bağlantı.
    @ViewBuilder func closing(_ day: Day, isToday: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if isToday { PhonePrompts(day: day, writing: $writing, limit: 1) }
            Button {
                model.journalDay = day.day == model.todayKey ? nil : day.day
                model.tab = .journal
            } label: {
                Label("Günlük'te aç", systemImage: "book")
            }
            .buttonStyle(.inlineLink)
            .frame(minHeight: 44)
        }
    }
    #endif

    @ViewBuilder func content(_ key: String) -> some View {
        if let flow = model.flow(for: key) {
            let mesaj = model.days[key].map(MesajYerlesim.maddeler) ?? []
            if flow.rows.isEmpty && flow.loose.isEmpty && !mesaj.isEmpty {
                // Konum verisi olmayan gün: mesaj maddeleri saat sırasıyla (22 Kas).
                PageSection("Akış") {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        ForEach(mesaj) { MesajMaddeRow(madde: $0) }
                        if let day = model.days[key], !day.harcamalar.isEmpty { HarcamaOzeti(day: day) }
                    }
                    .cardPadded()
                }
            } else if flow.rows.isEmpty && flow.loose.isEmpty {
                NoticeView(title: "Gün yeni başlıyor",
                           message: "Konum geldikçe duraklar ve yolculuklar burada belirir.")
            } else {
                PageSection("Akış") {
                    let photos = model.days[key]?.photos ?? []
                    #if os(iOS)
                    let loose = photos.filter { $0.entryId == nil }
                    let placed = Set(flow.rows.flatMap { r in Self.photos(loose, in: r).map(\.id) })
                    let sugg = model.suggestions.filter { $0.day == key }
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        FlowList(flow: flow, day: key, onStay: { stayToEdit = $0 },
                                 entryView: { e in AnyView(VStack(alignment: .leading, spacing: Theme.Space.s) {
                                     EntryWithPhotos(entry: e, photos: photos)
                                     // Kayıttan doğan film önerisi o kaydın altında (Ö4).
                                     ForEach(sugg.filter { $0.entryId == e.id }) { SuggestionCard(suggestion: $0, today: key) }
                                 }) },
                                 rowExtra: { r in
                                     let shots = Self.photos(loose, in: r)
                                     let m = MesajYerlesim.satirda(mesaj, r, gun: key)
                                     let hc = model.days[key].map { HarcamaYerlesim.satirda($0, r) } ?? []
                                     return AnyView(VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                         // Mesajlardan günlük maddeleri o saatin durağında (22 Kas).
                                         ForEach(m) { MesajMaddeRow(madde: $0) }
                                         ForEach(hc) { HarcamaRow(h: $0) }
                                         if !shots.isEmpty { PhotoStrip(photos: shots, height: 84) }
                                         // Durakta çekilenler, telefonun kitaplığından (kopyalanmaz).
                                         if shots.isEmpty, case .stay(let s) = r.item { StayLibraryPhotos(stay: s) }
                                     })
                                 })
                        // Saati bir durağa düşmeyen ya da genel mesaj maddeleri.
                        let yerlesen = Set(flow.rows.flatMap { MesajYerlesim.satirda(mesaj, $0, gun: key).map(\.madde) })
                        let kalan = mesaj.filter { !yerlesen.contains($0.madde) }
                        if !kalan.isEmpty {
                            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                Text("Mesajlardan").font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                                ForEach(kalan) { MesajMaddeRow(madde: $0) }
                            }
                            .padding(.top, Theme.Space.s)
                        }
                        if let day = model.days[key], !day.harcamalar.isEmpty { HarcamaOzeti(day: day) }
                        // Saati bir durağa düşmeyen fotoğraflar ve kaydı Akış'ta olmayan öneriler sonda.
                        let rest = loose.filter { !placed.contains($0.id) }
                        if !rest.isEmpty { PhotoStrip(photos: rest, height: 84) }
                        let shown = Set(flow.rows.flatMap(\.entries).map(\.id) + flow.loose.map(\.id))
                        ForEach(sugg.filter { !shown.contains($0.entryId) }) { SuggestionCard(suggestion: $0, today: key) }
                    }
                    .cardPadded()
                    #else
                    FlowList(flow: flow, day: key, onStay: { stayToEdit = $0 },
                             entryView: photos.contains { $0.entryId != nil }
                                ? { AnyView(EntryWithPhotos(entry: $0, photos: photos)) } : nil).cardPadded()
                    #endif
                }
            }
        } else if let err = model.dayErrors[key] {
            NoticeView(title: "Gün yüklenemedi", message: err, isError: true, actionTitle: "Ayarlar") { model.showSettings = true }
            if !model.localEntries.isEmpty {
                FlowList(flow: DayFlow(rows: [], loose: model.localEntries.filter { $0.day == key }), day: key).cardPadded()
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, Theme.Space.xl)
        }
    }
}

/// "Filmlere ekleyeyim mi?" kartı: eser, kısa özet (durum · puan), kayıttan alıntı; Yoksay / Ekle.
struct SuggestionCard: View {
    @Environment(AppModel.self) private var model
    var suggestion: EserSuggestion
    var today: String
    @State private var busy = false

    var body: some View {
        let s = suggestion
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Label(s.question ?? "\(s.collectionLabel) listesine ekleyeyim mi?",
                      systemImage: s.collection == "kitaplar" ? "book" : "film")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary)
                Text(s.title).font(Theme.sectionTitle).foregroundStyle(Theme.ink)
                if let meta = metaLine { Text(meta).font(Theme.meta).foregroundStyle(Theme.inkSecondary) }
            }
            if let ex = s.excerpt, !ex.isEmpty {
                Text("“\(ex)”")
                    .font(Theme.ui)
                    .foregroundStyle(Theme.ink2)
                    .lineLimit(3)
            }
            HStack(spacing: Theme.Space.m) {
                Button("Yoksay") { run { await model.dismissSuggestion(s) } }
                    .buttonStyle(.blockSecondary)
                Button(s.isUpdate ? "Güncelle" : "Ekle") { run { await model.acceptSuggestion(s) } }
                    .buttonStyle(.block)
            }
            .disabled(busy)
        }
        .cardPadded()
        .accessibilityElement(children: .contain)
    }

    /// "İzlendi · Puan 4 · Dün" — kayıt bugünün değilse günü de söyler.
    private var metaLine: String? {
        let s = suggestion
        let when = s.day == today ? nil : (DefterFormat.relativeDay(s.day, today: today) ?? DefterFormat.dayTitle(s.day))
        let parts = [s.summary, when].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func run(_ op: @escaping () async -> Void) {
        busy = true
        Task { await op(); busy = false }
    }
}

struct ComposeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Fotoğrafın gideceği gün (Ö6, 22 Kas: fotoğraf ekleme Yaz'ın içinde).
    var day: String? = nil
    @State private var text = ""
    @State private var askingDiscard = false
    @FocusState private var focused: Bool

    var isDirty: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    func save() {
        let t = text
        dismiss()
        Task { await model.saveText(t) }
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .journalText()
                .focused($focused)
                .scrollContentBackground(.hidden)
                .padding(Theme.Space.m)
                .sheetBackground()
                .navigationTitle("Yazılı not")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Vazgeç") { if isDirty { askingDiscard = true } else { dismiss() } }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Kaydet") { save() }
                            .disabled(!isDirty)
                    }
                    #if os(iOS)
                    ToolbarItem(placement: .bottomBar) {
                        AddPhotosButton(day: day ?? model.todayKey, label: "Fotoğraf ekle", onPicked: { dismiss() })
                    }
                    #endif
                }
                .discardGuard(isDirty: isDirty, asking: $askingDiscard, onSave: { save() }, onDiscard: { dismiss() })
                .onAppear { focused = true }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 280)
        #endif
        .sheetChrome()
    }
}
