import SwiftUI

// MARK: - Zaman çizelgesi rayı

enum NodeStyle { case stay, current, move }

/// Solda ince dikey çizgi + düğüm, sağda içerik. Satırlar arası boşluk yok;
/// çizgi bir satırdan ötekine kesintisiz akar.
struct TimelineRail<Content: View>: View {
    var node: NodeStyle
    var isFirst = false
    var isLast = false
    @ViewBuilder var content: Content

    private let nodeTop: CGFloat = 4     // düğüm, ilk metin satırının ortasına gelsin

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.s) {
            nodeView
                .frame(width: Theme.gutter, height: 14)
                .padding(.top, nodeTop)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, isLast ? 0 : Theme.Space.l)
        }
        .background(alignment: .topLeading) {
            Rectangle()
                .fill(Theme.rule)
                .frame(width: Theme.hairline)
                .frame(maxHeight: isLast ? nodeTop + 7 : .infinity, alignment: .top)
                .padding(.top, isFirst ? nodeTop + 7 : 0)
                .padding(.leading, Theme.gutter / 2 - Theme.hairline / 2)
        }
    }

    @ViewBuilder private var nodeView: some View {
        switch node {
        case .stay:
            Circle().fill(Theme.ink).frame(width: 11, height: 11)
                .overlay(Circle().stroke(Theme.sheet, lineWidth: 2))
        case .current:
            Circle().fill(Theme.accentFill).frame(width: 12, height: 12)
                .background(Circle().fill(Theme.accentSoft).frame(width: 22, height: 22))
        case .move:
            Circle().fill(Theme.sheet).frame(width: 9, height: 9)
                .overlay(Circle().stroke(Theme.inkFaint, lineWidth: 1.5))
        }
    }
}

// MARK: - Satırlar

struct StayHeader: View {
    var stay: Stay
    var entryCount: Int? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let name = stay.place.name, !name.isEmpty {
                Text(name).font(Theme.placeName).foregroundStyle(Theme.ink)
            } else {
                Text("Adsız yer").font(Theme.placeName).italic().foregroundStyle(Theme.inkSecondary)
            }
            HStack(spacing: Theme.Space.xs) {
                Text(DefterFormat.range(stay.start, stay.end))
                Text("·")
                Text(DefterFormat.duration((stay.end ?? Date()).timeIntervalSince(stay.start)))
                if let n = entryCount, n > 0 {
                    Text("·")
                    Text("\(n) kayıt")
                }
            }
            .metaText()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct MoveHeader: View {
    var move: Move
    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: DefterFormat.modeSymbol(move.mode))
                .font(Theme.f(.footnote))
                .foregroundStyle(Theme.inkFaint)
                .frame(width: 16)
                .accessibilityHidden(true)
            let parts = [DefterFormat.modeName(move.mode),
                         DefterFormat.duration((move.end ?? Date()).timeIntervalSince(move.start)),
                         DefterFormat.distance(move.distanceM)].compactMap { $0 }
            Text(parts.joined(separator: " · ")).metaText()
            Spacer(minLength: 0)
            Text(DefterFormat.clock(move.start)).metaText()
        }
    }
}

// MARK: - Kayıt

struct StatusBadge: View {
    var status: EntryStatus
    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
        }
        .labelStyle(.titleAndIcon)
        .font(Theme.caption)
        .foregroundStyle(color)
        .accessibilityLabel("Durum: \(title)")
    }
    var title: String {
        switch status {
        case .queued: "Sırada"
        case .transcribing: "Dökülüyor"
        case .done: "Hazır"
        case .failed: "Hata"
        }
    }
    var symbol: String {
        switch status {
        case .queued: "clock"
        case .transcribing: "waveform"
        case .done: "checkmark"
        case .failed: "exclamationmark.circle"
        }
    }
    var color: Color {
        switch status {
        case .queued, .done, .failed: Theme.inkSecondary
        case .transcribing: Theme.accent
        }
    }
}

struct EntryRow: View {
    @Environment(AppModel.self) private var model
    var entry: Entry
    var placeLabel: String? = nil

    @State private var editing = false
    @State private var confirmDelete = false

