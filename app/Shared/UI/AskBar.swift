import SwiftUI

// MARK: - Sor çubuğu (API.md v1.2, Notion'un sayfa içi AI çubuğu)

extension View {
    /// Açık ekranın bağlamını çubuğa bildirir (nil: bağlam çipi yok).
    func askContext(_ item: AskContextItem?) -> some View { modifier(AskContextReporter(item: item)) }

    /// Ekranın altına, sekme çubuğunun üstüne Sor hapını ve kompozitörünü yerleştirir.
    /// 21 Kas (Osman, Notion mobil): hap altta, açık sayfanın adını taşır; Bugün'de hap yerine
    /// Konuş/Yaz çubuğundaki ✦ düğmesi açar.
    func askBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { AskBarView(showsPill: true) }
    }

    /// Sistem cam malzemesi: iOS/macOS 26'da `glassEffect`, öncesinde `ultraThinMaterial`.
    @ViewBuilder func glassPanel(cornerRadius: CGFloat) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).stroke(Theme.rule, lineWidth: Theme.hairline))
        }
    }

    @ViewBuilder func glassCapsule() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self.background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Theme.rule, lineWidth: Theme.hairline))
        }
    }
}

struct AskContextReporter: ViewModifier {
    @Environment(AppModel.self) private var model
    var item: AskContextItem?
    func body(content: Content) -> some View {
        content
            .onAppear { model.screenContext = item }
            .onChange(of: item) { _, new in model.screenContext = new }
    }
}

/// Kapalıyken küçük "Sor" kapsülü; açıkken kompozitör.
struct AskBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var showsPill = true

    /// Bugün (Konuş/Yaz) ve Takvim (Bugün, filtre) aynı satırı kendileri çizer; düğme yine aynı yerde.
    var hiddenHere: Bool {
        #if os(iOS)
        model.tab == .timeline || model.tab == .today
        #else
        false
        #endif
    }

    var body: some View {
        Group {
            if model.askComposerOpen {
                AskComposer(session: model.barAsk, showContext: true, autoFocus: true,
                            onSend: { model.sendBar() },
                            onClose: { withAnimation(reduceMotion ? nil : .snappy) { model.askComposerOpen = false } })
                    .padding(.horizontal, Theme.Space.m)
                    .padding(.bottom, Theme.Space.s)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if showsPill, !hiddenHere {
                IkarusRow()
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: Theme.contentMaxWidth)
        .frame(maxWidth: .infinity)
    }
}

/// İkarus düğmesi (Osman, 21 Kas: Bugün'de Konuş/Yaz'ın sağındaki kare düğme "yer kaplamıyor, her
/// sayfada o yapı tekrar etsin"): her sayfada sağ altta aynı yerde, aynı boyda. Süren sohbet varsa
/// köşesinde nokta; dokununca sohbet kaldığı yerden açılır. Hangi sayfada olunduğu pencerede çip olarak görünür.
struct IkarusButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let size: CGFloat = 50

    var body: some View {
        // Cam yuvarlak (Osman, 21 Kas): Takvim'deki Bugün ve filtre düğmeleriyle aynı malzeme.
        Button { withAnimation(reduceMotion ? nil : .snappy) { model.openComposer() } } label: {
            IkarusWing(size: 20)
                .frame(width: Self.size, height: Self.size)
                .foregroundStyle(Theme.accent)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassCapsule()
        .overlay(alignment: .topTrailing) {
            if !model.barAsk.messages.isEmpty {
                Circle().fill(Theme.accent).frame(width: 9, height: 9).offset(x: -4, y: 4)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityLabel(model.barAsk.messages.isEmpty ? "İkarus'a sor" : "İkarus sohbetini aç")
    }
}

/// Alt satır: solda sayfanın kendi düğmeleri (Bugün'de Konuş/Yaz, Takvim'de Bugün ve filtre), sağda
/// her sayfada aynı yerde İkarus düğmesi. Boş sayfada yalnız düğme durur, ekranı kaplamaz.
struct IkarusRow<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            content().frame(maxWidth: .infinity, alignment: .leading)
            IkarusButton()
        }
        .frame(height: IkarusButton.size)
        .padding(.horizontal, Theme.edge)
        .padding(.bottom, Theme.Space.s)
    }
}

extension IkarusRow where Content == Spacer {
    init() { self.init(content: { Spacer(minLength: 0) }) }
}

