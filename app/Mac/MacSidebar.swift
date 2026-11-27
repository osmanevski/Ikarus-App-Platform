import SwiftUI

/// Kenar çubuğundaki seçim: bölüm, koleksiyon ya da "Devam et" notu.
enum MacSidebarItem: Hashable {
    case section(MacSection)
    case collection(String)
    case note(String)
}

/// Kenar çubuğu: sistemin kaynak listesi (saydam, vurgu rengi, rozetler sistemden).
/// Gün ve Günlük, sonra Devam et, Notlarım ve Arşiv; altta ay takvimi ve durum satırı.
/// Kenar çubuğundaki koleksiyon sırası: Osman'ın sürüklediği sıra; yeni koleksiyon sona eklenir.
enum MacSidebarOrder {
    static func key(_ group: String) -> String { "mac.kenar.sira.\(group)" }

    static func apply(_ cards: [CollectionCard], group: String) -> [CollectionCard] {
        let saved = UserDefaults.standard.stringArray(forKey: key(group)) ?? []
        guard !saved.isEmpty else { return cards }
        let rank = Dictionary(uniqueKeysWithValues: saved.enumerated().map { ($1, $0) })
        return cards.enumerated().sorted { a, b in
            (rank[a.element.key] ?? Int.max, a.offset) < (rank[b.element.key] ?? Int.max, b.offset)
        }.map(\.element)
    }

    static func save(_ keys: [String], group: String) {
        UserDefaults.standard.set(keys, forKey: key(group))
    }
}

