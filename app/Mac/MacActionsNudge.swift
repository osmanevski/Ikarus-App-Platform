import SwiftUI

// MARK: - Kendiliğinden öneri
//
// Sabah özeti ve akşam "günü kapatalım mı": bildirim değil, İkarus bölmesinin başında kart.
// Zamanı gelen öneri günde bir kez bölmeyi kendiliğinden açar (uygulama öne gelince); Osman
// kabul ederse soru İkarus'a gider, "Şimdi değil" derse o gün o öneri bir daha çıkmaz.

@MainActor
enum MacNudge {
    static let tz = TimeZone(identifier: "Europe/Istanbul")!

    static func hour(_ now: Date = Date()) -> Int {
        if let h = AppModel.arg("-nudgeHour").flatMap(Int.init) { return h }   // ekran görüntüsü için
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        return cal.component(.hour, from: now)
    }

    static func key(_ kind: String, _ day: String) -> String { "ikarus.nudge.\(kind).\(day)" }

    static func dismissed(_ day: String) -> Set<IkarusNudge> {
        Set((UserDefaults.standard.stringArray(forKey: key("kapandi", day)) ?? []).compactMap(IkarusNudge.init(rawValue:)))
    }

    static func dismiss(_ n: IkarusNudge, _ day: String) {
        var s = UserDefaults.standard.stringArray(forKey: key("kapandi", day)) ?? []
        if !s.contains(n.rawValue) { s.append(n.rawValue) }
        UserDefaults.standard.set(s, forKey: key("kapandi", day))
    }

    /// Günlük yüklenmeden "boş" denmez: bilinmeyen gün akşam kartı çıkarmaz.
    static func current(_ model: AppModel, now: Date = Date()) -> IkarusNudge? {
        let day = model.todayKey
        let loaded = model.days[day] != nil
        let empty = loaded && model.docEditor(day).text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return IkarusNudge.due(hour: hour(now), docEmpty: empty, dismissed: dismissed(day))
    }

    /// Uygulama öne gelince: zamanı gelen öneri bugün henüz gösterilmediyse bölmeyi bir kez açar.
    static func openIfDue(model: AppModel, nav: MacNav) async {
        let day = model.todayKey
        if model.days[day] == nil { await model.load(day) }
        guard let n = current(model) else { return }
        let shown = key("gosterildi", day)
        var s = UserDefaults.standard.stringArray(forKey: shown) ?? []
        guard !s.contains(n.rawValue) else { return }
        s.append(n.rawValue)
        UserDefaults.standard.set(s, forKey: shown)
        nav.askOpen = true
    }
}

/// Bölmenin başındaki öneri kartı. Dakikada bir yeniden bakar (saat 11'de sabah kartı kalkar).
struct MacNudgeCard: View {
    @Environment(AppModel.self) private var model
    @State private var closed: Set<IkarusNudge> = []

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            if let n = MacNudge.current(model, now: ctx.date), !closed.contains(n), !model.barAsk.asking {
                card(n)
            }
        }
    }

    func card(_ n: IkarusNudge) -> some View {
        let entries = model.days[model.todayKey]?.entries.count ?? 0
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            Label(n.title, systemImage: n == .morning ? "sun.horizon" : "moon.stars")
                .font(Theme.sectionTitle).foregroundStyle(Theme.ink)
            Text(n.message(entries: entries))
                .font(Theme.ui).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Şimdi değil") { close(n) }
                Spacer()
                Button(n.accept) {
                    close(n)
                    model.barAsk.send(n.question, api: model.api, model: model.askModel, day: model.todayKey)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous).fill(Theme.accentSoft))
        .accessibilityElement(children: .contain)
    }

    func close(_ n: IkarusNudge) {
        closed.insert(n)
        MacNudge.dismiss(n, model.todayKey)
    }
}
