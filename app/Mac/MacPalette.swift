import SwiftUI

/// Komut paleti (⌘K): pencerenin üstünde açılan "İkarus'a sor ya da yap" girişi.
/// Yaz → git (gün, günlük, koleksiyon), sor (İkarus bölmesinde cevap) ya da yap (onay kartı).
/// ↑↓ seçer, ↩ çalıştırır, esc kapatır. "Yap" hiçbir şeyi doğrudan yazmaz.
struct MacPalette: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    var commands: [PaletteCommand] {
        let h = model.home
        let cols = (h?.collections ?? []) + (h?.links ?? [])
        var list = PaletteParser.commands(query: query, today: model.todayKey,
                                          collections: cols.map { ($0.key, $0.label) },
                                          writable: MacActionDefaults.writable(model))
        // Boş girişte zamanı gelen öneri en üstte.
        if query.trimmingCharacters(in: .whitespaces).isEmpty, let n = MacNudge.current(model) {
            list.insert(PaletteCommand(id: "nudge", kind: .ask, title: n.title, subtitle: n.message(entries: model.days[model.todayKey]?.entries.count ?? 0),
                                       symbol: n == .morning ? "sun.horizon" : "moon.stars", target: .ask(n.question)), at: 0)
        }
        return list
    }

    var body: some View {
        let list = commands
        ZStack(alignment: .top) {
            Color.black.opacity(0.12)
                .ignoresSafeArea()
                .onTapGesture { close() }
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                field(list)
                if !list.isEmpty {
                    Divider()
                    rows(list)
                }
                Divider()
                Text("↩ çalıştır  ·  ↑↓ seç  ·  esc kapat  ·  “yarın 10'da … hatırlat”, “takvime ekle …”, “günlüğe yaz …”")
                    .font(Theme.f(.caption)).foregroundStyle(.secondary).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.s)
            }
            .frame(width: 640)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator))
            .shadow(color: .black.opacity(0.25), radius: 30, y: 12)
            .padding(.top, 72)
        }
        .onAppear {
            focused = true
            // Ekran görüntüsü ve deneme: `-macPalette "<metin>"`, `-macPaletteRun` ilk komutu çalıştırır.
            if let q = AppModel.arg("-macPalette"), query.isEmpty {
                query = q
                if AppModel.arg("-macPaletteRun") != nil {
                    DispatchQueue.main.async { if let c = commands.first { run(c) } }
                }
            }
        }
        .onChange(of: query) { selected = 0 }
        .transition(.opacity)
    }

    func field(_ list: [PaletteCommand]) -> some View {
        HStack(spacing: Theme.Space.m) {
            Image("IkarusTab").renderingMode(.template).resizable().scaledToFit()
                .frame(width: 20, height: 20).foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            TextField("İkarus'a sor ya da yap…", text: $query)
                .textFieldStyle(.plain)
                .font(Theme.f(.title3))
                .focused($focused)
                .onKeyPress(.downArrow) { selected = min(selected + 1, max(list.count - 1, 0)); return .handled }
                .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
                .onKeyPress(.escape) { close(); return .handled }
                .onSubmit { if list.indices.contains(selected) { run(list[selected]) } }
        }
        .padding(.horizontal, Theme.Space.l)
        .frame(height: 56)
    }

    func rows(_ list: [PaletteCommand]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, c in
                        if i == 0 || list[i - 1].kind != c.kind {
                            Text(heading(c.kind)).font(Theme.f(.caption).weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, Theme.Space.s).padding(.top, i == 0 ? 0 : Theme.Space.s)
                        }
                        row(c, selected: i == selected)
                            .id(c.id)
                            .onTapGesture { run(c) }
                            .onHover { if $0 { selected = i } }
                    }
                }
                .padding(Theme.Space.s)
            }
            .frame(maxHeight: 380)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: selected) { _, i in if list.indices.contains(i) { proxy.scrollTo(list[i].id) } }
        }
    }

    func heading(_ k: PaletteCommand.Kind) -> String {
        switch k {
        case .act: "Yap"
        case .ask: "Sor"
        case .go: "Git"
        }
    }

    func row(_ c: PaletteCommand, selected: Bool) -> some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: c.symbol)
                .frame(width: 22)
                .foregroundStyle(selected ? Color.white : Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.title).lineLimit(1)
                if let s = c.subtitle {
                    Text(s).font(Theme.f(.caption)).lineLimit(1)
                        .foregroundStyle(selected ? Color.white.opacity(0.85) : .secondary)
                }
            }
            Spacer(minLength: 0)
            if selected { Text("↩").font(Theme.f(.caption)).foregroundStyle(Color.white.opacity(0.85)) }
        }
        .foregroundStyle(selected ? Color.white : Color.primary)
        .padding(.horizontal, Theme.Space.s)
        .frame(minHeight: 40)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.accentColor : .clear))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    func close() { nav.paletteOpen = false }

    func run(_ c: PaletteCommand) {
        close()
        switch c.target {
        case .today: nav.openDay(model.todayKey)
        case .previousDay: nav.shiftDay(-1)
        case .nextDay: nav.shiftDay(1)
        case .section(let s): if let sec = MacSection(rawValue: s) { nav.show(sec) }
        case .collection(let k): nav.openCollection(k)
        case .ask(let q):
            nav.askOpen = true
            model.barAsk.send(q, api: model.api, model: model.askModel, day: model.todayKey)
        case .action(let a):
            nav.askOpen = true
            model.barAsk.propose(Self.proposal(a), [a])
        }
    }

    static func proposal(_ a: IkarusAction) -> String {
        switch a.kind {
        case .reminder: "Şu anımsatıcıyı ekleyeyim mi? Saati ve başlığı burada düzeltebilirsin."
        case .event: "Takvimine şunu ekleyeyim mi?"
        case .collectionAdd: "Koleksiyona ekleyeyim mi?"
        case .collectionEdit: "Bu kaydı böyle düzelteyim mi?"
        case .journalAppend: "Bugünün günlüğünün sonuna şunu ekleyeyim mi?"
        }
    }
}