    var body: some View {
        content
            .contextMenu { actions }
            .sheet(isPresented: $editing) { EntryEditSheet(entry: entry) }
            .confirmationDialog(deleteTitle, isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Kaydı sil", role: .destructive) { Task { await model.deleteEntry(entry) } }
                Button("Vazgeç", role: .cancel) {}
            } message: {
                Text(deleteMessage)
            }
    }

    /// Sunucuya henüz ulaşmamış kayıt düzenlenemez; yalnız atılabilir.
    var isLocal: Bool { model.localEntries.contains { $0.id == entry.id } }
    var canEdit: Bool { !isLocal && (entry.kind == .text || entry.status == .done) }

    @ViewBuilder var actions: some View {
        if canEdit {
            Button { editing = true } label: {
                Label(entry.kind == .voice ? "Dökümü düzenle" : "Düzenle", systemImage: "pencil")
            }
        }
        Button(role: .destructive) { confirmDelete = true } label: {
            Label("Kaydı sil", systemImage: "trash")
        }
    }

    var deleteTitle: String { entry.kind == .voice ? "Ses kaydı silinsin mi?" : "Not silinsin mi?" }
    var deleteMessage: String {
        isLocal
            ? "Bu kayıt henüz sunucuya gitmedi; telefondaki ses de silinir ve geri alınamaz."
            : "Kart günden kalkar. Hemen \"Geri al\" diyebilirsin."
    }

    @ViewBuilder var content: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: entry.kind == .voice ? "waveform" : "text.alignleft")
                    .font(Theme.f(.caption))
                    .foregroundStyle(Theme.inkFaint)
                    .accessibilityHidden(true)
                Text(DefterFormat.clock(entry.createdAt))
                if let d = entry.durationS, entry.kind == .voice {
                    Text("· \(DefterFormat.timer(d))")
                }
                if let placeLabel { Text("· \(placeLabel)").lineLimit(1) }
                Spacer(minLength: Theme.Space.s)
                if entry.kind == .voice, entry.status != .done { StatusBadge(status: entry.status) }
            }
            .metaText()

            if let body = entry.body, !body.isEmpty {
                Text(body)
                    .journalText()
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else {
                Text(pendingSentence)
                    .font(Theme.journal)
                    .foregroundStyle(Theme.inkSecondary)
            }

            if entry.kind == .voice {
                AudioButton(entry: entry)
            }
        }
        .padding(.top, Theme.Space.s)
        .accessibilityElement(children: .contain)
    }

    var pendingSentence: String {
        switch entry.status {
        // Yeni bırakılmış kayıt gönderiliyor; birkaç dakikadır sıradaysa gerçekten bekliyor.
        case .queued: entry.error.map { "Sunucuya gönderilemedi: \($0)" }
            ?? (Date().timeIntervalSince(entry.createdAt.addingTimeInterval(entry.durationS ?? 0)) < 120
                ? "Gönderiliyor, birazdan dökülecek…" : "Sunucuya gönderilmeyi bekliyor.")
        case .transcribing: "Döküm çıkarılıyor…"
        case .failed: entry.error ?? "Döküm çıkarılamadı."
        case .done: "Döküm boş."
        }
    }
}

struct AudioButton: View {
    @Environment(AppModel.self) private var model
    var entry: Entry
    var body: some View {
        let playing = model.player.playingId == entry.id
        let loading = model.player.loadingId == entry.id
        Button {
            Task { await model.playAudio(entry) }
        } label: {
            HStack(spacing: Theme.Space.xs) {
                if loading { ProgressView().controlSize(.mini) }
                else { Image(systemName: playing ? "stop.fill" : "play.fill") }
                Text(playing ? "Durdur" : "Asıl ses")
            }
            .font(Theme.caption)
            .foregroundStyle(Theme.accent)
            .padding(.vertical, Theme.Space.xs)
            .contentShape(Rectangle().inset(by: -10))   // dokunma alanı ≥ 44 (HIG)
        }
        .buttonStyle(.plain)
        // Kayıt sürerken çalmak ses oturumunu değiştirip kaydı keser.
        .disabled(model.recorder.isRecording)
        .accessibilityLabel(playing ? "Asıl sesi durdur" : "Asıl sesi çal")
    }
}

// MARK: - Gün şeridi (48 × 30 dk)