/// Notion'daki kompozitör: bağlam çipleri, metin alanı, `+`, model, mikrofon/gönder.
struct AskComposer: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: AskSession
    var showContext: Bool
    var autoFocus = false
    var onSend: () -> Void
    var onClose: (() -> Void)? = nil

    @FocusState private var focused: Bool
    @State private var picking = false
    #if os(iOS)
    @State private var speech = SpeechInput()
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if let onClose {
                HStack(spacing: Theme.Space.s) {
                    Button(action: onClose) {
                        HStack(spacing: Theme.Space.xs) {
                            IkarusWing(size: 14).foregroundStyle(Theme.accent)
                            Text("İkarus")
                            Image(systemName: "chevron.down").font(Theme.f(.caption2).weight(.semibold))
                        }
                        .font(Theme.caption)
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, Theme.Space.m)
                        .padding(.vertical, Theme.Space.xs + 2)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassCapsule()
                    .accessibilityLabel("Çubuğu kapat")
                    #if os(iOS)
                    // Süren sohbete dönüş: eskiden yüzen kapsülün yanındaydı.
                    if !session.messages.isEmpty {
                        Button { model.askSheetOpen = true } label: {
                            Label("Sohbet", systemImage: "text.bubble")
                                .font(Theme.caption)
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, Theme.Space.m)
                                .padding(.vertical, Theme.Space.xs + 2)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .glassCapsule()
                        .accessibilityLabel("Sohbeti aç")
                    }
                    #endif
                }
            }

            // Boşken Notion'un "Ask AI" çubuğu gibi ince tek satır; yazmaya başlayınca bağlam
            // çipi ve model seçimi açılır (21 Kas, Osman: "fazla sert"). TextField tek: odak kaybolmaz.
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                if expanded, showContext, !session.context.isEmpty {
                    FlowLayout {
                        ForEach(session.context) { c in
                            ContextChip(item: c) { session.context.removeAll { $0.id == c.id } }
                        }
                    }
                }
                HStack(spacing: Theme.Space.s) {
                    if !expanded { plusButton }
                    TextField("İkarus'a sor", text: $session.draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(Theme.journal)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1...6)
                        .focused($focused)
                        .onSubmit(send)
                    if !expanded { trailingButton }
                }
                if expanded {
                    HStack(spacing: Theme.Space.m) {
                        plusButton
                        Spacer(minLength: 0)
                        modelMenu
                        trailingButton
                    }
                }
            }
            .foregroundStyle(Theme.inkSecondary)
            .padding(.horizontal, expanded ? Theme.Space.m : Theme.Space.s + 2)
            .padding(.vertical, expanded ? Theme.Space.m : Theme.Space.xs + 1)
            .glassPanel(cornerRadius: expanded ? 22 : 26)
            .animation(.snappy(duration: 0.25), value: expanded)
        }
        .onAppear { if autoFocus { focused = true } }
        // Soru hangi yoldan giderse gitsin (öneri, gönder, ses) klavye iner, cevap görünür.
        .onChange(of: session.asking) { _, asking in if asking { focused = false } }
        // Sayfa üstündeki yüzen çubuk: klavye boşken kapanınca çubuk da kapanır (Notion gibi).
        .onChange(of: focused) { _, f in
            if !f, !picking, let onClose, session.draft.isEmpty, !session.asking { onClose() }
        }
        .sheet(isPresented: $picking) {
            ContextPicker { item in
                if !session.context.contains(where: { $0.id == item.id }) { session.context.append(item) }
            }
        }
        #if os(iOS)
        .onDisappear { speech.stop() }
        #endif
    }

    var expanded: Bool { focused || !session.draft.isEmpty }

    @ViewBuilder var plusButton: some View {
        if showContext {
            Button { picking = true } label: { icon("plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("Bağlam ekle")
        }
    }

    var canSend: Bool { !session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !session.asking }

    func send() {
        guard canSend else { return }
        #if os(iOS)
        speech.stop()
        #endif
        onSend()
        focused = false   // Notion gibi: gönderince klavye iner, çubuk incelir, cevap görünür
    }

    func icon(_ name: String) -> some View {
        Image(systemName: name).font(Theme.f(.body).weight(.medium)).frame(width: 30, height: 30)
            .contentShape(Rectangle().inset(by: -7))   // dokunma alanı 44 (HIG)
    }

    var modelMenu: some View {
        Menu {
            ForEach(model.askModels) { m in
                Button { model.askModel = m.id } label: {
                    if m.id == model.askModel { Label(m.label, systemImage: "checkmark") } else { Text(m.label) }
                }
            }
        } label: {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "asterisk")
                Text(model.askModelLabel)
            }
            .font(Theme.caption)
            .foregroundStyle(Theme.inkSecondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(model.askModels.count < 2)
        .accessibilityLabel("Model: \(model.askModelLabel)")
    }

    @ViewBuilder var trailingButton: some View {
        if session.asking {
            Button { session.cancel() } label: {
                Image(systemName: "stop.fill")
                    .font(Theme.f(.caption).weight(.bold))
                    .foregroundStyle(Theme.onInk)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.ink))
                    .contentShape(Rectangle().inset(by: -7))
            }
                .buttonStyle(.plain)
                .accessibilityLabel("Durdur")
        } else if canSend {
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(Theme.f(.body).weight(.semibold))
                    .foregroundStyle(Theme.onInk)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.ink))
                    .contentShape(Rectangle().inset(by: -7))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel("Gönder")
        } else {
            #if os(iOS)
            Button {
                Task {
                    await speech.toggle { session.draft = $0 }
                    if let e = speech.error { model.banner = e; speech.error = nil }
                }
            } label: {
                icon(speech.listening ? "waveform" : "mic")
                    .foregroundStyle(speech.listening ? Theme.accent : Theme.inkSecondary)
                    .symbolEffect(.variableColor.iterative, isActive: speech.listening)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(speech.listening ? "Dinlemeyi bitir" : "Sesle sor")
            #else
            icon("arrow.up").foregroundStyle(Theme.inkFaint)
            #endif
        }
    }
}

