#if os(iOS)
import SwiftUI

/// Telefonda iş kartı (Mac'teki onay kartının karşılığı): ne yapılacağını gösterir, alanlar onaydan
/// önce düzenlenebilir; "Ekle" demeden hiçbir şey yazılmaz. Olay Google "Kişisel" takvimine gider
/// (Apple Takvim'de anında, Google'a Apple'ın kendi senkronuyla).
struct PhoneActionCard: View {
    @Environment(AppModel.self) private var model
    var proposed: ProposedAction
    var session: AskSession
    @State private var editing = false

    var a: IkarusAction { proposed.action }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: symbol).font(Theme.f(.callout).weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 30, height: 30)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(kindTitle).font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                    Text(a.kind == .journalAppend ? (a.title.isEmpty ? "Günlüğe ek" : a.title) : a.title)
                        .font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            if let when = whenText { Label(when, systemImage: "clock").font(Theme.meta).foregroundStyle(Theme.ink2) }
            if let loc = a.location, a.kind == .event, !loc.isEmpty {
                Label(loc, systemImage: "mappin.and.ellipse").font(Theme.meta).foregroundStyle(Theme.ink2).lineLimit(2)
            }
            if a.kind == .collectionEdit, let changes = a.changes {
                // Ne neye dönüşecek: eski değer soluk ve üstü çizili, yenisi koyu.
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    ForEach(changes, id: \.key) { c in
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                            Text(c.label).font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                                .frame(width: 84, alignment: .leading)
                            Text(c.from.isEmpty ? "boş" : c.from).font(Theme.meta).foregroundStyle(Theme.inkFaint)
                                .strikethrough(!c.from.isEmpty, color: Theme.inkFaint)
                            Image(systemName: "arrow.right").font(Theme.f(.caption2)).foregroundStyle(Theme.inkFaint)
                            Text(c.to.isEmpty ? "boş" : c.to).font(Theme.meta.weight(.semibold)).foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if a.kind == .journalAppend, let b = a.body {
                Text(b).font(Theme.f(.subheadline)).foregroundStyle(Theme.ink2).lineLimit(4)
            }
            footer
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.sunk))
        .sheet(isPresented: $editing) { PhoneActionEditor(proposed: proposed, session: session) }
        .accessibilityElement(children: .contain)
    }

    var kindTitle: String {
        switch a.kind {
        case .reminder: "Anımsatıcı"
        case .event: "Takvim olayı"
        case .collectionAdd: "Koleksiyona ekle · " + IkarusActions.label(a.collection ?? "", model)
        case .collectionEdit: "Kaydı düzelt · " + IkarusActions.label(a.collection ?? "", model)
        case .journalAppend: a.day == model.todayKey ? "Bugünün akışına ekle" : "Günlüğe ekle · \(a.day.map(DefterFormat.dayTitle) ?? "")"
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

    var whenText: String? {
        let f = Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "tr_TR"))
        switch a.kind {
        case .reminder: return a.due.map { $0.formatted(f) }
        case .event where a.allDay == true:
            return a.start.map { $0.formatted(.dateTime.day().month(.abbreviated).weekday(.abbreviated).locale(Locale(identifier: "tr_TR"))) + " · tüm gün" }
        case .event: return a.start.map { $0.formatted(f) + (a.end != nil ? (a.effectiveEnd.map { " – " + $0.formatted(date: .omitted, time: .shortened) } ?? "") : "") }
        default: return nil
        }
    }

    @ViewBuilder var footer: some View {
        switch proposed.state {
        case .pending:
            HStack(spacing: Theme.Space.s) {
                Button("Vazgeç") { session.update(proposed.id) { $0.state = .dismissed } }
                    .buttonStyle(.blockSecondary)
                if a.kind != .collectionEdit {
                    Button("Düzenle") { editing = true }
                        .buttonStyle(.blockSecondary)
                }
                Button(a.kind == .collectionEdit ? "Uygula" : "Ekle") { run() }
                    .buttonStyle(.block)
                    .disabled(!a.isComplete)
            }
            .padding(.top, Theme.Space.xs)
        case .working:
            HStack(spacing: Theme.Space.s) { ProgressView(); Text(a.kind == .collectionEdit ? "Düzeltiliyor…" : "Ekleniyor…").font(Theme.meta).foregroundStyle(Theme.inkSecondary) }
        case .done(let m):
            Label(m, systemImage: "checkmark.circle.fill").font(Theme.meta.weight(.semibold)).foregroundStyle(Theme.accent)
        case .dismissed:
            EmptyView()
        case .failed(let m):
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Label(m, systemImage: "exclamationmark.triangle").font(Theme.meta).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Tekrar dene") { session.update(proposed.id) { $0.state = .pending } }.buttonStyle(.inlineLink)
            }
        }
    }

    func run() {
        let action = a
        session.update(proposed.id) { $0.state = .working }
        Task {
            do {
                let msg = try await IkarusActions.perform(action, model: model)
                Haptics.start()
                session.update(proposed.id) { $0.state = .done(msg) }
            } catch {
                session.update(proposed.id) { $0.state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
            }
        }
    }
}

/// Kartın alanlarını onaydan önce düzenleme sayfası.
struct PhoneActionEditor: View {
    @Environment(\.dismiss) private var dismiss
    var proposed: ProposedAction
    var session: AskSession

    var a: IkarusAction { session.messages.flatMap(\.actions).first { $0.id == proposed.id }?.action ?? proposed.action }
    func set(_ change: @escaping (inout IkarusAction) -> Void) { session.update(proposed.id) { change(&$0.action) } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Başlık", text: Binding(get: { a.title }, set: { v in set { $0.title = v } }))
                }
                switch a.kind {
                case .event:
                    Section {
                        let start = a.start ?? Date()
                        DatePicker("Başlangıç", selection: Binding(get: { start }, set: { v in set { $0.start = v; if let e = $0.end, e <= v { $0.end = nil } } }))
                        DatePicker("Bitiş", selection: Binding(get: { a.effectiveEnd ?? start.addingTimeInterval(3600) },
                                                               set: { v in set { $0.end = v } }), in: start...)
                        TextField("Yer", text: Binding(get: { a.location ?? "" }, set: { v in set { $0.location = v.isEmpty ? nil : v } }))
                    }
                    Section { ActionCalendarPicker(selection: Binding(get: { a.calendarID }, set: { v in set { $0.calendarID = v } })) }
                        footer: { Text("Apple Takvim'de hemen görünür; Google takvimiyse Google'a da kendiliğinden gider.") }
                case .reminder:
                    Section {
                        if let due = a.due {
                            DatePicker("Zaman", selection: Binding(get: { due }, set: { v in set { $0.due = v } }))
                            Button("Zamanı kaldır", role: .destructive) { set { $0.due = nil } }
                        } else {
                            Button("Zaman ekle") { set { $0.due = Date().addingTimeInterval(3600) } }
                        }
                    }
                case .journalAppend:
                    Section {
                        TextEditor(text: Binding(get: { a.body ?? "" }, set: { v in set { $0.body = v } }))
                            .frame(minHeight: 160)
                    } footer: { Text("Günlüğün sonuna eklenir; yazdıklarının üzerine yazılmaz.") }
                case .collectionAdd, .collectionEdit:
                    EmptyView()
                }
            }
            .navigationTitle("Düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
#endif
