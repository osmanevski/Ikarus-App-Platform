import SwiftUI

// MARK: - Gün belgesi (v1.3): Osman'ın serbest metni, doğrudan yazılır, kendiliğinden kaydolur

struct DayDocSection: View {
    @Environment(AppModel.self) private var model
    var key: String
    @Binding var editing: Bool
    @FocusState private var focused: Bool

    var body: some View {
        let ed = model.docEditor(key)
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeading(title: "Günlük") {
                SaveStateLabel(state: ed.state)
                if editing {
                    Button("Bitti") { finish(ed) }.buttonStyle(.inlineLink).fontWeight(.semibold)
                } else {
                    Button("Düzenle") { editing = true }.buttonStyle(.inlineLink)
                }
            }
            Group {
                if editing {
                    TextField("Bugün neler oldu?", text: Binding(get: { ed.text }, set: { ed.edit($0) }), axis: .vertical)
                        .journalText()
                        .lineLimit(8...)
                        .focused($focused)
                        .textFieldStyle(.plain)
                        .onAppear { focused = true }
                        #if os(iOS)
                        // Klavyenin üstünde her zaman bir kapatma düğmesi (Osman, 20 Kas: "klavye kapatılmıyor").
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button("Bitti") { finish(ed) }.fontWeight(.semibold)
                            }
                        }
                        #endif
                } else if ed.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button { editing = true } label: {
                        Text("Bu güne bir şey yaz…")
                            .font(Theme.journal)
                            .foregroundStyle(Theme.inkSecondary)
                            .frame(maxWidth: .infinity, minHeight: 22, alignment: .topLeading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    MarkdownView(source: ed.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        #if os(iOS)
                        .simultaneousGesture(TapGesture().onEnded { editing = true })
                        .accessibilityHint("Düzenlemek için dokun")
                        #else
                        // Tek tıklama metin seçimi içindir; düzenleme çift tıklamayla (HIG: hassas seçim).
                        .simultaneousGesture(TapGesture(count: 2).onEnded { editing = true })
                        .accessibilityHint("Düzenlemek için çift tıkla")
                        #endif
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { editing = true }
                }
            }
            .cardPadded()
            if case .conflict(let m) = ed.state {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text(m).font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                    HStack {
                        Button("Benimki kalsın") { Task { await ed.overwriteServer() } }
                        Button("Sunucudakini al") { Task { await ed.discardLocal() } }
                    }
                    .buttonStyle(.bordered)
                }
                .cardPadded()
            }
        }
        .onDisappear { Task { await ed.flush() } }
    }

    func finish(_ ed: DocEditor) {
        focused = false
        editing = false
        Task { await ed.flush() }
    }
}

struct SaveStateLabel: View {
    var state: DocEditor.State
    var body: some View {
        switch state {
        case .clean: EmptyView()
        case .dirty: Text("yazılıyor…").font(Theme.meta).foregroundStyle(Theme.free)
        case .saving: Text("kaydediliyor…").font(Theme.meta).foregroundStyle(Theme.free)
        case .saved: Label("kaydedildi", systemImage: "checkmark").labelStyle(.titleAndIcon).font(Theme.meta).foregroundStyle(Theme.free)
        case .conflict: Label("çakışma", systemImage: "exclamationmark.triangle").labelStyle(.titleAndIcon).font(Theme.meta).foregroundStyle(Theme.ink)
        case .failed(let m): Label("kaydedilemedi", systemImage: "exclamationmark.circle").labelStyle(.titleAndIcon).font(Theme.meta).foregroundStyle(Theme.ink).help(m).accessibilityHint(m)
        }
    }
}

// MARK: - Gün menüsü: sürümler, silme

struct DayMenu: View {
    @Environment(AppModel.self) private var model
    var key: String
    @State private var confirmDelete = false
    @State private var showVersions = false

    var body: some View {
        Menu {
            Button { showVersions = true } label: { Label("Önceki sürümler", systemImage: "clock.arrow.circlepath") }
            Button(role: .destructive) { confirmDelete = true } label: { Label("Günü sil", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Gün seçenekleri")
        .confirmationDialog("\(DefterFormat.dayTitle(key)) silinsin mi?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Günü ve kayıtlarını sil", role: .destructive) { Task { await model.deleteDay(key) } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Yazı ve o güne ait kayıt kartları silinir. Hemen \"Geri al\" diyebilirsin; sonra da önceki sürümlerden ve yedekten döner.")
        }
        .sheet(isPresented: $showVersions) { VersionsSheet(key: key) }
    }
}

struct VersionsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var key: String
    @State private var versions: [DocVersion]?
    @State private var error: String?
    @State private var pick: DocVersion?

    var body: some View {
        NavigationStack {
            List {
                if let versions {
                    if versions.isEmpty {
                        NoticeView(title: "Önceki sürüm yok", message: "Bu gün henüz değiştirilmedi.")
                    }
                    ForEach(versions) { v in
                        Button { pick = v } label: {
                            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                HStack {
                                    Text("Sürüm \(v.version)").font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                                    Spacer()
                                    Text(Self.when(v.savedAt)).metaText()
                                }
                                Text(Self.reason(v.reason)).metaText()
                                Text(v.preview.isEmpty ? "(boş)" : v.preview).font(Theme.journal)
                                    .foregroundStyle(Theme.inkSecondary).lineLimit(3)
                            }
                        }
                        .buttonStyle(.plain)
                        .formRowBackground()
                    }
                } else if let error {
                    NoticeView(title: "Yüklenemedi", message: error, isError: true)
                } else {
                    ProgressView()
                }
            }
            .cardListStyle()
            .sheetBackground()
            .navigationTitle("Önceki sürümler")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } } }
            .confirmationDialog("Sürüm \(pick?.version ?? 0)'e dönülsün mü?", isPresented: Binding(get: { pick != nil }, set: { if !$0 { pick = nil } }),
                                titleVisibility: .visible) {
                Button("Bu sürüme dön") {
                    if let v = pick { Task { await model.restoreVersion(key, v.version); dismiss() } }
                }
                Button("Vazgeç", role: .cancel) { pick = nil }
            } message: { Text("Şimdiki metin de bir sürüm olarak saklanır; istersen ona da dönebilirsin.") }
            .task {
                do { versions = try await model.api?.docVersions(key) ?? [] }
                catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
            }
        }
        .sheetChrome()
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }

    static func when(_ iso: String) -> String {
        guard let d = ISO8601DateFormatter.flexible(iso) else { return "" }
        let f = DateFormatter(); f.locale = Locale(identifier: "tr_TR"); f.timeZone = DayLogic.timeZone
        f.dateFormat = "d MMM HH:mm"
        return f.string(from: d)
    }

    static func reason(_ r: String) -> String {
        switch r {
        case "duzenleme": "düzenlemeden önce"
        case "silme": "silinmeden önce"
        case "geri-donus": "geri dönüşten önce"
        default: r
        }
    }
}