struct MacSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    @State private var selected: MacSidebarItem?
    /// Sıra değişince liste yeniden çizilsin (sıra UserDefaults'ta).
    @State private var order = 0

    var body: some View {
        let current = self.current
        let _ = order   // sıra değişince yeniden çiz
        List(selection: $selected) {
            Section {
                row(.section(.day), MacSection.day.title, symbol: MacSection.day.symbol, badge: Text(dayBadge))
                row(.section(.journal), MacSection.journal.title, symbol: MacSection.journal.symbol)
                // Bildirimler (21 Kas): Hermes'in Telegram'a yolladıkları burada kart kart; rozet açık sayısı.
                row(.section(.alerts), MacSection.alerts.title, symbol: MacSection.alerts.symbol,
                    badge: model.bildirim.acik.isEmpty ? nil : Text("\(model.bildirim.acik.count)"))
            }
            if let home = model.home {
                let cont = home.continue.filter { $0.ref != nil }
                if !cont.isEmpty {
                    Section("Devam et") {
                        ForEach(cont) { item in
                            let card = (home.collections + home.links + home.archive).first { $0.key == item.collection }
                            row(.note(item.ref!), NoteIcon.strip(item.title, item.emoji),
                                emoji: item.emoji ?? card?.emoji, symbol: card?.icon ?? "bookmark")
                        }
                    }
                }
                Section("Notlarım") { collections(home.collections + home.links, group: "notlarim") }
                if !home.archive.isEmpty {
                    Section("Arşiv") { collections(home.archive, group: "arsiv") }
                }
            }
        }
        .listStyle(.sidebar)
        // Kenar çubuğu satırları da Görüntü > Büyüt/Küçült ölçeğiyle büyür (sistem 13 pt yerine).
        .font(Theme.ui)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                MacMiniCalendar()
                if let status {
                    Text(status).font(Theme.f(.caption)).foregroundStyle(.secondary).lineLimit(2)
                        .padding(.horizontal, Theme.Space.xs)
                }
            }
            .padding(.horizontal, Theme.Space.m)
            .padding(.bottom, Theme.Space.m)
        }
        .task { if model.home == nil { await model.loadHome() } }
        // Rozet için bildirimler pencere açıkken dakikada bir tazelenir.
        .task {
            while !Task.isCancelled {
                await model.loadBildirimler()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        // Seçim listenin kendi durumunda; gezinmeyle iki yönlü eşitlenir.
        .onAppear { selected = current }
        .onChange(of: current) { _, c in if selected != c { selected = c } }
        .onChange(of: selected) { _, item in if item != current { go(item) } }
    }

    /// Koleksiyonlar: sürükleyerek sıralanır (sıra bu Mac'te hatırlanır), sağ tıkla aç / yeni
    /// sayfa / yukarı-aşağı taşı; bir not satırı üstüne bırakılınca o koleksiyona taşınır.
    @ViewBuilder func collections(_ cards: [CollectionCard], group: String) -> some View {
        let list = MacSidebarOrder.apply(cards, group: group)
        ForEach(list) { c in
            row(.collection(c.key), c.label, emoji: c.emoji, symbol: c.icon, badge: Text("\(c.count)"))
                .contextMenu { collectionMenu(c, list: list, group: group) }
                .dropDestination(for: String.self) { items, _ in
                    guard PageLinks.pageCollections.contains(c.key) else { return false }
                    let moves = items.compactMap(MacNoteDrag.parse).filter { $0.from != c.key }
                    guard !moves.isEmpty else { return false }
                    Task { for m in moves { await MacPageActions.move(m.ref, to: c.key, model: model, nav: nav) } }
                    return true
                }
        }
        .onMove { from, to in
            var keys = list.map(\.key)
            keys.move(fromOffsets: from, toOffset: to)
            MacSidebarOrder.save(keys, group: group)
            order += 1
        }
    }

    @ViewBuilder func collectionMenu(_ c: CollectionCard, list: [CollectionCard], group: String) -> some View {
        Button { nav.openCollection(c.key) } label: { Label("Aç", systemImage: "folder") }
        if PageLinks.pageCollections.contains(c.key) {
            Button { Task { await MacPageActions.newPage(in: c.key, model: model, nav: nav) } } label: {
                Label("Yeni sayfa", systemImage: "square.and.pencil")
            }
        }
        Divider()
        let i = list.firstIndex(of: c) ?? 0
        Button { shift(list, i, by: -1, group: group) } label: { Label("Yukarı taşı", systemImage: "arrow.up") }
            .disabled(i == 0)
        Button { shift(list, i, by: 1, group: group) } label: { Label("Aşağı taşı", systemImage: "arrow.down") }
            .disabled(i == list.count - 1)
    }

    func shift(_ list: [CollectionCard], _ i: Int, by d: Int, group: String) {
        var keys = list.map(\.key)
        let j = i + d
        guard keys.indices.contains(j) else { return }
        keys.swapAt(i, j)
        MacSidebarOrder.save(keys, group: group)
        order += 1
    }

    /// Satırın etiketi listenin seçim türüdür (tek seçimde isteğe bağlı değil).
    func row(_ tag: MacSidebarItem, _ title: String, emoji: String? = nil, symbol: String, badge: Text? = nil) -> some View {
        Label {
            Text(title).lineLimit(1)
        } icon: {
            if let emoji, !emoji.isEmpty { Text(emoji) } else { Image(systemName: symbol) }
        }
        .badge(badge)
        .tag(tag)
    }

    var dayBadge: String {
        let d = model.timelineDay
        return d == model.todayKey ? "Bugün" : DefterFormat.dayTitle(d)
    }

    /// Gezinme durumunun kenar çubuğundaki karşılığı (arama sırasında hiçbiri).
    var current: MacSidebarItem? {
        guard !nav.searching else { return nil }
        switch nav.section {
        case .day: return .section(.day)
        case .journal: return .section(.journal)
        case .alerts: return .section(.alerts)
        case .notes:
            if let c = nav.collection { return .collection(c) }
            return nav.noteRef.map { .note($0) }
        }
    }

    func go(_ item: MacSidebarItem?) {
        switch item {
        case .section(let s): nav.show(s)
        case .collection(let k): nav.openCollection(k)
        case .note(let ref):
            let c = model.home?.continue.first { $0.ref == ref }?.collection
            nav.openNote(ref, collection: c)
        case nil: break
        }
    }

    /// Durum satırı: demo kip, eksik sunucu ayarı ya da bekleyen kayıt.
    var status: String? {
        if model.demoMode { return "Demo veri" }
        if let w = model.setupWarning { return w }
        let n = model.queueSnapshot.entries
        return n > 0 ? "\(n) kayıt gönderilmeyi bekliyor" : nil
    }
}

