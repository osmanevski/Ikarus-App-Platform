import SwiftUI

// MARK: - A · Mikrofon önce

/// Açılış = kayıt yüzeyi. Tek dokunuşla kayıt; altında "şu an" ve son 3 kayıt.
struct CaptureView: View {
    @Environment(AppModel.self) private var model
    @State private var composing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let p = model.currentPlace {
                    Label {
                        Text(p.ongoing ? "Şu an: \(p.name)" : "Son yer: \(p.name)")
                    } icon: { Image(systemName: "location") }
                    .font(Theme.meta)
                    .foregroundStyle(Theme.free)
                    .lineLimit(1)
                }
                Spacer()
                Button { composing = true } label: {
                    Image(systemName: "square.and.pencil").font(Theme.f(.title3))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ink)
                .accessibilityLabel("Yazılı not ekle")
            }
            .padding(.horizontal, Theme.edge)

            Spacer(minLength: Theme.Space.xl)
            RecordButton(size: Theme.captureSize)
            Spacer(minLength: Theme.Space.xl)

            let recent = model.recentEntries(3)
            if !recent.isEmpty {
                PageSection("Son kayıtlar") {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        ForEach(recent) { e in RecentRow(entry: e, place: model.placeName(for: e)) }
                    }
                    .cardPadded()
                }
                .padding(.horizontal, Theme.edge)
                .padding(.bottom, Theme.Space.l)
                .readableWidth()
            }
        }
        .padding(.top, Theme.Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .sheet(isPresented: $composing) { ComposeSheet() }
    }
}

/// Tek satırlık kayıt özeti: saat · yer, metnin ilk satırı.
struct RecentRow: View {
    var entry: Entry
    var place: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Image(systemName: entry.kind == .voice ? "waveform" : "text.alignleft")
                .font(Theme.f(.caption)).foregroundStyle(Theme.inkFaint).frame(width: 14)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text([DefterFormat.clock(entry.createdAt), place].compactMap { $0 }.joined(separator: " · "))
                    .metaText().lineLimit(1)
                Text(entry.body ?? statusLine)
                    .font(Theme.journal)
                    .foregroundStyle(entry.body == nil ? Theme.inkSecondary : Theme.ink)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
    var statusLine: String {
        switch entry.status {
        case .queued: "Sırada"
        case .transcribing: "Dökülüyor…"
        case .failed: "Döküm çıkarılamadı"
        case .done: "—"
        }
    }
}

// MARK: - C · Defter sayfası

/// Açılış = bugünün sayfası. Kayıtlar paragraf gibi akar; saat ve yer kenar notu.
struct PageView: View {
    @Environment(AppModel.self) private var model
    @State private var composing = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var margin: CGFloat = 64

    var body: some View {
        let key = model.todayKey
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionGap) {
                PageHeader(eyebrow: "Bugün · " + DefterFormat.weekdayName(key), title: DefterFormat.dayTitle(key))
                if let ozet = model.days[key]?.fields.ozet {
                    Text(ozet).font(Theme.journal).italic().foregroundStyle(Theme.free)
                        .lineSpacing(Theme.journalLineSpacing)
                        .padding(.horizontal, 2)
                }
                let entries = pageEntries(key)
                if entries.isEmpty {
                    if let err = model.dayErrors[key] {
                        NoticeView(title: "Gün yüklenemedi", message: err, isError: true)
                    } else if model.days[key] != nil {
                        Text("Boş sayfa.").font(Theme.journal).foregroundStyle(Theme.free).padding(.horizontal, 2)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                } else {
                // Sayfa: kayıtlar tek kartta paragraf gibi akar.
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                ForEach(entries) { e in
                    // Kenar notu tek satır (TASARIM §8.6); büyük yazıda paragrafın üstüne iner.
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.xs))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Theme.Space.m))
                    layout {
                        if typeSize.isAccessibilitySize {
                            Text([DefterFormat.clock(e.createdAt), model.placeName(for: e)].compactMap { $0 }.joined(separator: " · "))
                                .font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                        } else {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(DefterFormat.clock(e.createdAt)).font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                                if let p = model.placeName(for: e) {
                                    Text(p).font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                                        .lineLimit(1).truncationMode(.tail)
                                }
                            }
                            .frame(width: margin, alignment: .trailing)
                        }
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            if let b = e.body {
                                Text(b).journalText().fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            } else {
                                Text(e.status == .queued ? "Sırada…" : "Dökülüyor…")
                                    .font(Theme.journal).italic().foregroundStyle(Theme.inkSecondary)
                            }
                            if e.kind == .voice { AudioButton(entry: e) }
                        }
                    }
                }
                }
                .cardPadded()
                }
            }
            .padding(.horizontal, Theme.edge)
            #if os(iOS)
            // Çubuk gizli: başlık öteki sekmelerle aynı yükseklikte dursun.
            .padding(.top, 44)
            #else
            .padding(.top, Theme.Space.l)
            #endif
            .padding(.bottom, Theme.Space.xl)
            .readableWidth()
        }
        .screenBackground()
        .refreshable { await model.refreshAll() }
        #if os(iOS)
        .safeAreaInset(edge: .bottom) { RecordWriteBar { composing = true } }
        #endif
        .sheet(isPresented: $composing) { ComposeSheet() }
    }

    func pageEntries(_ key: String) -> [Entry] {
        let server = model.days[key]?.entries ?? []
        let local = model.localEntries.filter { e in e.day == key && !server.contains { $0.id == e.id } }
        return (server + local).sorted { $0.createdAt < $1.createdAt }
    }
}

// MARK: - İlk açılış: akış seçimi

struct FlowChooser: View {
    @Environment(AppModel.self) private var model
    @State private var selection: FlowStyle = .capture

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            Text("İkarus nasıl açılsın?")
                .font(Theme.pageTitle).tracking(Theme.pageTracking).foregroundStyle(Theme.ink)
                .padding(.top, Theme.Space.xxl)
            VStack(spacing: Theme.Space.m) {
                ForEach(FlowStyle.allCases) { f in
                    Button { selection = f } label: {
                        HStack(spacing: Theme.Space.m) {
                            Image(systemName: f.symbol).font(Theme.f(.title2)).foregroundStyle(Theme.ink2).frame(width: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(f.rawValue) · \(f.title)").font(Theme.placeName).foregroundStyle(Theme.ink)
                                Text(f.subtitle).font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                            }
                            Spacer()
                            Image(systemName: selection == f ? "checkmark.circle.fill" : "circle")
                                .font(Theme.f(.title3))
                                .foregroundStyle(selection == f ? Theme.accent : Theme.inkFaint)
                        }
                        .padding(Theme.cardPad)
                        .card()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == f ? .isSelected : [])
                }
            }
            Spacer()
            Button("Başla") { model.flow = selection; model.tab = selection.home }
                .buttonStyle(.block)
            Text("Ayarlar'dan değişir.").font(Theme.meta).foregroundStyle(Theme.free)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, Theme.edge + Theme.Space.s)
        .padding(.bottom, Theme.Space.xl)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
    }
}
