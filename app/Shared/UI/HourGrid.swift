import SwiftUI
#if os(macOS)
import AppKit
#endif

// Saat ızgarası Mac'in Gün/Hafta görünümleriyle telefonun Takvim'i arasında ortak (21 Kas).

// MARK: - Saat ızgarası

/// Bir günün saat ızgarası, 05:00'ten ertesi 05:00'e. Solda "nerede" şeridi (duraklar, yolculuklar),
/// sağda "ne" şeridi (Takvim etkinlikleri ve kayıtlar). Çakışanlar yan yana dizilir; bugünse
/// şimdiki an kızıl çizgiyle görünür. `compact` Hafta sütunudur: saat etiketi ve yazılar kısalır.
struct MacHourGrid: View {
    var key: String
    var today: String
    var events: [AgendaEvent]
    var day: Day?
    var entries: [Entry] = []
    var compact = false
    var hourHeight: CGFloat = 48
    var showsHours = true
    /// Hafta sütunları saat çizgilerini kendisi çizmez: çizgiler yatayda kaymaz, haftanın
    /// arkasına bir kez çizilir (sütun başına 24 parça daha az; hızlı kaydırmada fark eder).
    var drawsLines = true
    var onStay: (Stay) -> Void = { _ in }

    static let gutter: CGFloat = 40
    /// Hafta sütununda konum hattının yatay yeri ve etkinliklerin başladığı yer.
    static let railX: CGFloat = 6
    static let railInset: CGFloat = 13

    /// Hafta hattında işaret: durak ≥ 10 dk, yolculuk 15 dk – 3 sa (sürüyorsa hep).
    static func worthMarking(_ item: TimelineItem) -> Bool {
        guard let end = item.end else { return true }
        let mins = end.timeIntervalSince(item.start) / 60
        switch item {
        case .stay: return mins >= 10
        // Saatlerce süren "yolculuk" gerçek yol değil, konumun gelmediği boşluktur: çizilmez.
        case .move: return mins >= 15 && mins <= 180
        }
    }

    var body: some View {
        GeometryReader { g in
            let left = showsHours ? Self.gutter : 0
            let width = max(0, g.size.width - left)
            // Hafta (compact): duraklar sütunun tamamında soluk zemin bloğu, etkinlikler üstünde.
            // Gün: duraklar solda kendi şeridinde, etkinlik ve kayıtlar sağda.
            // Hafta (compact): konum Akış gibi solda ince bir hat (durak = nokta + ad, yolculuk =
            // halka); sütun boyanmaz (Osman, 21 Kas). Etkinlikler hattın sağından başlar.
            let whereW = compact ? width - 2 : (width * 0.36).rounded()
            let whatX = compact ? left + Self.railInset : left + whereW + Theme.Space.s
            let whatW = max(0, g.size.width - whatX)
            ZStack(alignment: .topLeading) {
                if drawsLines { hourLines(left: left, width: g.size.width) }
                if let day {
                    // Haftada kısa sapmalar (GPS titremesi) işaret almaz: hat kalabalıklaşmasın.
                    ForEach(compact ? day.timeline.filter(Self.worthMarking) : day.timeline) { item in
                        place(item, x: left, w: whereW)
                    }
                }
                happenings(x: whatX, w: whatW)
                if key == today { nowLine(left: left, width: g.size.width) }
            }
        }
        .frame(height: hourHeight * 24)
    }

    func y(_ date: Date) -> CGFloat {
        CGFloat(max(0, min(24 * 60, MacCalendar.minutes(date, day: key)))) / 60 * hourHeight
    }

