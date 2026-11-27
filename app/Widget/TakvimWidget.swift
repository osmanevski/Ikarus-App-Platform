import WidgetKit
import SwiftUI
import EventKit

/// Takvim (Osman, 25 Kas 2026: "bu renk paletinde bir takvim widget'ımız olabilir"): bugünün tarihi,
/// kalan etkinlikleri ve sonraki günler. Etkinlikler telefondaki Takvim'den (EventKit) okunur;
/// izin İkarus'un izni, hiçbir şey sunucuya gitmez.
struct IkarusTakvim: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "IkarusTakvim", provider: TakvimProvider()) { e in
            TakvimView(entry: e)
                .containerBackground(for: .widget) { WidgetZemin() }
                .widgetURL(URL(string: "ikarus://takvim")!)
        }
        .configurationDisplayName("Takvim")
        .description("Bugün ve önümüzdeki günlerin etkinlikleri.")
        // Yalnız geniş (Osman, 25 Kas: "takvimi daraltmak yerine" not 2×2'de).
        .supportedFamilies([.systemMedium])
    }
}

struct Etkinlik: Hashable {
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var color: Color
}

struct TakvimEntry: TimelineEntry {
    var date: Date
    var events: [Etkinlik]
    var izinYok = false
}

struct TakvimProvider: TimelineProvider {
    func placeholder(in context: Context) -> TakvimEntry { Self.ornek() }
    func getSnapshot(in context: Context, completion: @escaping (TakvimEntry) -> Void) {
        let e = load(Date())
        completion(context.isPreview && e.events.isEmpty ? Self.ornek() : e)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TakvimEntry>) -> Void) {
        let now = Date()
        let e = load(now)
        // Bir etkinlik bitince ya da başlayınca, en geç yarım saatte, gece yarısında mutlaka tazelenir.
        let cal = Calendar.current
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
        let edges = e.events.flatMap { [$0.start, $0.end] }.filter { $0 > now }
        let next = ([midnight, now.addingTimeInterval(30 * 60)] + edges).min()!
        completion(Timeline(entries: [e], policy: .after(next)))
    }

    func load(_ now: Date) -> TakvimEntry {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return TakvimEntry(date: now, events: [], izinYok: true)
        }
        let store = EKEventStore()
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 7, to: cal.startOfDay(for: now))!
        let list = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { $0.status != .canceled && $0.endDate > now }
            .sorted { ($0.startDate, $0.isAllDay ? 0 : 1) < ($1.startDate, $1.isAllDay ? 0 : 1) }
            .prefix(12)
            .map { e in
                Etkinlik(title: e.title?.isEmpty == false ? e.title! : "Adsız etkinlik",
                         start: e.startDate, end: e.endDate, allDay: e.isAllDay,
                         color: e.calendar.cgColor.map { Color(cgColor: $0) } ?? Color("AccentColor"))
            }
        return TakvimEntry(date: now, events: Array(list))
    }

    static func ornek() -> TakvimEntry {
        let cal = Calendar.current
        let t = cal.startOfDay(for: Date())
        func at(_ d: Int, _ h: Int, _ m: Int) -> Date { cal.date(byAdding: .minute, value: d * 1440 + h * 60 + m, to: t)! }
        return TakvimEntry(date: Date(), events: [
            Etkinlik(title: "Fizik I", start: at(1, 9, 25), end: at(1, 12, 0), allDay: false, color: .red),
            Etkinlik(title: "Matematik II", start: at(1, 15, 30), end: at(1, 17, 10), allDay: false, color: .red),
            Etkinlik(title: "Proje teslimi", start: at(2, 10, 0), end: at(2, 11, 0), allDay: false, color: .orange)])
    }
}

struct TakvimView: View {
    var entry: TakvimEntry
    @Environment(\.widgetFamily) private var family

    static let tr = Locale(identifier: "tr_TR")
    var cal: Calendar { var c = Calendar.current; c.locale = Self.tr; return c }

    var bugun: [Etkinlik] { entry.events.filter { cal.isDate($0.start, inSameDayAs: entry.date) || $0.start < entry.date } }
    var sonra: [Etkinlik] { entry.events.filter { !bugun.contains($0) } }

    var body: some View {
        if family == .systemMedium {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    tarih
                    Spacer(minLength: 6)
                    bugunListesi(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 5) { sonrakiler(3) }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                tarih
                Spacer(minLength: 6)
                if bugun.isEmpty, let s = sonra.first {
                    Text(gunBasligi(s.start)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    satir(s)
                } else {
                    bugunListesi(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var tarih: some View {
        VStack(alignment: .leading, spacing: -2) {
            Text(entry.date.formatted(.dateTime.weekday(.wide).locale(Self.tr)).uppercased(with: Self.tr))
                .font(.caption.weight(.semibold)).foregroundStyle(Color("AccentColor"))
            Text(entry.date.formatted(.dateTime.day().locale(Self.tr)))
                .font(.system(size: 40, weight: .regular, design: .rounded)).monospacedDigit()
        }
    }

    @ViewBuilder func bugunListesi(_ n: Int) -> some View {
        if entry.izinYok {
            Text("Takvim izni İkarus'ta verilir").font(.caption).foregroundStyle(.secondary)
        } else if bugun.isEmpty {
            Text("Bugün başka etkinlik yok").font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(bugun.prefix(n), id: \.self) { satir($0) }
                if bugun.count > n {
                    Text("\(bugun.count - n) etkinlik daha").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder func sonrakiler(_ n: Int) -> some View {
        let liste = Array(sonra.prefix(n))
        if liste.isEmpty {
            Text(entry.izinYok ? "" : "Önümüzdeki günlerde etkinlik yok").font(.caption).foregroundStyle(.secondary)
        }
        ForEach(Array(liste.enumerated()), id: \.offset) { i, e in
            if i == 0 || !cal.isDate(liste[i - 1].start, inSameDayAs: e.start) {
                Text(gunBasligi(e.start)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.top, i == 0 ? 0 : 2)
            }
            satir(e)
        }
        if sonra.count > n {
            Text("\(sonra.count - n) etkinlik daha").font(.caption2).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
    }

    func satir(_ e: Etkinlik) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5).fill(e.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 0) {
                Text(e.title).font(.caption.weight(.semibold)).lineLimit(1)
                Text(e.allDay ? "Tüm gün" : "\(DefterFormat.clock(e.start))–\(DefterFormat.clock(e.end))")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3).padding(.trailing, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(e.color.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .fixedSize(horizontal: false, vertical: true)
    }

    func gunBasligi(_ d: Date) -> String {
        if cal.isDateInTomorrow(d) { return "YARIN" }
        return d.formatted(.dateTime.day().month(.abbreviated).weekday(.wide).locale(Self.tr)).uppercased(with: Self.tr)
    }
}

#Preview(as: .systemMedium) { IkarusTakvim() } timeline: { TakvimProvider.ornek() }
