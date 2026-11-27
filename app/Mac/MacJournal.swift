import SwiftUI

/// Günlük: günlerin akışı. Solda kenar sütunu (özet kartları, Yerler, süzgeç), sağda ay ay gün
/// kartları çok sütunlu ızgarada ya da Yerler haritası. Karta tıklamak günü Gün alanında açar.
struct MacJournalView: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    @State private var filter = JournalFilter()

    struct Month: Identifiable { var title: String; var days: [JournalDay]; var id: String { title } }

    var body: some View {
        let all = model.journalDays
        let shown = filter.apply(all)
        HStack(alignment: .top, spacing: Theme.Space.xl - 4) {
            // Günlük'ün kenar sütunu (Apple Günlük gibi): renkli özet kartları, Yerler haritası,
            // altında süzgeç.
            MacColumn("Özet") {
                MacJournalStats()
                MacPlacesCard()
                Button { nav.journalStats.toggle(); if nav.journalStats { nav.journalMap = false } } label: {
                    Label("İstatistik", systemImage: "chart.bar.xaxis")
                        .font(Theme.button)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s)
                        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                            .fill(nav.journalStats ? Theme.accentSoft : Theme.sheet))
                }
                .buttonStyle(.plain)
                .help(nav.journalStats ? "Gün akışına dön" : "İstatistik panelini aç")
                Text("Filtre").font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                    .padding(.top, Theme.Space.xs).padding(.horizontal, 2)
                    .accessibilityAddTraits(.isHeader)
                facets(JournalFacets.build(all))
            }
            .frame(width: 248)
            if nav.journalStats {
                IstatistikView()
            } else if nav.journalMap {
                MacPlacesMap()
            } else {
                list(all: all, shown: shown)
            }
        }
        .padding(.horizontal, Theme.edge)
        .task { if all.isEmpty { await model.refreshJournalHead() } }
        // Süzgeç gün akışına uygulanır: süzgeç değişince akışa dönülür.
        .onChange(of: filter) { _, _ in nav.journalMap = false; nav.journalStats = false }
        .onChange(of: nav.journalMap) { _, on in if on { nav.journalStats = false } }
    }

    @ViewBuilder func list(all: [JournalDay], shown: [JournalDay]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeading(title: filter.isEmpty ? "Bütün günler" : "\(shown.count) gün") {
                if !filter.isEmpty {
                    Button("Filtreyi kaldır") { filter = JournalFilter() }.buttonStyle(.inlineLink)
                }
            }
            .frame(height: 28)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.m) {
                    if let err = model.journalError, all.isEmpty {
                        NoticeView(title: "Günlük yüklenemedi", message: err, isError: true)
                    } else if shown.isEmpty {
                        NoticeView(title: all.isEmpty ? "Henüz gün yok" : "Bu filtreye uyan gün yok")
                    }
                    ForEach(months(shown)) { m in
                        Text(m.title).font(Theme.caption).foregroundStyle(Theme.free)
                            .padding(.top, Theme.Space.s)
                            .accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: Theme.Space.m, alignment: .top)],
                                  alignment: .leading, spacing: Theme.Space.m) {
                            ForEach(m.days) { d in
                                Button { nav.openDay(d.day) } label: { MacDayCard(day: d, today: model.todayKey) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    older
                }
                .padding(.horizontal, 2)
                .padding(.top, 2)
                .padding(.bottom, Theme.Space.xl)
            }
            .padding(.horizontal, -2)
        }
    }

    /// Eski günler: liste sonuna gelince bir sayfa (60 gün) daha; boş sayfada düğmeyle sürer.
    @ViewBuilder var older: some View {
        if !model.journalExhausted {
            HStack(spacing: Theme.Space.s) {
                if model.journalLoading { ProgressView().controlSize(.small) }
                Button("Daha eski günleri yükle") { Task { await model.loadMoreJournal() } }
                    .buttonStyle(.inlineLink)
                    .disabled(model.journalLoading)
            }
            .task(id: model.journalDays.count) { await model.loadMoreJournal() }
        }
    }

    func months(_ days: [JournalDay]) -> [Month] {
        var out: [Month] = []
        for d in days {
            let t = DefterFormat.monthTitle(d.day)
            if out.last?.title == t { out[out.count - 1].days.append(d) } else { out.append(Month(title: t, days: [d])) }
        }
        return out
    }

    @ViewBuilder func facets(_ f: JournalFacets) -> some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: "line.3.horizontal.decrease").foregroundStyle(Theme.inkSecondary)
            TextField("Günleri filtrele", text: $filter.text)
                .textFieldStyle(.plain).font(Theme.ui).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, Theme.Space.m)
        .frame(height: 32)
        .cardSurface(Capsule())
        facetGroup("Kişiler", "person", f.kisiler, $filter.kisiler)
        facetGroup("Yerler", "mappin", f.yerler, $filter.yerler)
        facetGroup("Etiketler", "number", f.etiketler, $filter.etiketler)
        if f.kisiler.isEmpty && f.yerler.isEmpty && f.etiketler.isEmpty {
            Text("Kişi, yer ve etiketler günler doldukça burada birikir.")
                .font(Theme.meta).foregroundStyle(Theme.free)
        }
    }

    @ViewBuilder func facetGroup(_ title: String, _ symbol: String, _ items: [JournalFacets.Facet],
                                 _ selection: Binding<Set<String>>) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Label(title, systemImage: symbol)
                    .labelStyle(.titleAndIcon)
                    .font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                    .padding(.horizontal, Theme.Space.s)
                    .padding(.bottom, Theme.Space.xs)
                ForEach(items) { f in
                    let on = selection.wrappedValue.contains(f.name)
                    Button {
                        if on { selection.wrappedValue.remove(f.name) } else { selection.wrappedValue.insert(f.name) }
                    } label: {
                        HStack(spacing: Theme.Space.s) {
                            Text(f.name).font(on ? Theme.ui.weight(.semibold) : Theme.ui).foregroundStyle(Theme.ink).lineLimit(1)
                            Spacer(minLength: 0)
                            if on { Image(systemName: "checkmark").font(Theme.f(.caption).weight(.semibold)).foregroundStyle(Theme.accent) }
                            Text("\(f.count)").font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                        }
                        .padding(.horizontal, Theme.Space.s)
                        .frame(height: 28)
                        .macRow(selected: on)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(Theme.Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }
}

/// Akıştaki gün kartı: gün numarası solda, özet ve kişi / yer çipleri sağda.
struct MacDayCard: View {
    var day: JournalDay
    var today: String
    @State private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            VStack(spacing: 0) {
                Text(String(Int(day.day.suffix(2)) ?? 0))
                    .font(Theme.f(.title2).weight(.bold).monospacedDigit())
                    .foregroundStyle(day.day == today ? Theme.today : Theme.ink)
                Text(String(DefterFormat.weekdayName(day.day).prefix(3)))
                    .font(Theme.caption).foregroundStyle(Theme.inkSecondary)
            }
            .frame(width: 38)
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                if let o = day.ozet, !o.isEmpty {
                    Text(o).journalText().lineLimit(4).multilineTextAlignment(.leading)
                } else {
                    Text("Özet yok").font(Theme.journal).foregroundStyle(Theme.inkSecondary)
                }
                let chips = day.kisiler.prefix(3).map { ($0, "person") } + day.yerler.prefix(2).map { ($0, "mappin") }
                if !chips.isEmpty {
                    FlowLayout(spacing: Theme.Space.xs) {
                        ForEach(Array(chips.enumerated()), id: \.offset) { _, c in Chip(text: c.0, symbol: c.1) }
                    }
                }
                if !meta.isEmpty { Text(meta).metaText().lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Theme.cardPad)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .card()
        .opacity(hover ? 0.86 : 1)
        .onHover { hover = $0 }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(DefterFormat.dayTitle(day.day) + ". " + (day.ozet ?? ""))
        .accessibilityAddTraits(.isButton)
    }

    var meta: String {
        var parts: [String] = []
        if let rel = DefterFormat.relativeDay(day.day, today: today) { parts.append(rel) }
        if day.entryCount > 0 { parts.append("\(day.entryCount) kayıt") }
        if !day.etiketler.isEmpty { parts.append(day.etiketler.prefix(3).map { "#" + $0 }.joined(separator: " ")) }
        return parts.joined(separator: " · ")
    }
}