/// Gün şeridi (TASARIM §4, v2): ardışık aynı tür dilimler tek blok; durak kalın,
/// yolculuk ince (renkten bağımsız biçim farkı), veri yok en ince.
struct DayStrip: View {
    var grid: [GridSlot]
    /// Dokunulan dilim (Osman, 21 Kas: "dokununca durak adı ve saati" fikri): üstte "Ev · 05:00–13:30".
    @State private var picked: Int?

    enum Kind: Equatable { case none, stay, move }
    struct Run: Identifiable { var id: Int { start }; var start: Int; var length: Int; var kind: Kind }

    var runs: [Run] {
        var out: [Run] = []
        for i in 0..<DayLogic.slotCount {
            let k = kind(i)
            if let last = out.last, last.kind == k, last.start + last.length == i {
                out[out.count - 1].length += 1
            } else {
                out.append(Run(start: i, length: 1, kind: k))
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            // Seçili dilimin adı ve saati; seçim yokken yer tutmaz.
            if let run = pickedRun {
                HStack(spacing: 6) {
                    Circle().fill(run.kind == .move ? Theme.accentFill : Theme.ink.opacity(0.7)).frame(width: 6, height: 6)
                    Text(describe(run)).font(Theme.caption).foregroundStyle(Theme.ink).lineLimit(1)
                }
                .transition(.opacity)
            }
            GeometryReader { g in
                let slot = g.size.width / CGFloat(DayLogic.slotCount)
                ForEach(runs) { r in
                    let h: CGFloat = r.kind == .stay ? 6 : (r.kind == .move ? 3 : 2)
                    Capsule()
                        .fill(r.kind == .stay ? Theme.ink.opacity(0.7) : (r.kind == .move ? Theme.accentFill : Theme.rule))
                        .frame(width: max(2, slot * CGFloat(r.length) - 2), height: h)
                        .position(x: slot * (CGFloat(r.start) + CGFloat(r.length) / 2), y: 3)
                        .opacity(pickedRun == nil || pickedRun?.start == r.start ? 1 : 0.35)
                }
                // Dokunma alanı çizgiden geniş (HIG ≥ 44 pt): şeridin üstü ve altı da sayılır.
                Color.clear
                    .contentShape(Rectangle().inset(by: -18))
                    .gesture(SpatialTapGesture().onEnded { v in
                        let i = min(DayLogic.slotCount - 1, max(0, Int(v.location.x / slot)))
                        let run = runs.first { i >= $0.start && i < $0.start + $0.length }
                        withAnimation(.easeOut(duration: 0.15)) {
                            picked = (run == nil || run?.kind == Kind.none || picked == run?.start) ? nil : run?.start
                        }
                    })
            }
            .frame(height: 6)
            GeometryReader { g in
                // Dilim 0 = 05:00; etiketler 06 · 12 · 18 · 24.
                ForEach([2, 14, 26, 38], id: \.self) { i in
                    Text(String(format: "%02d", 5 + i / 2 == 24 ? 24 : (5 + i / 2) % 24))
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .position(x: g.size.width * CGFloat(i) / CGFloat(DayLogic.slotCount), y: 7)
                }
            }
            .frame(height: 14)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    var pickedRun: Run? { picked.flatMap { p in runs.first { $0.start == p } } }

    /// "Ev · 05:00–13:30" ya da "Yolculuk · 13:30–14:00 (30 dk)".
    func describe(_ r: Run) -> String {
        let end = r.start + r.length
        guard r.start < grid.count else { return "" }
        let from = DefterFormat.clock(grid[r.start].slot)
        let to = end < grid.count ? DefterFormat.clock(grid[end].slot)
            : DefterFormat.clock(grid[grid.count - 1].slot.addingTimeInterval(Double(DayLogic.slotMinutes * 60)))
        let mins = r.length * DayLogic.slotMinutes
        let dur = mins >= 60 ? "\(mins / 60) sa" + (mins % 60 > 0 ? " \(mins % 60) dk" : "") : "\(mins) dk"
        let name: String
        if r.kind == .move { name = "Yolculuk" }
        else {
            var seen: [String] = []
            for g in grid[r.start..<min(end, grid.count)] { if let l = g.label, seen.last != l { seen.append(l) } }
            name = seen.isEmpty ? "Durak" : seen.joined(separator: " → ")
        }
        return "\(name) · \(from)–\(to) (\(dur))"
    }

    func kind(_ i: Int) -> Kind {
        guard i < grid.count else { return .none }
        let g = grid[i]
        if g.moving { return .move }
        if g.placeId != nil || g.label != nil { return .stay }
        return .none
    }

    var accessibilitySummary: String {
        var names: [String] = []
        for g in grid { if let l = g.label, !g.moving, names.last != l { names.append(l) } }
        let moves = runs.filter { $0.kind == .move }.count
        guard !names.isEmpty || moves > 0 else { return "Gün şeridi: veri yok" }
        var parts: [String] = []
        if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        if moves > 0 { parts.append("\(moves) yolculuk") }
        return "Gün şeridi: " + parts.joined(separator: "; ")
    }
}

// MARK: - Başlık satırı eylemi (yalnız Mac: iOS'ta eylemler sistem araç çubuğundadır)

extension View {
    /// İçerikteki başlık satırının sağındaki simge eylemi: kart yüzeyinde daire.
    func headerIcon() -> some View {
        self.font(Theme.f(.body).weight(.medium))
            .foregroundStyle(Theme.ink)
            .frame(width: 36, height: 36)
            .contentShape(Circle())
            .cardSurface(Circle())
    }
}

/// Araç çubuğundaki "İkarus'a sor" düğmesi: açık ekranın bağlamıyla kompozitörü açar.
struct AskToolbarButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button { withAnimation(reduceMotion ? nil : .snappy) { model.openComposer() } } label: {
            IkarusWing(size: 18)
        }
        .accessibilityLabel("İkarus'a sor")
        .accessibilityIdentifier("ask-toolbar")
    }
}

/// İkarus'un yapay zekâ işareti: logonun güneşsiz kanadı (Osman, 21 Kas: yıldız simgesi yok).
struct IkarusWing: View {
    var size: CGFloat = 17
    var body: some View {
        Image("IkarusKanat").renderingMode(.template).resizable().scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension View {
    /// İtilen sayfaya (koleksiyon, not) "İkarus'a sor" düğmesini ekler (iOS).
    @ViewBuilder func askToolbar() -> some View {
        // 21 Kas: telefonda Sor alt çubukta (Notion'un "Ask AI" hapı); üstte ayrı düğme yok.
        self
    }
}

/// Haftalık gün şeridi (Takvim'in gün görünümü): Pt–Pa, seçili gün dolu daire, bugün vurgu.
/// Yana kaydırınca bir hafta ileri/geri; gelecekteki günler kapalı.
struct WeekStrip: View {
    @Binding var day: String
    var today: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let letters = ["Pt", "Sa", "Ça", "Pe", "Cu", "Ct", "Pa"]

    var week: [String] {
        guard let d = DayLogic.calendarDate(for: day) else { return [day] }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = DayLogic.timeZone
        let wd = (cal.component(.weekday, from: d) + 5) % 7   // pazartesi = 0
        return (0..<7).map { DayLogic.shift(day, by: $0 - wd) }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(week.enumerated()), id: \.element) { i, d in
                let selected = d == day, isToday = d == today, future = d > today
                Button { day = d } label: {
                    VStack(spacing: Theme.Space.xs) {
                        Text(Self.letters[i]).font(Theme.f(.caption2).weight(.medium))
                            .foregroundStyle(Theme.inkSecondary)
                        Text(String(Int(d.suffix(2)) ?? 0))
                            .font(Theme.f(.body).monospacedDigit().weight(selected || isToday ? .semibold : .regular))
                            .foregroundStyle(selected ? (isToday ? Color.white : Theme.onInk)
                                               : (isToday ? Theme.today : (future ? Theme.inkFaint : Theme.ink)))
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(selected ? (isToday ? Theme.today : Theme.ink) : Color.clear))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(future)
                .accessibilityLabel(DefterFormat.dayTitle(d) + " " + DefterFormat.weekdayName(d) + (isToday ? ", bugün" : ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 24).onEnded { g in
            guard abs(g.translation.width) > 50, abs(g.translation.width) > abs(g.translation.height) else { return }
            let target = DayLogic.shift(day, by: g.translation.width > 0 ? -7 : 7)
            withAnimation(reduceMotion ? nil : .snappy) { day = min(target, today) }
        })
        .accessibilityElement(children: .contain)
    }
}

/// İçerikte duran arama alanı (Notlar): kart yüzeyinde hap.
struct SearchField: View {
    @Binding var text: String
    var prompt: String
    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.inkSecondary)
            TextField(prompt, text: $text)
                .font(Theme.ui)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Aramayı temizle")
            }
        }
        .padding(.horizontal, Theme.Space.m)
        .frame(minHeight: 44)
        .cardSurface(Capsule())
    }
}

