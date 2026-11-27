#if os(iOS)
import SwiftUI
import UIKit

/// Bugün'de "Günün devamı": kalan dersler/etkinlikler ve vadesi gelen anımsatıcılar.
/// Salt-okunur; veri cihazda EventKit'ten gelir, sunucuya gitmez (bkz. `AgendaService`).
struct AgendaSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let a = model.agenda
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeading("Günün devamı")

            if !a.events.isEmpty || !a.reminders.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(a.events.enumerated()), id: \.element.id) { i, e in
                        if i > 0 { RowDivider() }
                        AgendaEventRow(event: e)
                    }
                    ForEach(Array(a.reminders.enumerated()), id: \.element.id) { i, r in
                        if i > 0 || !a.events.isEmpty { RowDivider() }
                        AgendaReminderRow(reminder: r)
                    }
                }
                .card()
            } else if a.eventAccess == .granted || a.reminderAccess == .granted {
                Text(emptyText(a)).font(Theme.ui).foregroundStyle(Theme.free).padding(.horizontal, 2)
            }

            // İzin bağlamında istenir: satıra dokununca. Reddedilmişse Ayarlar'a götürür.
            if a.eventAccess != .granted || a.reminderAccess != .granted {
                VStack(spacing: 0) {
                    if a.eventAccess != .granted {
                        AccessRow(symbol: "calendar", title: "Takvimdeki dersleri göster",
                                  denied: a.eventAccess == .denied) { await a.requestEvents() }
                    }
                    if a.eventAccess != .granted, a.reminderAccess != .granted { RowDivider() }
                    if a.reminderAccess != .granted {
                        AccessRow(symbol: "checklist", title: "Anımsatıcıları göster",
                                  denied: a.reminderAccess == .denied) { await a.requestReminders() }
                    }
                }
                .card()
            }
        }
        .task(id: model.todayKey) { await reload() }
        .onChange(of: phase) { _, p in if p == .active { Task { await reload() } } }
        .onChange(of: model.demoMode) { Task { await reload() } }
    }

    private func emptyText(_ a: AgendaService) -> String {
        switch (a.eventAccess == .granted, a.reminderAccess == .granted) {
        case (true, true): "Bugün başka etkinlik ya da anımsatıcı yok."
        case (true, false): "Bugün başka etkinlik yok."
        default: "Vadesi gelen anımsatıcı yok."
        }
    }

    private func reload() async {
        await model.agenda.refresh(demo: model.demoMode, dayEnd: DayLogic.end(of: model.todayKey))
    }
}

/// Geçmiş günde "O gün": o günün takvim etkinlikleri (Ö5, 22 Kas). Salt-okunur.
struct PastAgendaSection: View {
    @Environment(AppModel.self) private var model
    var key: String
    @State private var store = MacCalendarStore()

    var body: some View {
        let events = store.visible(key)
        Group {
            if !events.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionHeading("O gün")
                    VStack(spacing: 0) {
                        ForEach(Array(events.enumerated()), id: \.element.id) { i, e in
                            if i > 0 { RowDivider() }
                            AgendaEventRow(event: e)
                        }
                    }
                    .card()
                }
            }
        }
        .task(id: key) { await store.load(from: key, to: key, demo: model.demoMode) }
    }
}

/// Takvim listesi satırı: solda saatler, takvim renginde çubuk, başlık ve yer.
struct AgendaEventRow: View {
    var event: AgendaEvent
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 48

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.m) {
            VStack(alignment: .trailing, spacing: 2) {
                if event.isAllDay {
                    Text("Tüm gün").font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                } else {
                    Text(ongoing ? "Şimdi" : DefterFormat.clock(event.start))
                        .font(Theme.meta.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(DefterFormat.clock(event.end)).font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                }
            }
            .frame(width: timeWidth, alignment: .trailing)
            RoundedRectangle(cornerRadius: 2).fill(barColor).frame(width: 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(Theme.placeName).foregroundStyle(Theme.ink).lineLimit(2)
                if let loc = event.location {
                    Text(loc).font(Theme.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.cardPad)
        .padding(.vertical, Theme.Space.m)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(a11y)
    }

    var ongoing: Bool { event.start <= Date() }
    var barColor: Color {
        guard let c = event.color, c.count == 3 else { return Theme.accentFill }
        return Color(.sRGB, red: c[0], green: c[1], blue: c[2])
    }
    var a11y: String {
        let time = event.isAllDay ? "tüm gün" : DefterFormat.range(event.start, event.end)
        return [event.title, time, event.location].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Anımsatıcı satırı: salt-okunur (tamamlama Anımsatıcılar'da).
struct AgendaReminderRow: View {
    var reminder: AgendaReminder

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "circle").font(Theme.f(.title3)).foregroundStyle(Theme.inkFaint)
                .accessibilityHidden(true)
            Text(reminder.title).font(Theme.ui).foregroundStyle(Theme.ink).lineLimit(2)
            Spacer(minLength: Theme.Space.s)
            Label(dueText, systemImage: reminder.overdue ? "exclamationmark.circle" : "clock")
                .labelStyle(.titleAndIcon)
                .font(Theme.meta)
                .foregroundStyle(reminder.overdue ? Theme.record : Theme.inkSecondary)
        }
        .padding(.horizontal, Theme.cardPad)
        .padding(.vertical, Theme.Space.m)
        .accessibilityElement(children: .combine)
    }

    var dueText: String {
        guard let due = reminder.due else { return "" }
        if reminder.overdue && !Calendar.current.isDateInToday(due) {
            let f = DateFormatter(); f.locale = Locale(identifier: "tr_TR"); f.dateFormat = "d MMM"
            return "Gecikti · " + f.string(from: due)
        }
        if reminder.hasTime { return (reminder.overdue ? "Gecikti · " : "") + DefterFormat.clock(due) }
        return "Bugün"
    }
}

/// Küçük izin satırı: izin sorulmamışsa sorar, reddedilmişse Ayarlar'ı açar.
struct AccessRow: View {
    var symbol: String
    var title: String
    var denied: Bool
    var request: () async -> Bool

    var body: some View {
        Button {
            if denied { openSettings() } else { Task { _ = await request() } }
        } label: {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: symbol).frame(width: 24).foregroundStyle(Theme.inkSecondary)
                Text(denied ? "\(title): erişim kapalı" : title).foregroundStyle(Theme.ink)
                Spacer(minLength: Theme.Space.s)
                Text(denied ? "Ayarlar" : "İzin ver").fontWeight(.medium).foregroundStyle(Theme.accent)
            }
            .font(Theme.f(.subheadline))
            .padding(.horizontal, Theme.cardPad)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}
#endif