    // Saat çizgileri: 05, 06, … 04.
    func hourLines(left: CGFloat, width: CGFloat) -> some View {
        ForEach(0..<24, id: \.self) { i in
            let hour = (DayLogic.boundaryHour + i) % 24
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Theme.rule.opacity(i == 0 ? 0 : 0.7))
                    .frame(width: width - left, height: Theme.hairline)
                    .offset(x: left)
                if showsHours && i > 0 {
                    Text(String(format: "%02d", hour))
                        .font(Theme.f(.caption2).monospacedDigit()).foregroundStyle(Theme.inkFaint)
                        .frame(width: left - 8, alignment: .trailing)
                        .offset(y: -7)
                }
            }
            .offset(y: CGFloat(i) * hourHeight)
        }
        .accessibilityHidden(true)
    }

    // "Nerede" şeridi.
    @ViewBuilder func place(_ item: TimelineItem, x: CGFloat, w: CGFloat) -> some View {
        let top = y(item.start), bottom = y(item.end ?? min(Date(), DayLogic.end(of: key) ?? Date()))
        let h = max(compact ? 3 : 6, bottom - top - 2)
        switch item {
        case .stay(let s) where compact:
            // Hafta (Osman, 21 Kas): durak küçük bir konum damlası + yer adı; süre çizilmez,
            // hat yok. Ad, durak bir sonraki öğeye yer bırakacak kadar uzunsa (yoksa ipucunda).
            Button { onStay(s) } label: {
                HStack(spacing: 3) {
                    Image(systemName: "mappin").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.inkSecondary).frame(width: 8)
                    // Ad bir etkinliğin içine düşüyorsa yazılmaz (yarı saydam zeminde üst üste biniyordu).
                    if h >= 14 && !events.contains(where: { !$0.isAllDay && $0.start <= s.start && $0.end > s.start }) {
                        // Yer adı küçük balonda (Osman, 21 Kas): ızgaradan ve etkinlikten ayrılsın.
                        Text(s.place.name ?? "Adsız yer")
                            .font(Theme.f(.caption2)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Theme.sunk.opacity(0.9)))
                    }
                }
                .frame(width: w - Self.railX + 3, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(s.place.name ?? "Adsız yer") · \(DefterFormat.range(s.start, s.end))")
            .offset(x: x + Self.railX - 4, y: top - 6)
            .accessibilityLabel("\(s.place.name ?? "Adsız yer"), \(DefterFormat.range(s.start, s.end))")
        case .move(let m) where compact:
            // Yolculuk: başında navigasyon oku, yolda geçen süre boyunca ince çizgi.
            ZStack(alignment: .top) {
                Rectangle().fill(Theme.accentFill.opacity(0.75)).frame(width: 1.5, height: max(4, bottom - top))
                Image(systemName: "location.north.fill").font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(180))
                    .foregroundStyle(Theme.accentFill)
                    .offset(y: -5)
            }
            .frame(width: 10, alignment: .top)
            .offset(x: x + Self.railX - 5, y: top)
            .help("\(DefterFormat.modeName(m.mode)) · \(DefterFormat.range(m.start, m.end))"
                      + (DefterFormat.distance(m.distanceM).map { " · " + $0 } ?? ""))
                .accessibilityLabel("\(DefterFormat.modeName(m.mode)), \(DefterFormat.range(m.start, m.end))")
        case .stay(let s):
            Button { onStay(s) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    // Kısa durakta yazı sığmaz: ad ipucunda kalır, yarım satır çizilmez.
                    if !compact && h >= 18 {
                        Text(s.place.name ?? "Adsız yer").font(Theme.f(.caption).weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                        if h > 34 { Text(DefterFormat.range(s.start, s.end)).font(Theme.f(.caption2).monospacedDigit()).foregroundStyle(Theme.inkSecondary).lineLimit(1) }
                    }
                }
                .padding(.horizontal, compact ? 0 : 6).padding(.vertical, compact ? 0 : 4)
                .frame(width: w, height: h, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: compact ? 2 : 6, style: .continuous).fill(Theme.accentSoft))
                .overlay(alignment: .leading) {
                    if !compact { Rectangle().fill(Theme.accentFill).frame(width: 2).padding(.vertical, 3) }
                }
                .clipped()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(s.place.name ?? "Adsız yer") · \(DefterFormat.range(s.start, s.end)) — düzenlemek için tıkla")
            .offset(x: x, y: top + 1)
            .accessibilityLabel("\(s.place.name ?? "Adsız yer"), \(DefterFormat.range(s.start, s.end))")
        case .move(let m):
            HStack(spacing: 3) {
                if !compact && h >= 16 {
                    Image(systemName: DefterFormat.modeSymbol(m.mode)).font(Theme.f(.caption2))
                    if let d = DefterFormat.distance(m.distanceM) { Text(d).font(Theme.f(.caption2).monospacedDigit()) }
                }
            }
            .foregroundStyle(Theme.inkSecondary)
            .frame(width: w, height: h)
            .background(RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Theme.rule, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .offset(x: x, y: top + 1)
            .help("\(DefterFormat.modeName(m.mode)) · \(DefterFormat.range(m.start, m.end))")
            .accessibilityLabel("\(DefterFormat.modeName(m.mode)), \(DefterFormat.range(m.start, m.end))")
        }
    }

    // "Ne" şeridi: etkinlikler ve kayıtlar aynı dizilişte.
    @ViewBuilder func happenings(x: CGFloat, w: CGFloat) -> some View {
        let timed = events.filter { !$0.isAllDay }
        let minMin: Double = compact ? 20 : 28
        let blocks = timed.map { e -> MacGridLayout.Block in
            let s = MacCalendar.minutes(e.start, day: key), en = MacCalendar.minutes(e.end, day: key)
            return .init(id: "e" + e.id, start: s, end: MacGridLayout.visualEnd(start: s, end: en, minMinutes: minMin))
        } + (compact ? [] : entries.map { e -> MacGridLayout.Block in
            // Gün'de kayıt yazılı satırdır, etkinlikle yer paylaşır. Hafta'da yalnız bir nokta:
            // şerit hesabına girerse dersi yarı genişliğe düşürüyordu.
            let s = MacCalendar.minutes(e.createdAt, day: key)
            return .init(id: "k" + e.id, start: s, end: s + minMin)
        })
        let slots = MacGridLayout.lanes(blocks)
        ForEach(timed) { e in
            let slot = slots["e" + e.id] ?? .init(lane: 0, lanes: 1)
            let lw = w / CGFloat(slot.lanes)
            let top = y(e.start)
            let h = max(CGFloat(minMin) / 60 * hourHeight, y(e.end) - top) - 2
            MacEventBlock(event: e, compact: compact, height: h)
                .frame(width: lw - 2, height: h)
                .offset(x: x + lw * CGFloat(slot.lane), y: top + 1)
        }
        ForEach(entries) { e in
            if compact {
                // Sütunun sağ kenarında küçük işaret; etkinliğin üstüne biner ama onu daraltmaz.
                MacEntryMarker(entry: e, compact: true)
                    .frame(width: 14, alignment: .trailing)
                    .offset(x: x + w - 16, y: y(e.createdAt) + 1)
            } else {
                let slot = slots["k" + e.id] ?? .init(lane: 0, lanes: 1)
                let lw = w / CGFloat(slot.lanes)
                MacEntryMarker(entry: e, compact: false)
                    .frame(width: lw - 2, alignment: .leading)
                    .offset(x: x + lw * CGFloat(slot.lane), y: y(e.createdAt) + 1)
            }
        }
    }

    func nowLine(left: CGFloat, width: CGFloat) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let top = y(ctx.date)
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.today).frame(width: width - left + 4, height: 1.5).offset(x: left - 4)
                Circle().fill(Theme.today).frame(width: 7, height: 7).offset(x: left - 7)
            }
            .offset(y: top - 0.75)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Takvim etkinliği: takvim renginde açık zemin, solda koyu çubuk (Takvim'in alışılmış bloğu).
struct MacEventBlock: View {
    @Environment(\.colorScheme) private var scheme
    var event: AgendaEvent
    var compact = false
    var height: CGFloat

    /// Apple Takvim'in bloğu (Osman, 21 Kas: "renkleri tam kopyala"): başlık ve saat takvimin
    /// kendi canlı renginde (koyu kipte açılmış, açık kipte koyulaşmış), zemin aynı rengin
    /// soluk hâli, solda tam renkli çubuk.
    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 1) {
            Text(event.title).font(compact ? Theme.f(.caption2).weight(.semibold) : Theme.f(.caption).weight(.semibold))
                .foregroundStyle(ink(dark)).lineLimit(height > 44 ? 2 : 1)
            if height > (compact ? 34 : 30) {
                HStack(spacing: 3) {
                    Image(systemName: "clock").font(.system(size: compact ? 8 : 9))
                    Text(([DefterFormat.range(event.start, event.end)] + (compact ? [] : [event.location].compactMap { $0 }))
                        .joined(separator: " · "))
                        .font(Theme.f(.caption2).monospacedDigit()).lineLimit(1)
                }
                .foregroundStyle(ink(dark).opacity(0.85))
            }
        }
        .padding(.leading, compact ? 6 : 8).padding(.trailing, 4).padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(fill(dark)))
        .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3).padding(.vertical, 2) }
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .help([event.title, DefterFormat.range(event.start, event.end), event.location].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(event.title), \(DefterFormat.range(event.start, event.end))")
    }

    /// Takvimin kendi rengi (EventKit, sRGB); yoksa vurgu rengi.
    var rgb: [Double]? { event.color.flatMap { $0.count == 3 ? $0 : nil } }

    #if os(macOS)
    /// Zemin Apple Takvim'deki gibi opak: rengin %30'u koyu kipte neredeyse siyah (#0A0A0A),
    /// açık kipte %20'si beyazla karışır. Saydam boyama alttaki griyi geçirip rengi soldurur
    /// (Osman'ın ölçümü, 21 Kas: Apple #4A1A17, bizim saydam #5D2C27; opak formül #4A1A13).
    static func fill(_ c: NSColor, dark: Bool) -> NSColor {
        let base = dark ? NSColor(srgbRed: 0.04, green: 0.04, blue: 0.04, alpha: 1) : .white
        return base.blended(withFraction: dark ? 0.30 : 0.20, of: c) ?? c
    }
    var baseColor: NSColor {
        guard let c = rgb else { return NSColor(Theme.accentFill) }
        return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
    }
    var color: Color { Color(nsColor: baseColor) }
    func ink(_ dark: Bool) -> Color {
        let c = baseColor
        return Color(nsColor: c.blended(withFraction: dark ? 0.28 : 0.38, of: dark ? .white : .black) ?? c)
    }
    func fill(_ dark: Bool) -> Color { Color(nsColor: Self.fill(baseColor, dark: dark)) }
    #else
    // Telefonda aynı formül, bileşenler üzerinde (UIColor'da `blended` yok).
    static func mix(_ a: [Double], _ b: [Double], _ f: Double) -> Color {
        Color(.sRGB, red: a[0] + (b[0] - a[0]) * f, green: a[1] + (b[1] - a[1]) * f, blue: a[2] + (b[2] - a[2]) * f)
    }
    var color: Color { rgb.map { Color(.sRGB, red: $0[0], green: $0[1], blue: $0[2]) } ?? Theme.accentFill }
    func ink(_ dark: Bool) -> Color {
        guard let c = rgb else { return Theme.accent }
        return Self.mix(c, dark ? [1, 1, 1] : [0, 0, 0], dark ? 0.28 : 0.38)
    }
    func fill(_ dark: Bool) -> Color {
        guard let c = rgb else { return Theme.accentSoft }
        return Self.mix(dark ? [0.04, 0.04, 0.04] : [1, 1, 1], c, dark ? 0.30 : 0.20)
    }
    #endif
}

/// Kayıt (sesli ya da yazılı not): anlık olduğu için ızgarada ince bir işaret.
struct MacEntryMarker: View {
    var entry: Entry
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: entry.kind == .voice ? "waveform" : "text.alignleft")
                .font(Theme.f(.caption2).weight(.semibold)).foregroundStyle(Theme.accent)
            if !compact {
                // Dar şeritte saat bölünmez; önce metin kısalır.
                Text(DefterFormat.clock(entry.createdAt)).font(Theme.f(.caption2).monospacedDigit()).foregroundStyle(Theme.inkSecondary)
                    .fixedSize()
                Text(text).font(Theme.f(.caption)).foregroundStyle(Theme.ink).lineLimit(1)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .background(Capsule().fill(Theme.sheet))
        .overlay(Capsule().strokeBorder(Theme.rule))
        .help(DefterFormat.clock(entry.createdAt) + " · " + text)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Kayıt, \(DefterFormat.clock(entry.createdAt)), \(text)")
    }

    var text: String {
        let t = (entry.text ?? entry.transcript ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? (entry.kind == .voice ? "Sesli kayıt" : "Yazılı not") : t
    }
}

