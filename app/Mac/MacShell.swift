import SwiftUI
import AppKit

// MARK: - Pencere kabuğu
//
//   ┌ kenar çubuğu (sistem) ┬ araç çubuğu: başlık · gün oku · ara · yaz · kayıt · İkarus ┐
//   │ Gün · Günlük          │ çalışma alanı (gün · günlük · notlar · arama)            │ İkarus
//   │ Devam et · Notlarım   │ sütunlar yan yana, her biri kendi kayar                   │ (inspector,
//   │ Arşiv · ay takvimi    │                                                           │  ⌥⌘I)
//
// Kabuk macOS'un kendi parçalarıdır: NavigationSplitView, .toolbar, .searchable, .inspector.
// Pencere düğmeleri, kenar çubuğu saydamlığı, araç çubuğu ve arama sistemden gelir; içerik
// kartlarda kalır (Surfaces.swift).

struct MacRoot: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    @Environment(\.openSettings) private var openSettings
    @State private var columns: NavigationSplitViewVisibility = .all
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var nav = nav
        NavigationSplitView(columnVisibility: $columns) {
            MacSidebar()
                // Sistem kenar çubuğu genişliğini hatırlayıp alt sınırın altına inebiliyordu (~136 pt:
                // adlar ve ay takvimi sıkışıyordu). İçerik de en az bu genişliği ister.
                .frame(minWidth: MacLayout.sidebarMin)
                .navigationSplitViewColumnWidth(min: MacLayout.sidebarMin, ideal: MacLayout.sidebarWidth, max: 300)
                // Sistem düğmesi açıkken kenar çubuğunun sağına, kapalıyken pencere düğmelerinin yanına
                // kayıyor. Yerine iki durumda da pencere düğmelerinin hemen yanında duran tek düğme.
                .toolbar(removing: .sidebarToggle)
        } detail: {
            workspace
                .padding(.top, Theme.Space.m)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background { Backdrop() }
                .navigationTitle(title.0)
                .navigationSubtitle(title.1)
                .inspector(isPresented: $nav.askOpen) {
                    MacAskPanel()
                        .inspectorColumnWidth(min: 320, ideal: MacLayout.askWidth, max: 520)
                }
        }
        // Araç çubuğu pencerenin kendisine bağlı, içerik alanına değil: gün yenilenirken içerik bir
        // an iki kez var olunca çubuk da iki kopya oluyor, ">>" taşma menüsü beliriyordu (Osman'ın
        // 60 fps kaydında ~150 ms; 21 Kas).
        .toolbar { MacToolbar() }
        // Çubuk kendi düz zeminini çizmesin: temanın rengi (Backdrop) altından görünsün. Çubuk
        // içerik alanına bağlıyken bu kendiliğinden saydamdı; pencereye taşınınca siyah/beyaz kalmıştı.
        .toolbarBackground(.hidden, for: .windowToolbar)
        .background {
            TitlebarButtons(columns: $columns, canGoBack: nav.history.canGoBack, back: { nav.goBack() })
        }
        .onChange(of: nav.place) { old, new in nav.recordMove(from: old, to: new) }
        .searchable(text: $nav.query, placement: .toolbar, prompt: "Her yerde ara")
        .searchFocused($searchFocused)
        .onChange(of: nav.searchFocus) { searchFocused = true }
        // Görünüm değişince ekranlar yeniden kurulur; Ayarlar penceresi açık kalır.
        .id(model.look)
        .overlay(alignment: .bottom) { BannerView() }
        // Komut paleti (⌘K): her yerden "İkarus'a sor ya da yap" (MacPalette.swift).
        .overlay { if nav.paletteOpen { MacPalette() } }
        .sheet(isPresented: Binding(get: { model.composeOpen }, set: { model.composeOpen = $0 })) { ComposeSheet() }
        .preferredColorScheme(model.look.scheme)
        // Modelin telefon için açtığı kapılar Mac'te karşılığına gider: Ayarlar penceresi, İkarus bölmesi.
        .onChange(of: model.showSettings) { _, open in
            if open { openSettings(); model.showSettings = false }
        }
        .onChange(of: model.askSheetOpen) { _, open in
            if open { nav.askOpen = true; model.askSheetOpen = false }
        }
        .onChange(of: nav.context) { _, c in syncContext(c) }
        .task { syncContext(nav.context) }
    }

    @ViewBuilder var workspace: some View {
        if nav.searching {
            MacSearchView(query: nav.query)
        } else {
            switch nav.section {
            case .day: MacCalendarWorkspace()
            case .journal: MacJournalView()
            case .notes: MacNotesView()
            case .alerts: BildirimlerView()
            }
        }
    }

    /// Pencere başlığı ve alt başlığı (araç çubuğunda, sistem yazısıyla).
    var title: (String, String) {
        if nav.searching { return ("Arama", "“\(nav.query.trimmingCharacters(in: .whitespaces))”") }
        switch nav.section {
        case .day:
            if nav.calendarMode == .week { return MacCalendar.weekTitle(nav.weekKeys, today: model.todayKey) }
            return MacCalendar.title(nav.calendarMode == .day ? model.timelineDay : nav.shownKey,
                                     mode: nav.calendarMode, today: model.todayKey)
        case .journal:
            return ("Günlük", model.journalDays.isEmpty ? "" : "\(model.journalDays.count) gün yüklü")
        case .alerts:
            return ("Bildirimler", model.bildirim.acik.isEmpty ? "Hepsi yolunda" : "\(model.bildirim.acik.count) açık")
        case .notes:
            if let key = nav.collection { return (nav.label(for: key) ?? key, "Notlar") }
            return ("Notlar", model.home.map { "\($0.collections.reduce(0) { $0 + $1.count }) not" } ?? "")
        }
    }

    /// Bölme her zaman açık ekranı bağlam alır; çipi Osman kaldırabilir ya da `+` ile ekleyebilir.
    func syncContext(_ c: AskContextItem?) {
        model.screenContext = c
        model.barAsk.context = c.map { [$0] } ?? []
    }
}