// MARK: - Yazılanı koruma (HIG sheets: kaydedilmemiş değişiklikte kapatmadan önce sor)

/// Değişiklik varken aşağı kaydırma sayfayı kapatmaz; Vazgeç `confirmDiscard` ile sorar.
struct DiscardGuard: ViewModifier {
    var isDirty: Bool
    @Binding var asking: Bool
    /// nil: o an kaydedilemiyor (örn. boş başlık); seçenek gösterilmez.
    var onSave: (() -> Void)?
    var onDiscard: () -> Void
    /// Seçilen eylem onay kutusu kapandıktan sonra çalışır: kutu kapanırken sayfayı
    /// kapatmak iki kapanmayı çakıştırıyor, sayfa açık kalıyordu.
    @State private var pending: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(isDirty)
            .confirmationDialog("Yazdıkların kaydedilmedi", isPresented: $asking, titleVisibility: .visible) {
                if let onSave { Button("Kaydet") { pending = onSave } }
                Button("Değişiklikleri at", role: .destructive) { pending = onDiscard }
                Button("Yazmaya devam et", role: .cancel) {}
            }
            .onChange(of: asking) { _, open in
                guard !open, let action = pending else { return }
                pending = nil
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    action()
                }
            }
    }
}

extension View {
    func discardGuard(isDirty: Bool, asking: Binding<Bool>,
                      onSave: (() -> Void)?, onDiscard: @escaping () -> Void) -> some View {
        modifier(DiscardGuard(isDirty: isDirty, asking: asking, onSave: onSave, onDiscard: onDiscard))
    }
}

