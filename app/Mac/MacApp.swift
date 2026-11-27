import SwiftUI

/// Mac sahneleri: tek ana pencere (sistem başlığı + birleşik araç çubuğu) ve Ayarlar.
/// Arayüzün tamamı `app/Mac/` altındadır; telefonun ekranlarından yalnız yaprak bileşenler
/// (kart, çip, Markdown, harita, kayıt satırı) ortak kullanılır.
struct MacScenes: Scene {
    let model: AppModel
    @State private var nav: MacNav
    @Environment(\.scenePhase) private var phase

    init(model: AppModel) {
        self.model = model
        let nav = MacNav(model: model)
        _nav = State(initialValue: nav)
        #if DEBUG
        Task { @MainActor in MacSnapshot.runIfAsked(model: model, nav: nav) }
        #endif
    }

    var body: some Scene {
        // Tek pencere: gezinme durumu tek; ikinci pencere ilkinin aynası olurdu.
        Window("İkarus", id: "main") {
            MacRoot()
                .environment(model)
                .environment(nav)
                // Yazı boyutu değişince bütün görünüm yeni ölçekle yeniden kurulur.
                .id(nav.zoom)
                .tint(Theme.accent)
                .frame(minWidth: MacLayout.minWindow.width, minHeight: MacLayout.minWindow.height)
                .onChange(of: phase) { _, p in
                    if p == .active {
                        Task {
                            await model.becameActive()
                            // Sabah / akşam önerisi: günde bir kez bölmeyi açar (bildirim değil).
                            await MacNudge.openIfDue(model: model, nav: nav)
                        }
                    }
                }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: MacLayout.defaultWindow.width, height: MacLayout.defaultWindow.height)
        .windowResizability(.contentMinSize)
        // Tek pencereli uygulama: önceki çıkışta pencere kapalı olsa da açılışta pencere gelir
        // (yoksa `Window` kapalı hâlini hatırlayıp penceresiz açılabiliyor).
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .commands { MacCommands(model: model, nav: nav) }

        Settings {
            SettingsView().environment(model).tint(Theme.accent).frame(minWidth: 480, minHeight: 560)
                .preferredColorScheme(model.look.scheme)
        }
    }
}

/// Menü çubuğu: penceredeki her eylemin menüde karşılığı ve kısayolu var.
struct MacCommands: Commands {
    var model: AppModel
    var nav: MacNav

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            // ⌘N yeni sayfa (Osman, 20 Kas): Notlar'da açık sayfa koleksiyonunda, değilse Kişisel'de.
            Button("Yeni Sayfa") {
                let key = nav.section == .notes ? nav.collection : nil
                let target = key.flatMap { PageLinks.pageCollections.contains($0) ? $0 : nil } ?? "kisisel"
                Task { await MacPageActions.newPage(in: target, model: model, nav: nav) }
            }
            .keyboardShortcut("n")
            Button("Yeni Yazılı Not") { model.composeOpen = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Günlüğü Düzenle") { nav.openDay(model.timelineDay); nav.editDoc += 1 }
                .keyboardShortcut("e")
        }
        CommandGroup(after: .textEditing) {
            Button("Ara") { nav.focusSearch() }
                .keyboardShortcut("f")
        }
        CommandMenu("Git") {
            Button("Geri") { nav.goBack() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!nav.history.canGoBack)
            Divider()
            ForEach(Array(MacSection.allCases.enumerated()), id: \.element) { i, s in
                Button(s.title) { nav.show(s) }
                    .keyboardShortcut(KeyEquivalent(Character(String(i + 1))))
            }
            Divider()
            Button("Bugün") { nav.openDay(model.todayKey) }
                .keyboardShortcut("t")
            Button("Önceki") { nav.shiftPeriod(-1) }
                .keyboardShortcut("[")
            Button("Sonraki") { nav.shiftPeriod(1) }
                .keyboardShortcut("]")
        }
        // Takvim'in görünümleri Görüntü menüsünde (⌘1–3 bölümlerde olduğu için ⌥⌘).
        CommandGroup(before: .toolbar) {
            ForEach(Array(MacCalendarMode.allCases.enumerated()), id: \.element) { i, m in
                Button(m.title) { nav.setMode(m) }
                    .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: [.command, .option])
            }
            Divider()
            Button("Büyüt") { nav.zoomBy(1) }
                .keyboardShortcut("+")
                .disabled(nav.zoom >= MacZoom.scales.count - 1)
            Button("Küçült") { nav.zoomBy(-1) }
                .keyboardShortcut("-")
                .disabled(nav.zoom <= 0)
            Button("Gerçek Boyut") { nav.zoom = MacZoom.defaultIndex }
                .keyboardShortcut("0")
            Divider()
        }
        CommandMenu("Kayıt") {
            Button("Sesli Kaydı Başlat / Bitir") { Task { await model.toggleRecording() } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("İkarus'a Sor ya da Yap…") { nav.paletteOpen.toggle() }
                .keyboardShortcut("k")
            Button("İkarus Bölmesi") { nav.toggleAsk() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
            Button("Yenile") { Task { await model.refreshAll() } }
                .keyboardShortcut("r")
        }
    }
}
