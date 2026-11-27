import WidgetKit
import SwiftUI

/// İkarus "Bugün" widget'ı (Osman, 25 Kas 2026): şu an neredesin, günün durakları ve yolu,
/// tek dokunuşla sesli not. Veri sunucudan, uygulamanın paylaştığı token ile; son iyi hâl saklanır.
@main
struct IkarusWidgets: WidgetBundle {
    var body: some Widget {
        IkarusBugun()
        IkarusHizliNot()
        IkarusTakvim()
        KayitCanliWidget()
        KayitKontrol()
    }
}

struct IkarusBugun: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: Provider()) { e in
            WidgetView(entry: e)
                .containerBackground(for: .widget) { WidgetZemin() }
        }
        .configurationDisplayName("Bugün")
        .description("Bugünün tarihi, şu an bulunduğun yer, günün yolu, sıradaki program ve harcama.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: Veri

struct BugunEntry: TimelineEntry {
    var date: Date
    var snap: WidgetSnapshot?
    /// Sunucuya ulaşılamadı: gösterilen hâl eski (ya da hiç yok).
    var stale = false
    var problem: String?
    /// Sıradaki program (telefonun Takvim'i, en çok 2 etkinlik).
    var program: [Etkinlik] = []
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> BugunEntry {
        BugunEntry(date: Date(), snap: .placeholder, program: Array(TakvimProvider.ornek().events.prefix(2)))
    }

    func getSnapshot(in context: Context, completion: @escaping (BugunEntry) -> Void) {
        if context.isPreview {
            completion(BugunEntry(date: Date(), snap: Cache.load() ?? .placeholder,
                                  program: Array(TakvimProvider.ornek().events.prefix(2))))
            return
        }
        Task { completion(await fetch()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BugunEntry>) -> Void) {
        Task {
            let e = await fetch()
            // Uygulama yeni konum gönderince ayrıca tazeler; bu yalnız arka plan sigortası.
            let next = Date().addingTimeInterval(e.stale ? 10 * 60 : 20 * 60)
            completion(Timeline(entries: [e], policy: .after(next)))
        }
    }

    func fetch() async -> BugunEntry {
        var e = await fetchDay()
        e.program = Array(TakvimProvider().load(e.date).events.prefix(2))
        return e
    }

    func fetchDay() async -> BugunEntry {
        let now = Date()
        guard let s = Keychain.read(WidgetSnapshot.serverAccount), let url = URL(string: s), url.scheme != nil,
              let token = Keychain.read(WidgetSnapshot.tokenAccount), !token.isEmpty else {
            return BugunEntry(date: now, snap: Cache.load(), stale: true, problem: "İkarus'u bir kez aç")
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        let api = HTTPAPI(base: url, token: token, session: URLSession(configuration: cfg))
        do {
            let key = DayLogic.dayKey(for: now)
            // Tek seferlik ağ aksaklığı eski veriyi göstermesin: bir kez daha dene.
            let day: Day
            do { day = try await api.day(key) } catch APIError.unauthorized { throw APIError.unauthorized }
            catch { try? await Task.sleep(nanoseconds: 1_500_000_000); day = try await api.day(key) }
            let snap = WidgetSnapshot.make(day, now: now)
            Cache.save(snap)
            return BugunEntry(date: now, snap: snap)
        } catch APIError.unauthorized {
            return BugunEntry(date: now, snap: Cache.load(), stale: true, problem: "Sunucu anahtarı geçersiz")
        } catch {
            return BugunEntry(date: now, snap: Cache.load(), stale: true, problem: "Sunucuya ulaşılamadı")
        }
    }
}

/// Son iyi özet widget'ın kendi kabında (başka yere gitmez).
enum Cache {
    static let key = "son-ozet"
    static func load() -> WidgetSnapshot? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? DefterJSON.decoder.decode(WidgetSnapshot.self, from: d)
    }
    static func save(_ s: WidgetSnapshot) {
        if let d = try? DefterJSON.encoder.encode(s) { UserDefaults.standard.set(d, forKey: key) }
    }
}

// MARK: Görünüm

struct WidgetView: View {
    var entry: BugunEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "mic.fill").font(.title2)
            }
            .widgetURL(WidgetSnapshot.recordURL)
            .accessibilityLabel("Sesli not bırak")
        case .accessoryInline:
            Text(inline).widgetURL(WidgetSnapshot.todayURL)
        case .accessoryRectangular:
            rectangular.widgetURL(WidgetSnapshot.todayURL)
        case .systemMedium:
            medium.widgetURL(WidgetSnapshot.todayURL)
        default:
            small.widgetURL(WidgetSnapshot.todayURL)
        }
    }

    var snap: WidgetSnapshot? {
        // Dünün özeti bugün gösterilmez (gün 05:00'te döner).
        guard let s = entry.snap, s.day == DayLogic.dayKey(for: entry.date) else { return nil }
        return s
    }

    // Şu an: başlık ve alt satır.
    var nowTitle: String {
        switch snap?.now {
        case .at(let p, _)?: return p
        case .moving(let m, _)?: return m == .unknown ? "Yolda" : "Yolda · \(DefterFormat.modeName(m))"
        default: return snap?.stops.last?.place ?? "Henüz durak yok"
        }
    }

    var nowSub: String {
        switch snap?.now {
        case .at(_, let d)?, .moving(_, let d)?: return DefterFormat.range(d, nil)
        default:
            if let s = snap?.stops.last { return "son durak · \(DefterFormat.clock(s.end ?? s.start))" }
            return entry.problem ?? "Konum geldikçe dolar"
        }
    }

    var nowSymbol: String {
        if case .moving(let m, _)? = snap?.now { return DefterFormat.modeSymbol(m) }
        return "mappin.and.ellipse"
    }

    var summary: String {
        guard let s = snap else { return entry.problem ?? "" }
        var parts = ["\(s.stops.count) durak"]
        if let km = DefterFormat.distance(s.distanceM) { parts.append(km) }
        if s.entries > 0 { parts.append("\(s.entries) not") }
        return parts.joined(separator: " · ")
    }

    var inline: String {
        guard let s = snap else { return "İkarus" }
        return [nowTitle, DefterFormat.distance(s.distanceM)].compactMap { $0 }.joined(separator: " · ")
    }

    var header: some View {
        HStack(spacing: 4) {
            Image("IkarusKanat").resizable().scaledToFit().frame(width: 14, height: 14)
            Text(entry.date.formatted(.dateTime.day().month(.wide).weekday(.wide).locale(Self.tr)))
                .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            // Veri 30 dakikadan eskiyse (sunucuya ulaşılamadı) ne zamanki olduğu yazar; tazeyse işaret yok.
            if let f = entry.snap?.fetchedAt, entry.date.timeIntervalSince(f) > 30 * 60 {
                Spacer(minLength: 0)
                Text("son \(DefterFormat.clock(f))").font(.caption2).foregroundStyle(.secondary)
                    .accessibilityLabel("Son güncelleme \(DefterFormat.clock(f))")
            }
        }
        .foregroundStyle(.primary)
    }

    var nowBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label { Text("Şu an") } icon: { Image(systemName: nowSymbol) }
                .font(.caption2).foregroundStyle(.secondary)
            Text(nowTitle).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
            Text(nowSub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Spacer(minLength: 0)
            nowBlock
            Spacer(minLength: 0)
            Text(summary).font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 4×2 (Osman, 25 Kas): solda tarih, şu an ve günün yolu; sağda sıradaki program ve harcama.
    var medium: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                header
                Spacer(minLength: 0)
                nowBlock
                Spacer(minLength: 0)
                Text(summary).font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text("Sıradaki").font(.caption2).foregroundStyle(.secondary)
                if entry.program.isEmpty {
                    Text("Önümüzde etkinlik yok").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(Array(entry.program.enumerated()), id: \.offset) { _, e in programSatiri(e) }
                Spacer(minLength: 0)
                if let tl = snap?.spendTRY, let n = snap?.spendCount {
                    Text("Harcama").font(.caption2).foregroundStyle(.secondary)
                    Text(n == 0 ? "Bugün harcama yok" : "\(Self.tl(tl)) · \(n) işlem")
                        .font(.caption.weight(.semibold)).monospacedDigit().lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func programSatiri(_ e: Etkinlik) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5).fill(e.color).frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(e.title).font(.caption.weight(.semibold)).lineLimit(1)
                Text(Self.ne_zaman(e, now: entry.date)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    static let tr = Locale(identifier: "tr_TR")

    /// "14:00", "Yarın 09:25", "Cuma 10:00", "Tüm gün".
    static func ne_zaman(_ e: Etkinlik, now: Date) -> String {
        let cal = Calendar.current
        let saat = e.allDay ? "tüm gün" : DefterFormat.clock(e.start)
        if e.start <= now || cal.isDate(e.start, inSameDayAs: now) { return e.allDay ? "Bugün, tüm gün" : saat }
        if cal.isDateInTomorrow(e.start) { return "Yarın \(saat)" }
        return e.start.formatted(.dateTime.weekday(.wide).locale(tr)).capitalized(with: tr) + " \(saat)"
    }

    static func tl(_ v: Double) -> String {
        "\(Int(v.rounded()).formatted(.number.locale(tr))) TL"
    }

    var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label { Text(nowTitle).font(.headline).lineLimit(1) } icon: { Image(systemName: nowSymbol) }
            Text(nowSub).font(.caption).lineLimit(1)
            Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview(as: .systemMedium) { IkarusBugun() } timeline: {
    BugunEntry(date: .now, snap: .placeholder, program: Array(TakvimProvider.ornek().events.prefix(2)))
}
#Preview(as: .systemSmall) { IkarusBugun() } timeline: { BugunEntry(date: .now, snap: .placeholder) }

/// Widget zemini (Osman, 25 Kas: "koyu siyah takvim widget renkleri daha iyi"): koyuda Apple Takvim
/// widget'ı gibi yukarıdan aşağı koyulaşan siyah, açıkta beyaz.
struct WidgetZemin: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if scheme == .dark {
            Color.black   // iOS üstüne kendi ışığını ekler; Apple Takvim widget tonu böyle çıkar (ölçüldü)
        } else {
            Color.white
        }
    }
}