// MARK: - Çip ve alan

/// Kart içindeki etiket (kişi, yer, tür): çukur hap. `accent`: kaynak ve seçili değer.
struct Chip: View {
    var text: String
    var accent = false
    var symbol: String? = nil
    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            if let symbol { Image(systemName: symbol) }
            Text(text).lineLimit(1)
        }
        .font(Theme.caption)
        .foregroundStyle(accent ? Theme.accent : Theme.ink2)
        .padding(.horizontal, Theme.Space.s + 2)
        .padding(.vertical, Theme.Space.xs + 1)
        .background(Capsule().fill(accent ? Theme.accentSoft : Theme.sunk))
    }
}

/// Satıra sığmayan çipleri alta kaydırır.
struct FlowLayout: Layout {
    var spacing: CGFloat = Theme.Space.s
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxW: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); maxW = max(maxW, x - spacing)
        }
        return CGSize(width: min(maxW, width), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX, x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

struct FieldRow<Content: View>: View {
    var label: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(label).font(Theme.caption).foregroundStyle(Theme.inkSecondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ChipsField: View {
    var label: String
    var values: [String]
    /// Boş alan gizlenir (TASARIM §4 v2): tek başına "—" yarım kalmış gibi duruyordu.
    var body: some View {
        if !values.isEmpty {
            FieldRow(label: label) {
                FlowLayout { ForEach(values, id: \.self) { Chip(text: $0) } }
            }
        }
    }
}

struct DayHeading: View {
    var key: String
    var today: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            let rel = DefterFormat.relativeDay(key, today: today)
            Text(DefterFormat.dayTitle(key))
                .font(Theme.dayTitle)
                .foregroundStyle(Theme.ink)
            Text([rel, DefterFormat.weekdayName(key)].compactMap { $0 }.joined(separator: " · "))
                .font(Theme.f(.subheadline)).foregroundStyle(Theme.free)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Bilgi ya da hata durumu: sakin, ortada değil, akışın içinde. Zeminde durur.
struct NoticeView: View {
    var title: String
    var message: String?
    /// Hata iletisi telefonda da gösterilir; açıklama yalnız Mac'te.
    var isError = false
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(title).font(Theme.sectionTitle).foregroundStyle(Theme.ink)
            if let message, isError || Theme.showsExplanations {
                Text(message).font(Theme.ui).foregroundStyle(Theme.free)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.inlineLink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Space.s)
    }
}

/// Akış: satırlar + iç içe kayıtlar. Bugün ve gün sayfası paylaşır.
struct FlowList: View {
    var flow: DayFlow
    /// Gösterilen günün anahtarı.
    var day: String
    var showEntries = true
    var onStay: ((Stay) -> Void)? = nil
    /// Kaydın altına eklenen içerik (Mac: o kayda bağlı fotoğraflar ve bırakma alanı).
    var entryView: ((Entry) -> AnyView)? = nil
    /// Satırın kayıtlarından sonra (Bugün: o saatte çekilmiş, kayda bağlı olmayan fotoğraflar).
    var rowExtra: ((FlowRow) -> AnyView)? = nil

    @ViewBuilder func entry(_ e: Entry) -> some View {
        if let entryView { entryView(e) } else { EntryRow(entry: e) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let rows = flow.rows
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                TimelineRail(node: node(row, last: i == rows.count - 1), isFirst: i == 0, isLast: i == rows.count - 1) {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        switch row.item {
                        case .stay(let s):
                            if let onStay {
                                Button { onStay(s) } label: { StayHeader(stay: s, entryCount: showEntries ? nil : row.entries.count) }
                                    .buttonStyle(.plain)
                                    .accessibilityHint("Yeri adlandır ya da düzelt")
                            } else {
                                StayHeader(stay: s, entryCount: showEntries ? nil : row.entries.count)
                            }
                        case .move(let m):
                            MoveHeader(move: m)
                        }
                        if showEntries {
                            ForEach(row.entries) { entry($0) }
                        }
                        if let rowExtra { rowExtra(row) }
                    }
                }
            }
            if showEntries, !flow.loose.isEmpty {
                Text("Çizelgeye bağlanmamış kayıtlar")
                    .font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                    .padding(.top, Theme.Space.xl)
                ForEach(flow.loose) { entry($0) }
            }
        }
    }

    func node(_ row: FlowRow, last: Bool) -> NodeStyle {
        switch row.item {
        case .move: return .move
        case .stay(let s): return (s.end == nil && last && DayLogic.dayKey(for: Date()) == day) ? .current : .stay
        }
    }
}

// MARK: - Kayıt düzeltme

struct EntryEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var entry: Entry
    @State private var text = ""
    @State private var saving = false
    @State private var askingDiscard = false
    @State private var confirmDelete = false
    @FocusState private var focused: Bool

    var canSave: Bool { !saving && !unchanged && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    func save() {
        saving = true
        Task {
            if await model.editEntry(entry, to: text) { dismiss() }
            saving = false
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                if entry.kind == .voice {
                    Text("Döküm düzeltilir; asıl ses değişmez.")
                        .metaText()
                        .padding(.horizontal, Theme.Space.m)
                }
                TextEditor(text: $text)
                    .journalText()
                    .focused($focused)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, Theme.Space.m)
                // Silme yalnız uzun basışta kalmasın (HIG: gizli hareket tek yol olmaz).
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Kaydı sil", systemImage: "trash")
                }
                .font(Theme.ui)
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ink)
                .frame(minHeight: 44)
                .padding(.horizontal, Theme.Space.m)
                .confirmationDialog("Bu kayıt silinsin mi?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Kaydı sil", role: .destructive) {
                        dismiss()
                        Task { await model.deleteEntry(entry) }
                    }
                    Button("Vazgeç", role: .cancel) {}
                } message: {
                    Text("Hemen \"Geri al\" diyebilirsin.")
                }
            }
            .padding(.top, Theme.Space.m)
            .sheetBackground()
            .navigationTitle(entry.kind == .voice ? "Dökümü düzenle" : "Notu düzenle")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç") { if unchanged { dismiss() } else { askingDiscard = true } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") { save() }
                        .disabled(!canSave)
                }
            }
            .discardGuard(isDirty: !unchanged, asking: $askingDiscard,
                          onSave: canSave ? { save() } : nil, onDiscard: { dismiss() })
            .onAppear { text = entry.body ?? ""; focused = true }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 280)
        #endif
        .sheetChrome()
    }

    var unchanged: Bool { text == (entry.body ?? "") }
}