// MARK: - Araç çubuğu

/// Başlık çubuğunda pencere düğmelerinin hemen sağında sabit iki düğme: kenar çubuğu (⌃⌘S) ve
/// Geri. SwiftUI'nin kenar çubuğu düğmesi açıkken kenar çubuğunun ucuna, kapalıyken pencere
/// düğmelerinin yanına kayıyordu; başlık çubuğu aksesuarı sütunlardan bağımsızdır.
struct TitlebarButtons: NSViewRepresentable {
    @Binding var columns: NavigationSplitViewVisibility
    var canGoBack: Bool
    var back: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { context.coordinator.attach(to: v.window) }
        return v
    }

    /// Görünüm yeniden kurulunca (tema değişimi, `.id`) eski düğmeler başlık çubuğundan kalkar.
    static func dismantleNSView(_ v: NSView, coordinator: Coordinator) { coordinator.detach() }

    func updateNSView(_ v: NSView, context: Context) {
        let c = context.coordinator
        c.toggle = { withAnimation { columns = columns == .detailOnly ? .all : .detailOnly } }
        c.back = back
        c.sidebar.toolTip = columns == .detailOnly ? "Kenar çubuğunu göster (⌃⌘S)" : "Kenar çubuğunu gizle (⌃⌘S)"
        c.backButton.isEnabled = canGoBack
        if c.accessory == nil { DispatchQueue.main.async { c.attach(to: v.window) } }
    }

    @MainActor final class Coordinator: NSObject {
        var toggle: () -> Void = {}
        var back: () -> Void = {}
        var accessory: NSTitlebarAccessoryViewController?
        lazy var sidebar = Self.round("sidebar.left", "Kenar çubuğu", self, #selector(toggled))
        lazy var backButton: NSButton = {
            let b = Self.round("chevron.backward", "Geri", self, #selector(wentBack))
            b.toolTip = "Önceki sayfa (⌥⌘←)"
            return b
        }()

        /// Araç çubuğundaki öteki düğmeler gibi yuvarlak cam yüzey, mürekkep rengi simge.
        static func round(_ symbol: String, _ label: String, _ target: AnyObject, _ action: Selector) -> NSButton {
            let img = NSImage(systemSymbolName: symbol, accessibilityDescription: label)!
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))!
            let b = NSButton(image: img, target: target, action: action)
            if #available(macOS 26, *) { b.bezelStyle = .glass; b.borderShape = .circle } else { b.bezelStyle = .circular }
            b.isBordered = true
            b.imagePosition = .imageOnly
            b.contentTintColor = .labelColor
            b.setAccessibilityLabel(label)
            b.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([b.widthAnchor.constraint(equalToConstant: 30),
                                         b.heightAnchor.constraint(equalToConstant: 30)])
            return b
        }

        func attach(to window: NSWindow?) {
            // Başlık çubuğu olmayan pencereye (çerçevesiz, panel) aksesuar eklenemez: AppKit çöker.
            guard accessory == nil, let window, window.styleMask.contains(.titled) else { return }
            // Pencerede tek takım: önceki kurulumdan kalan aksesuar varsa önce kaldırılır
            // (her yeniden kurulumda bir takım daha ekleniyordu; 20 Kas'ta üç takım görüldü).
            for i in window.titlebarAccessoryViewControllers.indices.reversed()
                where window.titlebarAccessoryViewControllers[i].view.identifier == Self.id {
                window.removeTitlebarAccessoryViewController(at: i)
            }
            sidebar.keyEquivalent = "s"
            sidebar.keyEquivalentModifierMask = [.control, .command]
            let stack = NSStackView(views: [sidebar, backButton])
            stack.orientation = .horizontal
            stack.spacing = 6
            stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 4)
            stack.frame = NSRect(x: 0, y: 0, width: 86, height: 32)
            let vc = NSTitlebarAccessoryViewController()
            vc.view = stack
            vc.layoutAttribute = .leading
            window.addTitlebarAccessoryViewController(vc)
            vc.view.identifier = Self.id
            accessory = vc
        }

        static let id = NSUserInterfaceItemIdentifier("ikarus.titlebar.buttons")

        func detach() {
            guard let vc = accessory, let window = vc.view.window,
                  let i = window.titlebarAccessoryViewControllers.firstIndex(of: vc) else { accessory = nil; return }
            window.removeTitlebarAccessoryViewController(at: i)
            accessory = nil
        }

        @objc func toggled() { toggle() }
        @objc func wentBack() { back() }
    }
}