extension ISO8601DateFormatter {
    static func flexible(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

// MARK: - Takvim (Günlük sekmesi)

/// Kart içine konur (iç boşluğu çağıran verir).
/// Takvimde hangi günler işaretlenir: günlüğü olanlar ya da konum verisi olanlar.
enum CalendarMarks { case journal, location }

struct MonthCalendar: View {
    @Environment(AppModel.self) private var model
    var selected: String
    var marksKind: CalendarMarks = .journal
    /// Takvim'den açılınca ileriki aylar ve günler de seçilir (etkinlikler); Günlük'te kapalı.
    var allowsFuture = false
    var onSelect: (String) -> Void
    @State private var month: String = ""          // "YYYY-MM"
    @State private var marks: [String: JournalDay] = [:]
    @State private var locationDays: Set<String> = []
    @State private var error: String?
    /// Konum geçmişinin başladığı yıl (Google zaman çizelgesi 2015'ten).
    static let firstYear = 2015

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            // Sistem tarih seçicisinin düzeni: ay ve yıl solda (menü), önceki/sonraki sağda.
            HStack(spacing: 0) {
                // Başlığa basınca yıl/ay seç: birkaç gün değil, yıllar öncesine tek dokunuş.
                Menu {
                    ForEach(years, id: \.self) { y in
                        Menu(String(y)) {
                            ForEach(1...12, id: \.self) { m in
                                let key = String(format: "%04d-%02d", y, m)
                                if allowsFuture || key <= String(model.todayKey.prefix(7)) {
                                    Button(DefterFormat.monthTitle(key + "-01")) { month = key }
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(DefterFormat.monthTitle(month + "-01")).font(Theme.f(.body).weight(.semibold)).foregroundStyle(Theme.ink)
                        Image(systemName: "chevron.right").font(Theme.f(.footnote).weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Ay ve yıl seç")
                Spacer()
                Button { shift(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Önceki ay")
                Button { shift(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Sonraki ay")
                .disabled(!allowsFuture && month >= String(model.todayKey.prefix(7)))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .font(Theme.f(.body).weight(.semibold))

            let cols = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
            LazyVGrid(columns: cols, spacing: 0) {
                ForEach(WeekStrip.letters, id: \.self) {
                    Text($0).font(Theme.f(.caption2).weight(.medium)).foregroundStyle(Theme.inkSecondary)
                        .padding(.bottom, Theme.Space.xs)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day { cell(day) } else { Color.clear.frame(height: 44) }
                }
            }
            if let error { Label(error, systemImage: "exclamationmark.circle").font(Theme.meta).foregroundStyle(Theme.ink) }
        }
        .onAppear { if month.isEmpty { month = String(selected.prefix(7)) } }
        .task(id: month) { await load() }
    }

    var years: [Int] {
        let now = Int(model.todayKey.prefix(4)) ?? Self.firstYear
        return Array((Self.firstYear...(allowsFuture ? now + 1 : now)).reversed())
    }

    func cell(_ day: String) -> some View {
        let m: JournalDay? = marksKind == .journal ? marks[day]
            : (locationDays.contains(day) ? JournalDay(day: day, ozet: nil, kisiler: [], yerler: [], etiketler: [], sources: [], entryCount: 0) : nil)
        let isToday = day == model.todayKey
        let isSelected = day == selected
        let future = day > model.todayKey
        return Button { onSelect(day) } label: {
            // Takvim alışkanlığı: seçili = dolu daire (bugünse bugün kırmızısı, değilse mürekkep),
            // bugün = kırmızı rakam, kayıt = rakamın altında nokta.
            VStack(spacing: 1) {
                Text(String(Int(day.suffix(2)) ?? 0))
                    .font(Theme.f(.body).monospacedDigit().weight(isToday || isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? (isToday ? Color.white : Theme.onInk)
                                     : (isToday ? Theme.today : (future ? Theme.inkFaint : Theme.ink)))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(isSelected ? (isToday ? Theme.today : Theme.ink) : Color.clear))
                Circle().fill(m == nil ? Color.clear : Theme.inkFaint)
                    .frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(future && !allowsFuture)
        .accessibilityLabel(DefterFormat.dayTitle(day) + (isToday ? ", bugün" : "") + (m != nil ? (marksKind == .journal ? ", yazı var" : ", konum var") : ""))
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
        do {
            switch marksKind {
            case .journal:
                let days = try await api.journal(from: month + "-01", to: last, q: nil)
                marks = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
            case .location:
                locationDays = Set(try await api.locationDays(from: month + "-01", to: last))
            }
            error = nil
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
