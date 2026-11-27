import SwiftUI
import EventKit

// MARK: - Onay kartı

/// Sohbetteki eylem kartı: ne yapılacağını gösterir, alanlar onaydan önce düzenlenebilir.
/// "Ekle" demeden hiçbir şey yazılmaz; yapıldıktan sonra kart sonucu ve "Aç" bağlantısını taşır.
struct MacActionCard: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    var proposed: ProposedAction

    var session: AskSession { model.barAsk }
    var a: IkarusAction { proposed.action }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s + 2) {
            Label(kindTitle, systemImage: symbol)
                .font(Theme.caption).foregroundStyle(Theme.inkSecondary)
            if proposed.state == .pending { editor } else { summary }
            footer
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous).fill(Theme.sunk.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous).strokeBorder(Theme.rule))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(kindTitle): \(a.title)")
    }

    var kindTitle: String {
        switch a.kind {
        case .reminder: "Anımsatıcı"
        case .event: "Takvim olayı"
        case .collectionAdd: "Koleksiyona ekle"
        case .collectionEdit: "Kaydı düzelt"
        case .journalAppend: "Günlüğe ekle · \(a.day.map(DefterFormat.dayTitle) ?? "")"
        }
    }

    var symbol: String {
        switch a.kind {
        case .reminder: "checklist"
        case .event: "calendar.badge.plus"
        case .collectionAdd: "square.grid.2x2"
        case .collectionEdit: "pencil.line"
        case .journalAppend: "text.append"
        }
    }

    func set(_ change: @escaping (inout IkarusAction) -> Void) {
        session.update(proposed.id) { change(&$0.action) }
    }

    // Onaydan önce: alanlar düzenlenebilir.
    @ViewBuilder var editor: some View {
        switch a.kind {
        case .reminder:
            TextField("Başlık", text: Binding(get: { a.title }, set: { v in set { $0.title = v } }))
                .textFieldStyle(.roundedBorder)
            // Anımsatıcılar'daki gibi: zaman varsa seçici + kaldır, yoksa "Zaman ekle".
            HStack(spacing: Theme.Space.s) {
                if let due = a.due {
                    Image(systemName: "clock").foregroundStyle(Theme.inkSecondary).accessibilityHidden(true)
                    DatePicker("Zaman", selection: Binding(get: { due }, set: { v in set { $0.due = v } }))
                        .labelsHidden()
                    Button { set { $0.due = nil } } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(Theme.inkFaint)
                        .help("Zamanı kaldır").accessibilityLabel("Zamanı kaldır")
                } else {
                    Button { set { $0.due = MacActionDefaults.nextHour() } } label: { Label("Zaman ekle", systemImage: "clock") }
                        .buttonStyle(.link).font(Theme.meta)
                }
            }
        case .event:
            TextField("Başlık", text: Binding(get: { a.title }, set: { v in set { $0.title = v } }))
                .textFieldStyle(.roundedBorder)
            let start = a.start ?? MacActionDefaults.nextHour()
            DatePicker("Başlangıç", selection: Binding(get: { start }, set: { v in set { $0.start = v; if let e = $0.end, e <= v { $0.end = nil } } }))
            DatePicker("Bitiş", selection: Binding(get: { a.effectiveEnd ?? start.addingTimeInterval(3600) },
                                                   set: { v in set { $0.end = v } }), in: start...)
            TextField("Yer", text: Binding(get: { a.location ?? "" }, set: { v in set { $0.location = v.isEmpty ? nil : v } }))
                .textFieldStyle(.roundedBorder)
            ActionCalendarPicker(selection: Binding(get: { a.calendarID }, set: { v in set { $0.calendarID = v } }))
        case .collectionAdd:
            Picker("Koleksiyon", selection: Binding(get: { a.collection ?? "" }, set: { v in set { $0.collection = v } })) {
                ForEach(MacActionDefaults.writable(model), id: \.0) { Text($0.1).tag($0.0) }
            }
            TextField("Ad", text: Binding(get: { a.title }, set: { v in set { $0.title = v } }))
                .textFieldStyle(.roundedBorder)
            if let f = a.fields, !f.isEmpty {
                FlowLayout(spacing: Theme.Space.xs) {
                    ForEach(f.sorted(by: { $0.key < $1.key }), id: \.key) { Chip(text: "\($0.key): \($0.value)") }
                }
            }
        case .collectionEdit:
            ForEach(a.changes ?? [], id: \.key) { c in
                Text("\(c.label): \(c.from.isEmpty ? "boş" : c.from) → \(c.to.isEmpty ? "boş" : c.to)")
                    .font(Theme.ui).foregroundStyle(Theme.ink)
            }
        case .journalAppend:
            Text("Günlüğün sonuna eklenir; yazdıklarının üzerine yazılmaz.")
                .font(Theme.caption).foregroundStyle(Theme.inkSecondary)
            TextEditor(text: Binding(get: { a.body ?? "" }, set: { v in set { $0.body = v } }))
                .font(Theme.journal)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 90, maxHeight: 220)
                .padding(Theme.Space.xs)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.sheet))
        }
    }

    // Onaydan sonra: özet.
    @ViewBuilder var summary: some View {
        switch a.kind {
        case .journalAppend:
            Text(a.body ?? "").font(Theme.journal).foregroundStyle(Theme.ink).lineLimit(4)
        default:
            VStack(alignment: .leading, spacing: 2) {
                Text(a.title).font(Theme.ui.weight(.medium)).foregroundStyle(Theme.ink)
                if let when = whenText { Text(when).font(Theme.meta).foregroundStyle(Theme.inkSecondary) }
                if let loc = a.location, a.kind == .event { Text(loc).font(Theme.meta).foregroundStyle(Theme.inkSecondary) }
            }
        }
    }

    var whenText: String? {
        let f = Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "tr_TR"))
        switch a.kind {
        case .reminder: return a.due.map { $0.formatted(f) }
        case .event: return a.start.map { $0.formatted(f) + (a.effectiveEnd.map { " – " + $0.formatted(date: .omitted, time: .shortened) } ?? "") }
        case .collectionAdd, .collectionEdit: return a.collection.map { IkarusActions.label($0, model) }
        case .journalAppend: return nil
        }
    }

    @ViewBuilder var footer: some View {
        switch proposed.state {
        case .pending:
            HStack {
                Button("Vazgeç") { session.update(proposed.id) { $0.state = .dismissed } }
                Spacer()
                Button(a.kind == .journalAppend ? "Günlüğe ekle" : "Ekle") { run() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!a.isComplete)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        case .working:
            HStack(spacing: Theme.Space.s) { ProgressView().controlSize(.small); Text("Ekleniyor…").font(Theme.meta) }
        case .done(let m):
            HStack(spacing: Theme.Space.s) {
                Label(m, systemImage: "checkmark.circle.fill").font(Theme.meta).foregroundStyle(Theme.accent)
                Spacer()
                if let open = openAction { Button("Aç", action: open).buttonStyle(.link).font(Theme.meta) }
            }
        case .dismissed:
            Text("Vazgeçildi").font(Theme.meta).foregroundStyle(Theme.inkFaint)
        case .failed(let m):
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Label(m, systemImage: "exclamationmark.triangle").font(Theme.meta).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Tekrar dene") { session.update(proposed.id) { $0.state = .pending } }.controlSize(.small)
            }
        }
    }

    var openAction: (() -> Void)? {
        switch a.kind {
        case .collectionAdd, .collectionEdit: a.collection.map { key in { nav.openCollection(key) } }
        case .journalAppend: a.day.map { d in { nav.openDay(d) } }
        default: nil
        }
    }

    func run() {
        let action = a
        session.update(proposed.id) { $0.state = .working }
        Task {
            do {
                let msg = try await IkarusActions.perform(action, model: model)
                session.update(proposed.id) { $0.state = .done(msg) }
            } catch {
                session.update(proposed.id) { $0.state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
            }
        }
    }
}

@MainActor
enum MacActionDefaults {
    /// Bir sonraki tam saat (olay ve anımsatıcı için varsayılan).
    static func nextHour(_ now: Date = Date()) -> Date {
        let cal = Calendar.current
        let h = cal.dateInterval(of: .hour, for: now)?.start ?? now
        return h.addingTimeInterval(3600)
    }

    /// Yazılabilen koleksiyonlar (anahtar, ad): Kitaplar, Filmler, Şiirler. Sunucu da yalnız bunları kabul eder.
    static func writable(_ model: AppModel) -> [(String, String)] {
        let keys = ["kitaplar", "filmler", "siirler"]
        return keys.map { ($0, IkarusActions.label($0, model)) }
    }
}