struct MacToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav

    var body: some ToolbarContent {
        if nav.section == .day && !nav.searching {
            let key = model.timelineDay, today = model.todayKey
            ToolbarItemGroup(placement: .navigation) {
                ControlGroup {
                    Button { nav.shiftPeriod(-1) } label: { Label("Önceki", systemImage: "chevron.left") }
                        .help("Önceki \(nav.calendarMode.title.lowercased()) (⌘[)")
                    Button { nav.shiftPeriod(1) } label: { Label("Sonraki", systemImage: "chevron.right") }
                        // Hafta/Ay/Yıl Takvim gibi geleceğe gider; Gün günlük gibi bugünde durur.
                        .disabled(nav.calendarMode == .day && !MacCalendar.canGoForward(key, mode: .day, today: today))
                        .help("Sonraki \(nav.calendarMode.title.lowercased()) (⌘])")
                }
                // Hep yerinde (Apple Takvim gibi); bugündeyken etkisiz. Koşullu eklenince macOS
                // çubuğu baştan diziyor, geçişte bir an iki çubuk üst üste görünüyordu (Osman, 21 Kas).
                let away = key != today || nav.periodKey != nil || (nav.weekStart != nil && !nav.weekKeys.contains(today))
                Button("Bugün") { nav.openDay(today) }
                    .disabled(!away)
                    .help("Bugüne dön (⌘T)")
            }
        }
        if nav.section == .day && !nav.searching {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 6) { MacCalendarModePicker(); MacCalendarFilterMenu() }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            // Takvim'de hep yerinde; Gün dışındaki görünümlerde etkisiz (çubuk yapısı değişmesin).
            if nav.section == .day && !nav.searching {
                MacDayMenu(key: model.timelineDay)
                    .disabled(nav.calendarMode != .day)
            }
            Button { model.composeOpen = true } label: { Label("Yeni yazılı not", systemImage: "square.and.pencil") }
                .help("Yeni yazılı not (⇧⌘N)")
            MacRecordButton()
        }
        ToolbarItem(placement: .primaryAction) {
            Button { nav.toggleAsk() } label: {
                Label { Text("İkarus") } icon: { Image("IkarusTab").renderingMode(.template).resizable().scaledToFit().frame(width: 17, height: 17) }
            }
            .help("İkarus bölmesi (⌥⌘I)")
            .accessibilityAddTraits(nav.askOpen ? .isSelected : [])
        }
    }
}

