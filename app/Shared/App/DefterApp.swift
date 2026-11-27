import SwiftUI
#if os(iOS)
import UIKit
#endif

@main
struct DefterApp: App {
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase
    #if os(iOS)
    @State private var kilit = Kilit.shared
    @UIApplicationDelegateAdaptor(SessizBildirim.self) private var sessiz
    #endif

    var body: some Scene {
        #if os(macOS)
        // Mac'in kendi arayüzü: `app/Mac/` (telefonun ekranları pencereye taşınmaz).
        MacScenes(model: model)
        #else
        WindowGroup { root }
        #endif
    }

    var root: some View {
        RootView()
            .environment(model)
            .tint(Theme.accent)
            .onChange(of: phase) { _, p in
                if p == .active { Task { await model.becameActive() } }
            }
            #if os(iOS)
            .onChange(of: phase, initial: true) { _, p in kilit.phase(p) }
            // Face ID kilidi: kilitliyken ve uygulama değiştiricide içerik görünmez.
            .overlay { if kilit.locked || kilit.covered { KilitEkrani(kilit: kilit) } }
            .environment(kilit)
            #endif
            // Widget bağlantıları: kayit sesli kaydı başlatır, yaz yazma sayfasını, sor İkarus çubuğunu açar;
            // bugun ve takvim ilgili sekmeye götürür.
            .onOpenURL { url in
                guard url.scheme == "ikarus" else { return }
                switch url.host {
                case "kayit":
                    model.tab = .today
                    model.pendingRecord = true
                    Task { await model.startPendingRecording() }
                case "yaz": model.tab = .today; model.pendingWrite = true
                case "sor": model.tab = .today; model.openComposer()
                case "takvim": model.tab = .timeline
                default: model.tab = .today
                }
            }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        Group {
            if model.flow == nil {
                FlowChooser()
            } else {
                main
            }
        }
        // Görünüm değişince ekranlar yeniden kurulur; sayfalar (Ayarlar) açık kalır.
        .id(model.look)
        .overlay(alignment: .bottom) { BannerView() }
        .safeAreaInset(edge: .top, spacing: 0) { SetupWarningView() }
        .sheet(isPresented: Binding(get: { model.askSheetOpen }, set: { model.askSheetOpen = $0 })) {
            AskSheet()
        }
        #if os(iOS)
        .sheet(isPresented: Binding(get: { model.showSettings }, set: { model.showSettings = $0 })) {
            SettingsView(presented: true)
        }
        #else
        // Mac'te Ayarlar uygulama menüsündeki pencere (⌘,); uyarı ve hata eylemleri de onu açar.
        .onChange(of: model.showSettings) { _, open in
            if open { openSettings(); model.showSettings = false }
        }
        .sheet(isPresented: Binding(get: { model.composeOpen }, set: { model.composeOpen = $0 })) {
            ComposeSheet()
        }
        #endif
        .tint(Theme.accent)
        .preferredColorScheme(model.look.scheme)
        #if os(iOS)
        // Pencere de aynı şemaya geçer: sayfalar, menüler ve uyarılar içerikle aynı tonda açılır.
        .onAppear { Self.applyScheme(model.look.scheme) }
        .onChange(of: model.look) { _, l in Self.applyScheme(l.scheme) }
        #endif
    }

