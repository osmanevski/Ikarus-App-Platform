import SwiftUI
import AppKit

// MARK: - Çalışma alanı

/// Gün bölümü Takvim gibi dört görünümdür: Gün (yazı + saat ızgarası), Hafta, Ay, Yıl.
/// Görünüm araç çubuğundaki seçiciyle (⌥⌘1–4) değişir; bir güne tıklamak Gün'de açar.
struct MacCalendarWorkspace: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav

    var body: some View {
        switch nav.calendarMode {
        case .day: MacDayView(key: model.timelineDay).id(model.timelineDay)
        case .week: MacWeekView(keys: nav.weekKeys)
        case .month: MacMonthView(month: String(nav.shownKey.prefix(7)))
        case .year: MacYearView(year: String(nav.shownKey.prefix(4)))
        }
    }
}

/// Araç çubuğunun ortasındaki Gün · Hafta · Ay · Yıl seçicisi.
struct MacCalendarModePicker: View {
    @Environment(MacNav.self) private var nav

    var body: some View {
        Picker("Görünüm", selection: Binding(get: { nav.calendarMode }, set: { nav.setMode($0) })) {
            ForEach(MacCalendarMode.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Görünüm (⌥⌘1–4)")
    }
}

// MARK: - Tüm gün ve anımsatıcılar

/// Izgaranın üstü: tüm-gün etkinlikleri, o günün anımsatıcıları ve (gerekirse) izin satırı.
struct MacAllDayStrip: View {
    @Environment(MacNav.self) private var nav
    var key: String

    var body: some View {
        let store = nav.calendar
        let allDay = (store.events[key] ?? []).filter(\.isAllDay)
        let rems = store.reminders[key] ?? []
        if !allDay.isEmpty || !rems.isEmpty || !store.bothGranted {
            VStack(alignment: .leading, spacing: Theme.Space.xs + 2) {
                ForEach(allDay) { e in
                    MacEventBlock(event: e, height: 22).frame(height: 22)
                }
                ForEach(rems) { r in
                    HStack(spacing: Theme.Space.s) {
                        Image(systemName: "circle").foregroundStyle(Theme.inkFaint)
                        Text(r.title).font(Theme.f(.callout)).foregroundStyle(Theme.ink).lineLimit(1)
                        Spacer(minLength: 4)
                        if let due = r.due, r.hasTime {
                            Text(DefterFormat.clock(due)).font(Theme.meta)
                                .foregroundStyle(r.overdue ? Theme.record : Theme.inkSecondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .help("Anımsatıcılar'da tamamlanır")
                }
                if !store.bothGranted { MacCalendarAccessRow() }
            }
            .padding(Theme.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }
}

/// İzin satırı: sorulmamışsa sorar, reddedilmişse Sistem Ayarları'nı açar.
struct MacCalendarAccessRow: View {
    @Environment(MacNav.self) private var nav

    var body: some View {
        let s = nav.calendar
        let denied = s.eventAccess == .denied || s.reminderAccess == .denied
        Button {
            if denied {
                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                    NSWorkspace.shared.open(u)
                }
            } else {
                Task { _ = await s.requestAccess() }
            }
        } label: {
            Label(denied ? "Takvim iznini Sistem Ayarları'nda aç" : "Takvim ve Anımsatıcılar'ı göster",
                  systemImage: "calendar.badge.plus")
                .font(Theme.f(.callout))
        }
        .buttonStyle(.link)
        .help("Etkinlikler yalnız bu Mac'te okunur; sunucuya gitmez, hiçbir şey yazılmaz.")
    }
}

// MARK: - Hafta

struct MacWeekView: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    /// Araç çubuğunun gösterdiği 7 gün; kaydırma durunca güncellenir, okla değişince oraya kayılır.
    var keys: [String]

    /// Apple Takvim gibi (Osman, 21 Kas, ekran kaydı): tek harekette haftalar boyunca serbest
    /// kayma, ivme ve güne oturma sistemin yatay kaydırmasından gelir. Günler uzun, tembel bir
    /// şerittir (yaklaşık 3 yıl geri, 1 yıl ileri); yalnız görünen sütunlar çizilir.
    @State private var range: [String] = []
    /// Görünen ilk gün (sistem kaydırmasının konumu).
    @State private var anchor: String?
    /// Şeridin yatay konumu: yalnız başlık ve tüm-gün satırı okur, gövde okumaz.
    @State private var shift = WeekShift()
    @State private var committed: String?
    /// Şeridin kurulduğu genişlik: pencere/kenar çubuğu kayarken her karede değişmesin diye
    /// genişlik oturduktan sonra (0,2 sn) güncellenir; şerit yalnız o zaman baştan kurulur.
    @State private var layoutW: CGFloat = 0
    @State private var settleTask: Task<Void, Never>?

    var body: some View {
        let today = model.todayKey
        GeometryReader { g in
            let w = layoutW > 0 ? layoutW : g.size.width
            let colW = max(1, (w - MacHourGrid.gutter) / 7)
            // Görünür alana Apple Takvim gibi 12 saat sığar (başlık + tüm gün ≈ 70 pt).
            let hourH = max(24, ((g.size.height - 70) / 12).rounded(.down))
            // Pencere ilk ölçülürken genişlik bir an ~0 gelir; o anda kurulursa kaydırma konumu
            // yanlış genişliğe göre ayarlanır, başlık ızgaradan kayar. Gerçek boyutu bekle.
            Group {
            if g.size.width > 300 {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: MacHourGrid.gutter, height: 1)
                    MacWeekBand(range: range, colW: colW, shift: shift) { slice in
                        MacWeekHeaders(strip: slice, colW: colW, today: today).equatable()
                    }
                    .frame(width: colW * 7, alignment: .leading)
                    .clipped()
                }
                .frame(height: 34)
                .padding(.bottom, Theme.Space.xs)
                allDayRow(colW: colW)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        HStack(alignment: .top, spacing: 0) {
                            MacHourGrid(key: keys.first ?? today, today: "", events: [], day: nil,
                                        hourHeight: hourH, showsHours: true)
                                .frame(width: MacHourGrid.gutter)
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: 0) {
                                    ForEach(range, id: \.self) { k in
                                        MacWeekDayColumn(key: k, colW: colW, hourH: hourH, today: today).equatable()
                                    }
                                }
                                .scrollTargetLayout()
                            }
                            // Genişlik değişince şerit yeni genişlikle baştan kurulur: çizilmemiş
                            // sütunların eski genişlikle tahmin edilen yerleri kaydırma konumunu
                            // bozuyordu (ızgara sütun ortasında, başlık başka ayda kalıyordu).
                            .id(Int(colW))
                            .scrollTargetBehavior(WeekSnap(colW: colW, mondayIndex: mondayIndex))
                            .scrollPosition(id: $anchor, anchor: .leading)
                            .scrollIndicators(.never)
                            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { _, x in shift.x = x }
                            .onScrollPhaseChange { _, phase in if phase == .idle { commit() } }
                            .frame(width: colW * 7)
                            .background(alignment: .topLeading) { MacHourLines(hourHeight: hourH) }
                        }
                        .padding(.vertical, Theme.Space.s)
                        // 08:00 hizası: sabah saatleri ilk ekranda görünür.
                        .overlay(alignment: .topLeading) { Color.clear.frame(height: 1).offset(y: 3 * hourH).id("sabah") }
                    }
                    .onAppear { proxy.scrollTo("sabah", anchor: .top) }
                }
            }
            // Genişlik değişince (pencere, kenar çubuğu) görünen gün yerinde kalsın.
            .onChange(of: colW) { anchor = committed }
            }
            }
            .onAppear { if g.size.width > 300 { layoutW = g.size.width } }
            .onChange(of: g.size.width) { _, nw in
                // İlk gerçek ölçü hemen; sonraki değişiklikler (kayan kenar çubuğu) oturunca.
                if layoutW < 300 { layoutW = nw; return }
                settleTask?.cancel()
                settleTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if !Task.isCancelled { layoutW = nw }
                }
            }
        }
        .padding(.horizontal, Theme.edge)
        .onAppear {
            if range.isEmpty {
                range = MacCalendar.days(from: DayLogic.shift(model.todayKey, by: -1100), count: 1500)
            }
            if anchor == nil { anchor = keys.first; committed = keys.first }
        }
        // Araç çubuğundaki oklar ya da "Bugün": oraya kayılır.
        .onChange(of: keys.first) { _, new in
            guard let new, new != committed else { return }
            committed = new
            withAnimation(.snappy(duration: 0.3)) { anchor = new }
        }
        .task(id: committed) { await load() }
    }

    /// Şeritte ilk Pazartesi'nin sırası (hızlı kaydırma hafta başına oturur).
    var mondayIndex: Int {
        range.prefix(7).firstIndex { MacCalendar.shortWeekday($0) == "Pzt" } ?? 0
    }

    /// Kaydırma durunca: başlık ve oklar görünen haftayı izlesin, yanındaki haftalar yüklensin.
    func commit() {
        guard let a = anchor, a != committed else { return }
        committed = a
        nav.setWeekStart(a)
    }

    @ViewBuilder func allDayRow(colW: CGFloat) -> some View {
        let visible = MacCalendar.days(from: committed ?? keys.first ?? model.todayKey, count: 7)
        let any = visible.contains { k in nav.calendar.visible(k).contains(where: \.isAllDay) }
        if any || !nav.calendar.bothGranted {
            // Apple Takvim gibi (Osman, 21 Kas): üstünde çizgi, günler arasında dikey çizgi, etiket tek satır.
            Rectangle().fill(Theme.rule).frame(height: Theme.hairline)
            HStack(alignment: .top, spacing: 0) {
                Text("tüm gün").font(Theme.f(.caption2)).foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: MacHourGrid.gutter, alignment: .leading)
                    .padding(.top, 5)
                if nav.calendar.bothGranted {
                    MacWeekBand(range: range, colW: colW, shift: shift) { slice in
                        MacWeekAllDay(strip: slice, colW: colW)
                    }
                    .frame(width: colW * 7, alignment: .leading)
                    .clipped()
                } else {
                    MacCalendarAccessRow()
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// Görünen hafta ve iki yanındaki haftalar.
    func load() async {
        guard let a = committed ?? keys.first else { return }
        let first = DayLogic.shift(a, by: -7), last = DayLogic.shift(a, by: 13)
        await nav.calendar.load(from: first, to: last, demo: model.demoMode)
        for k in MacCalendar.days(from: first, count: 21) where k <= model.todayKey && model.days[k] == nil {
            await model.load(k)
        }
    }
}

/// Başlık ve tüm-gün satırı: uzun şeridin yalnız görünen çevresi (≈ 3 hafta) çizilir, kayma
/// konumuna göre kaydırılır. Dilim yalnız gün sınırı geçilince değişir.
struct MacWeekBand<Content: View>: View {
    var range: [String]
    var colW: CGFloat
    let shift: WeekShift
    @ViewBuilder var content: ([String]) -> Content

    var body: some View {
        let i = max(0, Int((shift.x / colW).rounded(.down)))
        let lo = max(0, i - 7), hi = min(range.count, i + 15)
        let slice = lo < hi ? Array(range[lo..<hi]) : []
        content(slice)
            .offset(x: CGFloat(lo) * colW - shift.x)
    }
}

/// Bir günün saat ızgarası sütunu. Eşitlenebilir: kaydırma onu yeniden kurmaz.
struct MacWeekDayColumn: View, Equatable {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    var key: String
    var colW: CGFloat
    var hourH: CGFloat
    var today: String

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.key == b.key && a.colW == b.colW && a.hourH == b.hourH && a.today == b.today
    }

    var body: some View {
        MacHourGrid(key: key, today: today, events: nav.calendar.visible(key),
                    day: nav.calendar.showStays ? model.days[key] : nil,
                    entries: nav.calendar.showEntries ? entries : [], compact: true,
                    hourHeight: hourH, showsHours: false, drawsLines: false)
            .padding(.horizontal, 2)
            .frame(width: colW)
            // Bugünün sütunu boyanmaz (Osman, 21 Kas): bugün başlıktaki kırmızı daireyle belli.
            .background(MacCalendar.isWeekend(key) ? MacWeekendTint.fill : Color.clear)
            .overlay(alignment: .leading) { Rectangle().fill(Theme.rule.opacity(0.7)).frame(width: Theme.hairline) }
            .id(key)
    }

    var entries: [Entry] {
        (model.days[key]?.entries ?? []) + model.localEntries.filter { $0.day == key }
    }
}

/// Tüm-gün etkinlikleri, bir dilim gün için.
struct MacWeekAllDay: View {
    @Environment(MacNav.self) private var nav
    var strip: [String]
    var colW: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(strip, id: \.self) { k in
                VStack(spacing: 2) {
                    ForEach(nav.calendar.visible(k).filter(\.isAllDay)) { e in
                        MacEventBlock(event: e, compact: true, height: 18).frame(height: 18)
                    }
                }
                .padding(.horizontal, 3).padding(.vertical, 3)
                .frame(width: colW, alignment: .top)
                .frame(minHeight: 26, alignment: .top)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.rule.opacity(0.7)).frame(width: Theme.hairline) }
            }
        }
    }
}