/// Küçük ay takvimi: seçili gün dolu daire, bugün vurgu, yazısı olan günün altında nokta.
struct MacMiniCalendar: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    @State private var month = ""            // "YYYY-MM"
    @State private var marked: Set<String> = []

    static let letters = ["Pt", "Sa", "Ça", "Pe", "Cu", "Ct", "Pa"]

    var body: some View {
        let selected = model.timelineDay, today = model.todayKey
        VStack(spacing: Theme.Space.xs) {
            HStack(spacing: 0) {
                Text(DefterFormat.monthTitle(month + "-01"))
                    .font(Theme.button).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .accessibilityLabel("Önceki ay")
                Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .disabled(month >= String(today.prefix(7)))
                    .accessibilityLabel("Sonraki ay")
            }
            .buttonStyle(.plain)
            .font(Theme.f(.footnote).weight(.semibold))
            .foregroundStyle(Theme.accent)
            .padding(.leading, Theme.Space.xs)

            let cols = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
            LazyVGrid(columns: cols, spacing: 1) {
                ForEach(Self.letters, id: \.self) {
                    Text($0).font(Theme.f(.caption2).weight(.medium)).foregroundStyle(Theme.inkSecondary)
                }
                // Her ay 6 hafta; komşu ayın günleri soluk (Takvim'in mini ay kalıbı).
                ForEach(MacCalendar.monthGrid6(month + "-01"), id: \.self) { day in
                    cell(day, selected: day == selected, isToday: day == today, future: day > today,
                         outside: !day.hasPrefix(month))
                }
            }
        }
        .onAppear { if month.isEmpty { month = String(selected.prefix(7)) } }
        .onChange(of: selected) { _, d in month = String(d.prefix(7)) }
        .task(id: month + (model.demoMode ? "d" : "r")) { await load() }
    }

    func cell(_ day: String, selected: Bool, isToday: Bool, future: Bool, outside: Bool = false) -> some View {
        Button { nav.openDay(day) } label: {
            VStack(spacing: 0) {
                Text(String(Int(day.suffix(2)) ?? 0))
                    .font(Theme.f(.footnote).monospacedDigit().weight(selected || isToday ? .semibold : .regular))
                    .foregroundStyle(selected ? (isToday ? Color.white : Theme.onInk)
                                     : (isToday ? Theme.today : (future || outside ? Theme.inkFaint : Theme.ink)))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(selected ? (isToday ? Theme.today : Theme.ink) : Color.clear))
                Circle().fill(marked.contains(day) ? Theme.inkFaint : Color.clear).frame(width: 3, height: 3)
            }
            .frame(maxWidth: .infinity, minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(future)
        .accessibilityLabel(DefterFormat.dayTitle(day) + (isToday ? ", bugün" : "") + (marked.contains(day) ? ", yazı var" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Ayın günleri, pazartesiden başlayan haftalara yerleştirilmiş (boş hücre nil).
    var cells: [String?] {
        guard month.count == 7, let y = Int(month.prefix(4)), let mo = Int(month.suffix(2)) else { return [] }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = DayLogic.timeZone
        guard let first = cal.date(from: DateComponents(year: y, month: mo, day: 1)),
              let n = cal.range(of: .day, in: .month, for: first)?.count else { return [] }
        let wd = (cal.component(.weekday, from: first) + 5) % 7   // pazartesi = 0
        return Array(repeating: nil, count: wd) + (1...n).map { String(format: "%@-%02d", month, $0) }
    }

    func shift(_ by: Int) {
        guard let y = Int(month.prefix(4)), let mo = Int(month.suffix(2)) else { return }
        var yy = y, mm = mo + by
        if mm < 1 { mm = 12; yy -= 1 } else if mm > 12 { mm = 1; yy += 1 }
        month = String(format: "%04d-%02d", yy, mm)
    }

    func load() async {
        guard let api = model.api, let last = cells.compactMap({ $0 }).last else { return }
        if let days = try? await api.journal(from: month + "-01", to: last, q: nil) {
            marked = Set(days.map(\.day))
        }
    }
}