    #if os(iOS)
    @MainActor static func applyScheme(_ scheme: ColorScheme?) {
        let style: UIUserInterfaceStyle = scheme == .dark ? .dark : (scheme == .light ? .light : .unspecified)
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            // Yalnız uygulamanın kendi penceresi (klavye ve otomatik doldurma pencereleri değil).
            for w in ws.windows where w.windowLevel == .normal { w.overrideUserInterfaceStyle = style }
        }
    }
    #endif

    @ViewBuilder var main: some View {
        @Bindable var model = model
        #if os(iOS)
        TabView(selection: $model.tab) {
            ForEach(model.tabs) { t in
                screen(t)
                    .tabItem {
                        // İkarus sekmesi uygulama logosuyla (şablon görsel: güneş + kanat).
                        if t == .ask { Label { Text(t.title) } icon: { Image("IkarusTab").renderingMode(.template) } }
                        else { Label(t.title, systemImage: t.symbol) }
                    }
                    .tag(t)
                    .badge(t == .alerts ? model.bildirim.acik.count : 0)
            }
        }
        // Rozet için bildirimler açılışta da yüklenir (sekme açılınca dakikada bir tazelenir).
        .task { await model.loadBildirimler() }
        #else
        NavigationSplitView {
            List(model.tabs, selection: Binding(get: { Optional(model.tab) }, set: { if let t = $0 { model.tab = t } })) { t in
                Label(t.title, systemImage: t.symbol).tag(t)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            screen(model.tab)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { RecordToolbarButton() }
                }
        }
        #endif
    }

    @ViewBuilder func screen(_ t: AppTab) -> some View {
        switch t {
        case .capture: bare(t) { CaptureView() }
        case .today: titled(t) { TodayView() }.askBar()   // bağlam gösterilen günden (TodayView içinde)
        case .page: bare(t) { PageView() }
        case .notes: NotesView().askBar()
        case .timeline:
            #if os(iOS)
            titled(t) { PhoneCalendarScreen().askContext(.day(model.timelineDay, title: DefterFormat.dayTitle(model.timelineDay))) }.askBar()
            #else
            titled(t) { TimelineScreen().askContext(.day(model.timelineDay, title: DefterFormat.dayTitle(model.timelineDay))) }.askBar()
            #endif
        case .journal: JournalView().askBar()
        case .alerts: BildirimlerView().askContext(.alerts).askBar()
        case .ask: AskView()
        case .settings: SettingsView()
        }
    }

    /// Sistem gezinme çubuğunu kullanan sekme kökü; başlığı ve araç çubuğunu ekran kendisi verir.
    @ViewBuilder func titled<V: View>(_ t: AppTab, @ViewBuilder _ v: () -> V) -> some View {
        #if os(iOS)
        NavigationStack { v() }
        #else
        NavigationStack { v().navigationTitle(t.title) }
        #endif
    }

    /// Kendi başlığını çizen ekranlar (A ve C açılışları): iOS'ta gezinme çubuğu gizli.
    @ViewBuilder func bare<V: View>(_ t: AppTab, @ViewBuilder _ v: () -> V) -> some View {
        #if os(iOS)
        NavigationStack { v().toolbar(.hidden, for: .navigationBar) }
        #else
        // Mac pencere başlığı uygulama adına düşmesin (HIG: her pencereye anlamlı başlık).
        NavigationStack { v().navigationTitle(t.title) }
        #endif
    }
}

/// Kalıcı uyarı: sunucu ayarı eksikken kayıtlar gönderilmiyor. Dokununca Ayarlar.
struct SetupWarningView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if model.flow != nil, let text = model.setupWarning {
            Button { model.showSettings = true } label: {
                HStack(spacing: Theme.Space.s) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(text).lineLimit(2)
                    Spacer(minLength: 0)
                    Text("Ayarlar").underline()
                }
                .font(Theme.ui)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, Theme.edge)
                .padding(.vertical, Theme.Space.m)
                .frame(maxWidth: .infinity)
                .background(Theme.accentSoft)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("setup-warning")
        }
    }
}

/// Geçici uyarı satırı (ör. mikrofon izni yok, demo kipte ses yok).
struct BannerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    var body: some View {
        if let text = model.banner {
            HStack(spacing: Theme.Space.m) {
                Text(text).font(Theme.ui).lineLimit(2)
                if let undo = model.bannerUndo {
                    Spacer(minLength: 0)
                    Button("Geri al") {
                        model.banner = nil; model.bannerUndo = nil
                        Task { await undo() }
                    }
                    .font(Theme.ui.weight(.semibold))
                    .underline()
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.onInk)   // ink zeminde vurgu 3:1'in altındaydı
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
            .foregroundStyle(Theme.onInk)
            .padding(.horizontal, Theme.Space.l)
            .padding(.vertical, Theme.Space.m)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.ink))
            .padding(.horizontal, Theme.edge)
            #if os(iOS)
            .padding(.bottom, 64)   // sekme çubuğunun üstü
            #else
            .padding(.bottom, Theme.Space.l)
            #endif
            .transition(.opacity)
            .onTapGesture { if model.bannerUndo == nil { model.banner = nil } }
            .task(id: text) {
                #if os(iOS)
                UIAccessibility.post(notification: .announcement, argument: text)
                #endif
                // VoiceOver açıkken süreli kapanma yok (HIG: time-boxed UI); dokununca kapanır.
                if voiceOver { return }
                // Geri alınabilir bant daha uzun durur.
                try? await Task.sleep(nanoseconds: model.bannerUndo == nil ? 4_000_000_000 : 8_000_000_000)
                if model.banner == text { model.banner = nil; model.bannerUndo = nil }
            }
        }
    }
}