// MARK: - Ay

struct MacMonthView: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    var month: String     // "YYYY-MM"
    @State private var journal: [String: JournalDay] = [:]

    var body: some View {
        let cells = MacCalendar.monthGrid(month + "-01")
        let rows = max(1, cells.count / 7)
        let today = model.todayKey
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(MacCalendar.shortWeekdays, id: \.self) {
                    Text($0).font(Theme.f(.caption).weight(.medium)).foregroundStyle(Theme.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, Theme.Space.s)
                }
            }
            .padding(.bottom, Theme.Space.xs)
            GeometryReader { g in
                let h = g.size.height / CGFloat(rows)
                VStack(spacing: 0) {
                    ForEach(0..<rows, id: \.self) { r in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { c in
                                cell(cells[r * 7 + c], today: today, height: h)
                            }
                        }
                        .frame(height: h)
                    }
                }
            }
            .overlay { RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.rule) }
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .padding(.bottom, Theme.Space.l)
        }
        .padding(.horizontal, Theme.edge)
        .task(id: month + (model.demoMode ? "d" : "r")) { await load() }
    }

    @ViewBuilder func cell(_ key: String?, today: String, height: CGFloat) -> some View {
        if let key {
            let events = nav.calendar.visible(key)
            let j = journal[key]
            let lines = max(0, Int((height - 34) / 17))
            Button { nav.openDayView(key) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        if let j, j.entryCount > 0 {
                            Text("\(j.entryCount) kayıt").font(Theme.f(.caption2)).foregroundStyle(Theme.inkFaint)
                        }
                        Spacer(minLength: 0)
                        Text(String(Int(key.suffix(2)) ?? 0))
                            .font(Theme.f(.callout).weight(key == today ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(key == today ? Color.white : (key > today ? Theme.inkFaint : Theme.ink))
                            .frame(minWidth: 24, minHeight: 24)
                            .background(Circle().fill(key == today ? Theme.today : Color.clear))
                    }
                    let shownEvents = Array(events.prefix(max(0, lines - (j?.ozet == nil ? 0 : 1))))
                    ForEach(shownEvents) { e in
                        HStack(spacing: 4) {
                            Circle().fill(MacEventBlock(event: e, height: 0).color).frame(width: 6, height: 6)
                            Text(e.isAllDay ? e.title : DefterFormat.clock(e.start) + " " + e.title)
                                .font(Theme.f(.caption)).foregroundStyle(Theme.ink).lineLimit(1)
                        }
                    }
                    if events.count > shownEvents.count, shownEvents.count > 0 {
                        Text("+\(events.count - shownEvents.count) daha").font(Theme.f(.caption2)).foregroundStyle(Theme.inkSecondary)
                    }
                    if let o = j?.ozet, !o.isEmpty, lines > shownEvents.count {
                        Text(o).font(Theme.f(.caption)).foregroundStyle(Theme.inkSecondary)
                            .lineLimit(max(1, lines - shownEvents.count)).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(Theme.Space.xs + 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(key == model.timelineDay ? Theme.accentSoft.opacity(0.45)
                            : (MacCalendar.isWeekend(key) ? MacWeekendTint.fill : Color.clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(key > today)
            .overlay { Rectangle().strokeBorder(Theme.rule.opacity(0.6), lineWidth: 0.5) }
            .accessibilityLabel(DefterFormat.dayTitle(key) + (j?.ozet.map { ". " + $0 } ?? ""))
        } else {
            Rectangle().fill(Theme.sunk.opacity(0.35))
                .overlay { Rectangle().strokeBorder(Theme.rule.opacity(0.6), lineWidth: 0.5) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    func load() async {
        let keys = MacCalendar.monthGrid(month + "-01").compactMap { $0 }
        guard let first = keys.first, let last = keys.last else { return }
        await nav.calendar.load(from: first, to: last, demo: model.demoMode)
        guard first <= model.todayKey else { journal = [:]; return }
        if let api = model.api, let days = try? await api.journal(from: first, to: min(last, model.todayKey), q: nil) {
            journal = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        }
    }
}

// MARK: - Yıl

struct MacYearView: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    var year: String
    @State private var journal: [String: JournalDay] = [:]

    var body: some View {
        let today = model.todayKey
        GeometryReader { g in
            // Takvim'in yıl sayfası: kartsız, eşit ızgara; genişse 4 × 3, darsa 3 × 4.
            let n = g.size.width >= 900 ? 4 : 3
            ScrollView {
                Grid(horizontalSpacing: Theme.Space.xxl, verticalSpacing: Theme.Space.xl) {
                    let months = MacCalendar.yearMonths(year + "-01-01")
                    ForEach(0..<(12 / n), id: \.self) { r in
                        GridRow(alignment: .top) {
                            ForEach(months[(r * n)..<(r * n + n)], id: \.self) { m in miniMonth(m, today: today) }
                        }
                    }
                }
                .padding(.horizontal, Theme.edge)
                .padding(.top, Theme.Space.s)
                .padding(.bottom, Theme.Space.l)
                HStack(spacing: Theme.Space.s) {
                    Circle().fill(Theme.accentFill.opacity(0.35)).frame(width: 10, height: 10)
                    Circle().fill(Theme.accentFill).frame(width: 10, height: 10)
                    Text("Daire koyulaştıkça o gün daha çok kayıt var").font(Theme.f(.caption)).foregroundStyle(Theme.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.edge)
                .padding(.bottom, Theme.Space.xl)
            }
        }
        .task(id: year + (model.demoMode ? "d" : "r")) { await load() }
    }

    func miniMonth(_ first: String, today: String) -> some View {
        let month = String(first.prefix(7))
        return VStack(alignment: .leading, spacing: Theme.Space.m) {
            Button {
                if first > today { nav.setMode(.month); nav.periodKey = first }
                else { nav.openDay(MacCalendar.clampToToday(first, today: today)); nav.setMode(.month) }
            } label: {
                Text(DefterFormat.monthTitle(first).components(separatedBy: " ").first ?? first)
                    .font(Theme.f(.title2).weight(.medium)).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            let cols = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
            LazyVGrid(columns: cols, spacing: 4) {
                ForEach(["P", "S", "Ç", "P", "C", "C", "P"].indices, id: \.self) { i in
                    Text(["P", "S", "Ç", "P", "C", "C", "P"][i]).font(Theme.f(.caption)).foregroundStyle(Theme.inkSecondary)
                        .padding(.bottom, 4)
                }
                ForEach(MacCalendar.monthGrid6(first), id: \.self) { k in
                    dayDot(k, today: today, inMonth: k.hasPrefix(month))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    func dayDot(_ k: String, today: String, inMonth: Bool) -> some View {
        let n = journal[k]?.entryCount ?? 0
        let written = inMonth && journal[k] != nil
        let level = written ? min(1, 0.3 + Double(n) / 8) : 0
        let isToday = inMonth && k == today
        let ink: Color = isToday ? Color.white
            : (!inMonth || k > today ? Theme.inkFaint : (level > 0.6 ? Theme.onAccent : Theme.ink))
        return Button { nav.openDayView(k) } label: {
            Text(String(Int(k.suffix(2)) ?? 0))
                .font(Theme.f(.callout).monospacedDigit().weight(isToday ? .bold : .regular))
                .foregroundStyle(ink)
                .frame(width: 26, height: 26)
                .background(Circle().fill(isToday ? Theme.today : Theme.accentFill.opacity(level)))
                .frame(maxWidth: .infinity, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(k > today)
        .accessibilityLabel(DefterFormat.dayTitle(k) + (written ? ", \(n) kayıt" : ""))
    }

    func load() async {
        // Gelecek yılda yazılmış gün yok; önceki yılın noktaları kalmasın.
        guard year + "-01-01" <= model.todayKey else { journal = [:]; return }
        guard let api = model.api,
              let days = try? await api.journal(from: year + "-01-01", to: min(year + "-12-31", model.todayKey), q: nil) else { return }
        journal = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
    }
}


// MARK: - Hafta sütunları (kaydırmadan bağımsız)

/// Hafta sonu tonu (Apple Takvim gibi): koyu kipte bir tık açık, açık kipte bir tık koyu.
/// `ink` koyu kipte açık, açık kipte koyu olduğu için tek renk ikisini de karşılar.
enum MacWeekendTint {
    static var fill: Color { Theme.ink.opacity(0.045) }
}

/// Gün başlıkları (gün adı + tarih), hafta sonu tonuyla; kaydırmadan bağımsız.
struct MacWeekHeaders: View, Equatable {
    @Environment(MacNav.self) private var nav
    var strip: [String]
    var colW: CGFloat
    var today: String

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.strip == b.strip && a.colW == b.colW && a.today == b.today
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(strip, id: \.self) { k in
                Button { nav.openDayView(k) } label: { header(k) }
                    .buttonStyle(.plain)
                    .disabled(k > today)
                    .frame(width: colW)
                    .frame(maxHeight: .infinity)
            }
        }
    }

    /// Apple Takvim gibi: "16 Pzt" tek satır, zemin yok; hafta sonu gri yazı, bugünün rakamı dairede.
    func header(_ k: String) -> some View {
        let weekend = MacCalendar.isWeekend(k)
        let ink: Color = weekend || k > today ? Theme.inkSecondary : Theme.ink
        return HStack(spacing: 5) {
            Text(String(Int(k.suffix(2)) ?? 0))
                .font(Theme.f(.title3).weight(k == today ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(k == today ? Color.white : ink)
                .padding(.horizontal, k == today ? 5 : 0)
                .frame(minWidth: 26, minHeight: 26)
                .background(Circle().fill(k == today ? Theme.today : Color.clear))
            Text(MacCalendar.shortWeekday(k)).font(Theme.f(.title3)).foregroundStyle(ink)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityLabel(DefterFormat.dayTitle(k) + (k == today ? ", bugün" : ""))
    }
}


// MARK: - Hafta kayması

/// Haftanın yatay kayması. Gözlenen tek değer `x`: onu yalnız `WeekShiftOffset` okur.
@MainActor @Observable final class WeekShift {
    var x: CGFloat = 0
}


/// Apple Takvim'in oturma kuralı (Osman, 21 Kas): yavaş kaydırınca en yakın güne, hızlı fiske
/// gidiş yönündeki ilk Pazartesi'ye (bir iki hafta öteye) oturur.
struct WeekSnap: ScrollTargetBehavior {
    var colW: CGFloat
    var mondayIndex: Int
    /// pt/sn; bunun üstü "hızlı".
    static let fast: CGFloat = 900

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard colW > 1 else { return }
        let proposed = target.rect.minX / colW
        let v = context.velocity.dx
        var index: CGFloat
        if abs(v) >= Self.fast {
            // Hafta başına: ivmenin götürdüğü yerden gidiş yönündeki Pazartesi.
            let rel = (proposed - CGFloat(mondayIndex)) / 7
            let week = v > 0 ? rel.rounded(.up) : rel.rounded(.down)
            index = CGFloat(mondayIndex) + week * 7
        } else {
            index = proposed.rounded()
        }
        let maxX = max(0, context.contentSize.width - context.containerSize.width)
        target.rect.origin.x = min(maxX, max(0, index * colW))
    }
}

/// Haftanın saat çizgileri: arka planda bir kez (sütunlar kayar, çizgiler yerinde durur).
struct MacHourLines: View {
    var hourHeight: CGFloat
    var body: some View {
        Canvas { ctx, size in
            for i in 1..<24 {
                let y = CGFloat(i) * hourHeight
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: Theme.hairline)),
                         with: .color(Theme.rule.opacity(0.7)))
            }
        }
        .frame(height: hourHeight * 24)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