/// Yatay kaydırılan bir içerik (durak fotoğraf şeridi) parmak altındayken gün kaydırması susar
/// (23 Kas, Osman: fotoğrafları kaydırırken gün geçiyordu).
@MainActor enum DaySwipeGuard {
    static var until = Date.distantPast
    static func hold() { until = Date().addingTimeInterval(0.8) }
}

extension View {
    /// Bu içerikte başlayan yatay sürükleme gün değiştirmez.
    func holdsDaySwipe() -> some View {
        simultaneousGesture(DragGesture(minimumDistance: 1).onChanged { _ in DaySwipeGuard.hold() })
    }

    /// Yana kaydırınca önceki/sonraki gün (Google Maps zaman çizelgesi gibi; Osman, 22 Kas).
    /// Yalnız belirgin yatay harekette çalışır: dikey kaydırmayı bozmaz. Bugünden ileri gitmez.
    func daySwipe(_ day: Binding<String>, today: String) -> some View {
        simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { v in
            let dx = v.translation.width, dy = v.translation.height
            guard abs(dx) > 70, abs(dx) > abs(dy) * 1.8, Date() > DaySwipeGuard.until else { return }
            let next = DayLogic.shift(day.wrappedValue, by: dx > 0 ? -1 : 1)
            if next <= today { withAnimation(.snappy) { day.wrappedValue = next } }
        })
    }
}