/// Çalışma alanındaki simge düğmesi: kart yüzeyinde daire; açıkken mürekkep dolgu.
struct MacIconButtonStyle: ButtonStyle {
    var active = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.f(.body).weight(.medium))
            .foregroundStyle(active ? Theme.onInk : Theme.ink)
            .frame(width: 32, height: 32)
            .modifier(MacIconBack(active: active))
            .contentShape(Circle())
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
    }
}

private struct MacIconBack: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.background(Theme.ink, in: Circle()) } else { content.cardSurface(Circle()) }
    }
}

/// Gün seçenekleri (önceki sürümler, günü sil): araç çubuğunda menü.
struct MacDayMenu: View {
    @Environment(AppModel.self) private var model
    var key: String
    @State private var confirmDelete = false
    @State private var showVersions = false

    var body: some View {
        Menu {
            Button { showVersions = true } label: { Label("Önceki sürümler", systemImage: "clock.arrow.circlepath") }
            Divider()
            Button(role: .destructive) { confirmDelete = true } label: { Label("Günü sil", systemImage: "trash") }
        } label: {
            Label("Gün seçenekleri", systemImage: "ellipsis.circle")
        }
        .help("Gün seçenekleri")
        .confirmationDialog("\(DefterFormat.dayTitle(key)) silinsin mi?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Günü ve kayıtlarını sil", role: .destructive) { Task { await model.deleteDay(key) } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Yazı ve o güne ait kayıt kartları silinir. Hemen \"Geri al\" diyebilirsin; sonra da önceki sürümlerden ve yedekten döner.")
        }
        .sheet(isPresented: $showVersions) { VersionsSheet(key: key) }
    }
}

/// Sesli kayıt: dinlenirken mikrofon düğmesi, kayıtta kızıl dolgu + süre.
struct MacRecordButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let rec = model.recorder
        if rec.isRecording {
            Button { Task { await model.toggleRecording() } } label: {
                Label(DefterFormat.timer(rec.elapsed), systemImage: "stop.fill")
                    .labelStyle(.titleAndIcon)
                    .monospacedDigit()
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.record)
            .help("Kaydı bitir (⇧⌘R)")
            .accessibilityLabel("Kaydı bitir")
        } else {
            Button { Task { await model.toggleRecording() } } label: {
                Label("Kayıt", systemImage: "mic")
            }
            .help("Sesli kayıt başlat (⇧⌘R)")
            .accessibilityLabel("Sesli kayıt başlat")
        }
    }
}

// MARK: - Sütun

/// Çalışma alanının bir sütunu: sabit başlık (zeminde) + kendi kayan içerik.
struct MacColumn<Trailing: View, Content: View>: View {
    var title: String
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeading(title: title, trailing: trailing)
                .frame(height: 28)
            ScrollView {
                // Tembel: genişlik değişince (kenar çubuğu kayarken her karede) yalnız görünen
                // parçalar yeniden ölçülür, ekran dışındakiler değil.
                LazyVStack(alignment: .leading, spacing: Theme.Space.m + 2) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)       // kart gölgesi kırpılmasın
                    .padding(.top, 2)
                    .padding(.bottom, Theme.Space.xl)
            }
            .padding(.horizontal, -2)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

extension MacColumn where Trailing == EmptyView {
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}

/// Üzerine gelince ve seçiliyken satır zemini (kenar çubuğu, liste, tablo).
struct MacRowBack: ViewModifier {
    var selected: Bool
    var radius: CGFloat = Theme.radiusSmall
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(selected ? Theme.accentSoft : (hover ? Theme.sunk.opacity(0.7) : Color.clear))
            }
            .onHover { hover = $0 }
    }
}

extension View {
    func macRow(selected: Bool, radius: CGFloat = Theme.radiusSmall) -> some View {
        modifier(MacRowBack(selected: selected, radius: radius))
    }
}