struct ContextChip: View {
    var item: AskContextItem
    var onRemove: () -> Void
    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: item.symbol)
            Text(item.title).lineLimit(1)
            Button(action: onRemove) {
                Image(systemName: "xmark").font(Theme.f(.caption2).weight(.bold))
                    .frame(width: 18, height: 18).contentShape(Rectangle().inset(by: -13))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.title) bağlamını kaldır")
        }
        .font(Theme.caption)
        .foregroundStyle(Theme.ink)
        .padding(.leading, Theme.Space.s)
        .padding(.trailing, Theme.Space.xs)
        .padding(.vertical, Theme.Space.xs)
        .background(Capsule().fill(Theme.sunk))
    }
}

/// `+`: başka bir not ya da günü bağlama ekle (`/v1/search`).
struct ContextPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var onPick: (AskContextItem) -> Void
    @State private var query = ""
    @State private var results: [SearchResult] = []

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    row(.day(model.todayKey, title: "Bugün"))
                    if let home = model.home {
                        ForEach(home.collections + home.links) { c in row(.collection(c.key, title: c.label)) }
                    }
                } else {
                    ForEach(results) { r in
                        if let item = item(r) { row(item, subtitle: r.snippet) }
                    }
                }
            }
            .cardListStyle()
            .sheetBackground()
            .navigationTitle("Bağlam ekle")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .searchable(text: $query, placement: NotesHome.searchPlacement, prompt: "Not ya da gün ara")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } } }
            .task(id: query) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, !query.isEmpty, let api = model.api else { return }
                results = (try? await api.search(query)) ?? []
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(minWidth: 420, minHeight: 480)
        #endif
        .sheetChrome()
    }

    func item(_ r: SearchResult) -> AskContextItem? {
        switch r.kind {
        case .note: .note(r.ref, title: r.title)
        case .day, .entry: r.day.map { .day($0, title: DefterFormat.dayTitle($0)) }
        }
    }

    func row(_ item: AskContextItem, subtitle: String? = nil) -> some View {
        Button { onPick(item); dismiss() } label: {
            HStack(spacing: Theme.Space.m) {
                Image(systemName: item.symbol).foregroundStyle(Theme.inkSecondary).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(Theme.ui).foregroundStyle(Theme.ink).lineLimit(1)
                    if let subtitle { Text(subtitle).metaText().lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .formRowBackground()
    }
}

// MARK: - Sohbet

/// İkarus sekmesi ve cevap sayfası aynı sohbet görünümünü kullanır.
struct AskConversationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var session: AskSession
    var fromTab: Bool
    var suggestions: [String] = []
    /// Öneriye dokununca (cevap penceresinde sor çubuğunun sohbetine gider; yoksa sekmeninkine).
    var onPick: ((String) -> Void)? = nil

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    // Boş sohbet: öneriler kompozitörün hemen üstünde (TASARIM §8.6).
                    if session.messages.isEmpty, !suggestions.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            ForEach(suggestions.prefix(3), id: \.self) { s in
                                Button { if let onPick { onPick(s) } else { model.sendTab(s) } } label: {
                                    Text(s).font(Theme.f(.subheadline)).foregroundStyle(Theme.ink)
                                        .padding(.horizontal, Theme.Space.m)
                                        .padding(.vertical, Theme.Space.s + 2)
                                        .cardSurface(Capsule())
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    ForEach(session.messages) { m in
                        MessageView(message: m, fromTab: fromTab, session: session).id(m.id)
                    }
                    if session.asking {
                        // Sakin bir "düşünüyor"; cevap akarken yalnız kaydırma çapası kalır.
                        // Durdurma kompozitörün gönder düğmesinde (21 Kas).
                        if session.progressText != "Yazıyor…" {
                            ThinkingLabel(text: session.progressText).id("thinking")
                        } else {
                            Color.clear.frame(height: 1).id("thinking")
                        }
                    }
                }
                .padding(.horizontal, Theme.edge)
                .padding(.vertical, Theme.Space.l)
                .readableWidth()
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: session.liveLength / 80) {
                if session.asking { proxy.scrollTo("thinking", anchor: .bottom) }
            }
            .onChange(of: session.messages.count) {
                withAnimation(reduceMotion ? nil : .default) {
                    if session.asking { proxy.scrollTo("thinking", anchor: .bottom) }
                    else if let id = session.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
        }
    }
}

/// Bekleme anı: yanıp sönmeyen, yavaşça nefes alan tek satır.
struct ThinkingLabel: View {
    var text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Text(text.isEmpty ? "Düşünüyor…" : text)
            .font(Theme.ui)
            .foregroundStyle(Theme.inkSecondary)
            .phaseAnimator(reduceMotion ? [1.0] : [0.45, 1.0]) { v, o in v.opacity(o) } animation: { _ in .easeInOut(duration: 1.1) }
    }
}