#if os(iOS)
import UIKit

/// iOS 26'da ekranın ortasından sağa kaydırmak da "geri" demek; gün kaydırmasıyla çakışır
/// (22 Kas, rota sayfası kapanıyordu). Bu sayfada yalnız içerik hareketi kapanır, kenardan geri kalır.
struct ContentPopBlocker: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { Holder() }
    func updateUIViewController(_ vc: UIViewController, context: Context) {}

    final class Holder: UIViewController {
        private weak var nav: UINavigationController?
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            nav = navigationController
            if #available(iOS 26.0, *) { nav?.interactiveContentPopGestureRecognizer?.isEnabled = false }
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if #available(iOS 26.0, *) { nav?.interactiveContentPopGestureRecognizer?.isEnabled = true }
        }
    }
}
#endif


/// Mesajlardan günlük maddesi Akış'ta (22 Kas): saat · madde, altında hangi sohbetten.
struct MesajMaddeRow: View {
    var madde: MesajMadde
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Image(systemName: "bubble.left").font(Theme.f(.caption)).foregroundStyle(Theme.inkSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(madde.metin).font(Theme.ui).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Text([madde.saat.map { madde.tur == "sonradan" && madde.olaySaati == nil ? "\($0)'de anlattın" : $0 },
                      madde.sohbet].compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.meta).foregroundStyle(Theme.inkSecondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

enum MesajYerlesim {
    /// Gösterilecek maddeler (özet hariç), saate göre.
    static func maddeler(_ day: Day) -> [MesajMadde] {
        day.mesajMaddeleri.filter { $0.madde > 0 }
            .sorted { ($0.olayZamani(gun: day.day) ?? .distantFuture) < ($1.olayZamani(gun: day.day) ?? .distantFuture) }
    }
    /// Durağın aralığına düşen maddeler (aynı yere günde iki gelişte her biri kendi aralığını alır).
    static func durakta(_ list: [MesajMadde], _ s: Stay, gun: String, tum: [Stay]) -> [MesajMadde] {
        list.filter { m in
            guard let t = m.olayZamani(gun: gun) else { return false }
            // Çakışan duraklarda (Google verisi) madde yalnız en son başlayanın altında görünür.
            let sahip = tum.filter { t >= $0.start && t < ($0.end ?? .distantFuture) }.max { $0.start < $1.start }
            return sahip?.id == s.id
        }
    }
    /// Hiçbir durağa düşmeyen ya da saati olmayan maddeler.
    static func duraksiz(_ list: [MesajMadde], _ day: Day) -> [MesajMadde] {
        list.filter { m in
            guard let t = m.olayZamani(gun: day.day) else { return true }
            return !day.stays.contains { t >= $0.start && t < ($0.end ?? .distantFuture) }
        }
    }
    /// Satırın zaman aralığına düşen maddeler.
    static func satirda(_ list: [MesajMadde], _ r: FlowRow, gun: String) -> [MesajMadde] {
        list.filter { m in
            guard let t = m.olayZamani(gun: gun) else { return false }
            return t >= r.item.start && t < (r.item.end ?? .distantFuture)
        }
    }
}


/// Akış'ta harcama satırı (22 Kas): 💳 ad · tutar · saat.
struct HarcamaRow: View {
    var h: Harcama
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Image(systemName: "creditcard").font(Theme.f(.caption)).foregroundStyle(Theme.inkSecondary)
            Text(h.ad).font(Theme.ui).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: Theme.Space.s)
            Text(([h.saat, h.taksit.map { "\($0) taksit" }].compactMap { $0 } + [h.tutarYazi]).joined(separator: " · "))
                .font(Theme.meta).foregroundStyle(Theme.inkSecondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

enum HarcamaYerlesim {
    static func katla(_ s: String) -> String {
        s.replacingOccurrences(of: "İ", with: "i").replacingOccurrences(of: "I", with: "ı").lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }
    /// Harcamanın durağı: saat varsa o anın durağı (çakışanda en son başlayan); yoksa adı tutan durak.
    static func durak(_ h: Harcama, _ day: Day) -> Stay? {
        if let t = h.zaman(gun: day.day) {
            return day.stays.filter { t >= $0.start && t < ($0.end ?? .distantFuture) }.max { $0.start < $1.start }
        }
        // İşyerinin konumu biliniyorsa: o gün ona 300 m'den yakın durak (durak adları çoğu zaman sokak adı).
        if let la = h.lat, let lo = h.lon {
            let yakin = day.stays.map { s in (s, mesafe(la, lo, s.place.lat, s.place.lon)) }
                .filter { $0.1 < 300 }.min { $0.1 < $1.1 }
            if let yakin { return yakin.0 }
        }
        let n = katla(h.ad)
        guard n.count >= 4 else { return nil }
        return day.stays.first { s in
            let y = katla((s.place.name ?? "").components(separatedBy: ",").first ?? "")
            return y.count >= 4 && (y.hasPrefix(String(n.prefix(6))) || n.hasPrefix(String(y.prefix(6))))
        }
    }
    static func mesafe(_ a1: Double, _ o1: Double, _ a2: Double, _ o2: Double) -> Double {
        let r = 6_371_000.0, p = Double.pi / 180
        let x = (o2 - o1) * p * cos((a1 + a2) / 2 * p), y = (a2 - a1) * p
        return sqrt(x * x + y * y) * r
    }
    static func durakta(_ day: Day, _ s: Stay) -> [Harcama] { day.harcamalar.filter { durak($0, day)?.id == s.id } }
    static func satirda(_ day: Day, _ r: FlowRow) -> [Harcama] {
        guard case .stay(let s) = r.item else { return [] }
        return durakta(day, s)
    }
    static func kalan(_ day: Day) -> [Harcama] { day.harcamalar.filter { durak($0, day) == nil } }
    static func toplam(_ day: Day) -> String {
        Harcama(id: "", ad: "", tutar: day.harcamalar.reduce(0) { $0 + $1.tutar }, para: "TRY", kaynak: "").tutarYazi
    }
}

extension Harcama {
    init(id: String, ad: String, tutar: Double, para: String, kaynak: String) {
        self.init(id: id, saat: nil, ad: ad, kategori: nil, grup: nil, tutar: tutar, para: para, taksit: nil, kaynak: kaynak)
    }
}


/// Gün sonunda: durağa yerleşmeyen harcamalar ve günün toplamı.
struct HarcamaOzeti: View {
    var day: Day
    var body: some View {
        let kalan = HarcamaYerlesim.kalan(day)
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack {
                Text("Harcamalar").font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                Spacer()
                Text("Toplam " + HarcamaYerlesim.toplam(day)).font(Theme.meta).foregroundStyle(Theme.inkSecondary).monospacedDigit()
            }
            ForEach(kalan) { HarcamaRow(h: $0) }
        }
        .padding(.top, Theme.Space.s)
    }
}