/// Kompozitörden yukarı açılan cevap sayfası (.medium / .large).
struct AskSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Pencere yalnız soru gidince ya da süren sohbete dönünce açılır: tam ekran başlar ve klavye
    /// kapanınca yarıya düşmez (21 Kas, Osman). Yarıya inmek yalnız elle sürüklemeyle.
    @State private var detent: PresentationDetent = .large

    /// Açık sayfaya göre hazır sorular (Notion AI'ın sayfayı bilmesi gibi).
    static func suggestions(for c: AskContextItem?) -> [String] {
        guard let c else { return ["Bugün ne yaptım?", "Bu hafta nerelerdeydim?"] }
        switch c.kind {
        case .collection: return ["\(c.title) sayfasını özetle", "\(c.title) içinde en dikkat çekenler hangileri?", "Buradan bana bir öneri yap"]
        case .note: return ["Bu sayfayı özetle", "Bu sayfadan yapılacakları çıkar", "Bununla ilgili başka ne yazmışım?"]
        case .day: return ["\(c.title) nasıl geçti, özetle", "Bu gün kimlerle görüştüm?", "Bu güne bir başlık öner"]
        case .home: return ["Notlarımda en son neyle uğraşmışım?", "Bu hafta neyi yarım bıraktım?"]
        case .alerts: return ["Bildirimlerde ne var, anlat", "Benim yapmam gereken bir şey var mı?"]
        }
    }

    var body: some View {
        NavigationStack {
            AskConversationView(session: model.barAsk, fromTab: false,
                                suggestions: Self.suggestions(for: model.barAsk.context.first),
                                onPick: { model.barAsk.send($0, api: model.api, model: model.askModel, day: model.todayKey) })
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    AskComposer(session: model.barAsk, showContext: true, autoFocus: model.barAsk.messages.isEmpty,
                                onSend: { model.barAsk.send(model.barAsk.draft, api: model.api, model: model.askModel, day: model.todayKey) })
                        .padding(.horizontal, Theme.Space.m)
                        .padding(.bottom, Theme.Space.s)
                }
                .sheetBackground()
                .navigationTitle("İkarus")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 6) { IkarusWing(size: 16); Text("İkarus").font(Theme.ui.weight(.semibold)) }
                            .foregroundStyle(Theme.ink)
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Kapat")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { model.newConversation(model.barAsk) } label: { Image(systemName: "square.and.pencil") }
                            .accessibilityLabel("Yeni sohbet")
                    }
                }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .onChange(of: model.barAsk.asking) { _, a in if a { detent = .large } }
        // Süren sohbete dönüşte de tam ekran (seçim bağlaması ilk açılışta ilk detent'e düşebiliyor).
        .onAppear { detent = .large }
        .presentationBackground(Theme.ground)
        #else
        .frame(minWidth: 520, minHeight: 560)
        #endif
        .sheetChrome()
    }
}
