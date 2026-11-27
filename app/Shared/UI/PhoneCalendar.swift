#if os(iOS)
import SwiftUI

// Telefonda Takvim (21 Kas, Apple Takvim mobil): üstte haftanın gün şeridi (görünen günler
// vurgulu), altında iki günlük saat ızgarası; duraklar Mac'in hafta sütunundaki gibi iğne + ad
// balonu, etkinlikler takvim renginde, kayıtlar sağ kenarda işaret. Tek gün kipinde duraklar
// solda blok, etkinlik ve kayıtlar sağda yazılı. Alt çubuk: Bugün · İkarus'a sor · süzgeç.
// Günün rotası (harita + Akış) sütun başlığından ya da üstteki harita düğmesinden açılır.

struct DayRoute: Hashable { var key: String }

struct PhoneCalendarScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var store = MacCalendarStore()
    /// Görünen gün sayısı: 2 (Apple Takvim'in telefon varsayılanı) ya da 1.
    @AppStorage("defter.takvim.gun") private var span = 2
    @State private var stayToEdit: Stay?
    @State private var picking = false
    @State private var scrollToNow = 0
    /// Apple Takvim gibi kayma (Osman, 21 Kas): günler uzun, tembel bir yatay şerit (≈3 yıl
    /// geri); parmağı izler, ivmeyle akar, bırakınca güne oturur. Mac'teki Hafta'nın telefon hâli.
    @State private var range: [String] = []
    /// Görünen ilk gün (sistem kaydırmasının konumu).
    @State private var anchor: String?
    /// Şeridin yatay konumu: yalnız başlık, tüm-gün satırı ve gün şeridi okur.
    @State private var shift = DayShift()
    @State private var width: CGFloat = 0

    static let hourH: CGFloat = 52
    static let gutter: CGFloat = 46

    var keys: [String] { MacCalendar.days(from: model.timelineDay, count: span) }
    /// İlk ölçümde genişlik 0 ya da sonsuz gelebiliyor: makul bir aralığa sıkıştırılır.
    var colW: CGFloat {
        let w = width.isFinite ? min(width, 2000) : 0
        return max(1, (w - Self.gutter) / CGFloat(max(1, span)))
    }

    func buildRange() {
        let today = model.todayKey
        // Geçmiş ≈3 yıl, gelecek 1 yıl: ileride yalnız takvim etkinlikleri var (Osman, 21 Kas).
        range = MacCalendar.days(from: DayLogic.shift(today, by: -1100), count: 1100 + 366)
    }

    /// "Kasım" (başka yıldaysa "Kasım 2025").
    var monthName: String {
        let t = DefterFormat.monthTitle(model.timelineDay)
        return model.timelineDay.prefix(4) == model.todayKey.prefix(4) ? (t.components(separatedBy: " ").first ?? t) : t
    }

    var body: some View {
        @Bindable var model = model
        let today = model.todayKey
        // Genişlik dışarıdan: yatay şerit içerikten ölçülürse sonsuz geniş çıkıyor.
        GeometryReader { g in
            VStack(spacing: 0) {
                LiveDayStrip(shift: shift, range: range, colW: colW, span: span, today: today,
                             fallback: model.timelineDay) { model.timelineDay = $0 }
                    .padding(.horizontal, Theme.Space.xs)
                HStack(spacing: 0) {
                    Color.clear.frame(width: Self.gutter, height: 1)
                    DayBand(shift: shift, range: range, colW: colW, extra: span + 1) { k in header(k, today: today) }
                        .frame(width: colW * CGFloat(span), height: 36)
                }
                allDay
                Rectangle().fill(Theme.rule).frame(height: Theme.hairline)
                // İlk ölçüm (≈0) gelmeden kurulursa kayma konumu yanlış genişliğe göre kalıyor.
                if width > 200 { grid(today: today) } else { Spacer() }
            }
            .onAppear { if g.size.width.isFinite { width = g.size.width } }
            .onChange(of: g.size.width) { _, w in if w.isFinite { width = w } }
        }
        .onAppear {
            if range.isEmpty { buildRange() }
            if anchor == nil { anchor = model.timelineDay }
            syncShift()
        }
        .onChange(of: span) { buildRange() }
        // Genişlik ya da gün sayısı değişince başlık ve şerit çapadan hizalanır (eski kayma kalmasın).
        .onChange(of: colW) { syncShift() }
        // Gün şeridi, "Bugün", ay takvimi: oraya kayılır.
        .onChange(of: model.timelineDay) { _, new in
            guard new != anchor else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { anchor = new }
        }
        .screenBackground()
        .pageBar("Takvim")
        .toolbar {
            // Apple Takvim'deki "‹ Kasım": ay takvimine çıkar (burada ay takvimi sayfası).
            ToolbarItem(placement: .topBarLeading) {
                Button { picking = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").fontWeight(.semibold)
                        Text(monthName)
                    }
                }
                .accessibilityLabel(monthName + ", ay takvimi")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { span = span == 2 ? 1 : 2 }
                } label: {
                    Image(systemName: span == 2 ? "rectangle.split.2x1" : "rectangle")
                }
                .accessibilityLabel(span == 2 ? "Tek gün göster" : "İki gün göster")
                NavigationLink(value: DayRoute(key: min(model.timelineDay, today))) {
                    Image(systemName: "map")
                }
                .accessibilityLabel("Günün rotası")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar(today: today) }
        .navigationDestination(for: DayRoute.self) { r in
            TimelineScreen(pinned: r.key).askContext(.day(r.key, title: DefterFormat.dayTitle(r.key)))
        }
        .task(id: keys) { await load() }
        .refreshable { for k in keys where k <= today { await model.load(k) } }
        .sheet(item: $stayToEdit) { s in StaySheet(stay: s, day: DayLogic.dayKey(for: s.start)) }
        .sheet(isPresented: $picking) {
            DayPickerSheet(selected: model.timelineDay, allowsFuture: true) {
                // Şerit bir yıl ileriye kadar: ötesi son güne çekilir.
                model.timelineDay = min($0, range.last ?? $0); picking = false
            }
        }
    }

    // MARK: Parçalar

    func header(_ k: String, today: String) -> some View {
        NavigationLink(value: DayRoute(key: min(k, today))) {
            Text(DefterFormat.dayTitle(k) + " – " + MacCalendar.shortWeekday(k))
                .font(Theme.f(.subheadline).weight(.semibold))
                .foregroundStyle(k == today ? Theme.today : (k > today ? Theme.inkFaint : Theme.ink2))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(k > today)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.rule.opacity(0.7)).frame(width: Theme.hairline) }
        .accessibilityHint("Günün rotasını açar")
    }

    /// Tüm-gün etkinlikleri (yalnız varsa) ve takvim izni yoksa izin satırı.
    @ViewBuilder var allDay: some View {
        let any = keys.contains { k in store.visible(k).contains(where: \.isAllDay) }
        if store.eventAccess != .granted && !model.demoMode {
            Button {
                if store.eventAccess == .denied, let u = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(u)
                } else {
                    Task { _ = await store.requestAccess() }
                }
            } label: {
                Label(store.eventAccess == .denied ? "Takvim iznini Ayarlar'da aç" : "Takvimdeki etkinlikleri göster",
                      systemImage: "calendar.badge.plus")
                    .font(Theme.meta)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
        } else if any {
            HStack(alignment: .top, spacing: 0) {
                Text("tüm gün").font(Theme.f(.caption2)).foregroundStyle(Theme.inkFaint)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: Self.gutter - 6, alignment: .trailing).padding(.trailing, 6).padding(.top, 4)
                DayBand(shift: shift, range: range, colW: colW, extra: span + 1) { k in
                    VStack(spacing: 2) {
                        ForEach(store.visible(k).filter(\.isAllDay)) { e in
                            MacEventBlock(event: e, compact: true, height: 20).frame(height: 20)
                        }
                    }
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                // Sınır yalnız bantta: satırın tamamına verilince satır saat sütunu kadar
                // daralıp ortalanıyor, etkinlik sağa kayıyordu (Osman, 21 Kas).
                .frame(width: colW * CGFloat(span),
                       height: CGFloat(keys.map { k in store.visible(k).filter(\.isAllDay).count }.max() ?? 1) * 22)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Theme.Space.xs)
        }
    }

    func grid(today: String) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    HourGutter(today: today, showsNow: keys.contains(today), hourH: Self.hourH)
                        .frame(width: Self.gutter)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 0) {
                            ForEach(range, id: \.self) { k in
                                MacHourGrid(key: k, today: today, events: store.visible(k),
                                            day: store.showStays ? model.days[k] : nil,
                                            entries: store.showEntries ? entries(k) : [],
                                            compact: span > 1, hourHeight: Self.hourH, showsHours: false,
                                            onStay: { stayToEdit = $0 })
                                    .padding(.horizontal, 2)
                                    .frame(width: colW)
                                    .overlay(alignment: .leading) { Rectangle().fill(Theme.rule.opacity(0.7)).frame(width: Theme.hairline) }
                            }
                        }
                        .scrollTargetLayout()
                    }
                    // Genişlik ya da gün sayısı değişince şerit yeni sütun genişliğiyle kurulur.
                    .frame(width: colW * CGFloat(span))
                    .id("\(span)-\(Int(colW))")
                    .scrollTargetBehavior(DaySnap(colW: colW, shift: shift))
                    .scrollPosition(id: $anchor, anchor: .leading)
                    .scrollIndicators(.never)
                    .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { _, x in shift.x = x }
                    .onScrollPhaseChange { _, phase in if phase == .idle { commit() } }
                }
                .padding(.vertical, Theme.Space.s)
                .overlay(alignment: .topLeading) { anchors }
            }
            .scrollIndicators(.hidden)
            // İlk yerleşim bitmeden kaydırma tutmuyor: bir kare sonra şimdiye kayılır.
            .task {
                try? await Task.sleep(for: .milliseconds(60))
                proxy.scrollTo(startAnchor(today), anchor: .top)
            }
            .onChange(of: scrollToNow) { withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(startAnchor(today), anchor: .top) } }
        }
    }

    /// Saat başlarına görünmez çapalar: açılışta şimdiye (bugün değilse 08:00'e) kayılır.
    var anchors: some View {
        // Her saat kendi yüksekliğinde bir çapa (offset/padding çapanın yerini değiştirmiyor).
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { i in Color.clear.frame(width: 1, height: Self.hourH).id("saat\(i)") }
        }
        .allowsHitTesting(false)
    }

    func startAnchor(_ today: String) -> String {
        guard keys.contains(today) else { return "saat3" }   // 08:00
        let h = Int(MacCalendar.minutes(Date(), day: today) / 60)
        return "saat\(max(0, min(23, h - 2)))"
    }

    func syncShift() {
        if let a = anchor, let i = range.firstIndex(of: a) { shift.x = CGFloat(i) * colW }
    }

    /// Kayma durunca görünen ilk gün seçili gün olur (yükleme ve İkarus bağlamı onu izler).
    func commit() {
        guard let a = anchor, a != model.timelineDay else { return }
        model.timelineDay = a
    }

    func entries(_ k: String) -> [Entry] {
        (model.days[k]?.entries ?? []) + model.localEntries.filter { $0.day == k }
    }

    func bottomBar(today: String) -> some View {
        // Bütün sayfalardaki satır: solda Takvim'in düğmeleri, sağda her sayfadaki yerinde İkarus.
        IkarusRow {
            HStack(spacing: Theme.Space.s) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { model.timelineDay = today }
                    scrollToNow += 1
                } label: {
                    Text("Bugün").font(Theme.ui.weight(.medium)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, Theme.Space.l).frame(height: 44)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassCapsule()
                Spacer(minLength: 0)
                CalendarFilterMenu(store: store)
            }
        }
    }

    func load() async {
        let today = model.todayKey
        guard let first = keys.first, let last = keys.last else { return }
        // Takvim etkinlikleri cihazda, ucuz: geniş aralık (kaydırırken sütun boş kalmasın).
        await store.load(from: DayLogic.shift(first, by: -28), to: DayLogic.shift(last, by: 28), demo: model.demoMode)
        for k in keys where k <= today && model.days[k] == nil { await model.load(k) }
        // Yanındaki günler de: kaydırınca boş sütun görünmesin.
        for k in MacCalendar.days(from: DayLogic.shift(first, by: -7), count: span + 14)
            where k <= today && model.days[k] == nil { await model.load(k) }
    }
}

@Observable final class DayShift {
    var x: CGFloat = 0
    /// Kaymadan sütun sırası; taşmaya karşı sınırlı.
    static func index(_ x: CGFloat, _ colW: CGFloat, count: Int) -> Int {
        guard colW > 0, x.isFinite else { return 0 }
        return Int(max(0, min(CGFloat(max(0, count - 1)), (x / colW).rounded(.down))))
    }
}

/// Sütunlar arasında bırakınca en yakın güne oturur; ivme sistemin kendi kaymasından gelir.
struct DaySnap: ScrollTargetBehavior {
    var colW: CGFloat
    /// Bırakıldığı anki konum (ivmenin götürdüğü yol buna göre kısaltılır).
    let shift: DayShift
    /// Sistem ivmesi Apple Takvim'e göre fazla uzağa atıyordu (Osman, 21 Kas: "biraz hızlı").
    static let damping: CGFloat = 0.45
    static let maxDays: CGFloat = 7

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard colW > 1 else { return }
        let maxX = max(0, context.contentSize.width - context.containerSize.width)
        // Bugün / gün şeridi / ay takvimi kaydırması (hız yok): olduğu gibi güne oturur.
        guard context.velocity.dx != 0 else {
            target.rect.origin.x = min(maxX, max(0, (target.rect.minX / colW).rounded() * colW)); return
        }
        let start = shift.x
        var travel = (target.rect.minX - start) * Self.damping
        travel = max(-Self.maxDays * colW, min(Self.maxDays * colW, travel))
        target.rect.origin.x = min(maxX, max(0, ((start + travel) / colW).rounded() * colW))
    }
}

/// Başlık ve tüm-gün satırı: uzun şeridin yalnız görünen çevresi, kayma konumuna göre kaydırılır.
struct DayBand<Content: View>: View {
    let shift: DayShift
    var range: [String]
    var colW: CGFloat
    var extra: Int
    @ViewBuilder var content: (String) -> Content

    var body: some View {
        let i = DayShift.index(shift.x, colW, count: range.count)
        let lo = max(0, i - 1), hi = min(range.count, i + extra + 1)
        // Taşan içerik ortalanmasın: soldan sabitlenir, kayma kadar kaydırılır.
        Color.clear
            .overlay(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(lo < hi ? Array(range[lo..<hi]) : [], id: \.self) { k in content(k).frame(width: colW) }
                }
                .fixedSize(horizontal: true, vertical: false)
                .offset(x: CGFloat(lo) * colW - shift.x)
            }
            .clipped()
    }
}

/// Gün şeridi kaymayı canlı izler: vurgu parmakla birlikte gün gün ilerler.
struct LiveDayStrip: View {
    let shift: DayShift
    var range: [String]
    var colW: CGFloat
    var span: Int
    var today: String
    var fallback: String
    var onPick: (String) -> Void

    var body: some View {
        let live = shift.x > 0 && colW > 1
        let frac = live ? shift.x / colW : CGFloat(range.firstIndex(of: fallback) ?? 0)
        let i = max(0, min(range.count - 1, Int(frac.rounded())))
        let first = range.indices.contains(i) ? range[i] : fallback
        // Haftanın ilk gününe göre kesirli konum: hap parmakla birlikte akar.
        let week = MacCalendar.weekKeys(containing: first)
        let weekStart = week.first.flatMap { range.firstIndex(of: $0) }
        let pos = weekStart.map { frac - CGFloat($0) } ?? CGFloat(week.firstIndex(of: first) ?? 0)
        CalendarDayStrip(first: Binding(get: { first }, set: onPick), span: span, today: today, pos: pos)
    }
}

/// Saat etiketleri (05 … 04) ve bugünse şimdiki saat kızıl hapta (Apple Takvim gibi).
struct HourGutter: View {
    var today: String
    var showsNow: Bool
    var hourH: CGFloat

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ForEach(1..<24, id: \.self) { i in
                Text(String(format: "%02d:00", (DayLogic.boundaryHour + i) % 24))
                    .font(Theme.f(.caption2).monospacedDigit()).foregroundStyle(Theme.inkFaint)
                    .padding(.trailing, 6)
                    .offset(y: CGFloat(i) * hourH - 7)
            }
            if showsNow {
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    let y = CGFloat(max(0, min(24 * 60, MacCalendar.minutes(ctx.date, day: today)))) / 60 * hourH
                    Text(DefterFormat.clock(ctx.date))
                        .font(Theme.f(.caption2).monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Theme.today))
                        .padding(.trailing, 2)
                        .offset(y: y - 8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .frame(height: hourH * 24, alignment: .top)
        .accessibilityHidden(true)
    }
}

/// Haftanın gün şeridi: harf + gün; görünen günler tek bir yuvarlak zeminde, bugün kızıl daire.
/// Bir güne dokunmak oradan başlatır; şeridi yana kaydırmak haftayı değiştirir.
struct CalendarDayStrip: View {
    @Binding var first: String
    var span: Int
    var today: String
    /// Görünen ilk günün haftadaki kesirli yeri (0 = pazartesi); kayarken ara değer alır.
    var pos: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let dot: CGFloat = 36

    var week: [String] { MacCalendar.weekKeys(containing: first) }

    var body: some View {
        let w = week
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(Array(w.enumerated()), id: \.element) { i, d in
                    Text(WeekStrip.letters[i].prefix(1)).font(Theme.f(.caption2).weight(.semibold))
                        .foregroundStyle(d > today ? Theme.inkFaint : Theme.ink2)
                        .frame(maxWidth: .infinity)
                }
            }
            // Apple Takvim (Osman, 21 Kas): görünen günler rakam satırında tek hap; hap seçili
            // günün dairesinden başlar ve kaydırırken gün gün atlamadan akar.
            ZStack(alignment: .leading) {
                GeometryReader { g in
                    let cell = g.size.width / 7, r = Self.dot / 2
                    let x0 = pos * cell + cell / 2 - r
                    let width = CGFloat(span - 1) * cell + Self.dot
                    Capsule().fill(Theme.ink.opacity(0.16))
                        .frame(width: width, height: Self.dot)
                        .offset(x: x0)
                    Circle().fill(first == today ? Theme.today : Theme.ink)
                        .frame(width: Self.dot, height: Self.dot)
                        .offset(x: x0)
                }
                .frame(height: Self.dot)
                HStack(spacing: 0) {
                    ForEach(w, id: \.self) { d in
                        let selected = d == first, isToday = d == today
                        Text(String(Int(d.suffix(2)) ?? 0))
                            .font(Theme.f(.title3).monospacedDigit().weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? (isToday ? Color.white : Theme.onInk)
                                               : (isToday ? Theme.today : (d > today ? Theme.inkFaint : Theme.ink)))
                            .frame(maxWidth: .infinity, minHeight: Self.dot)
                    }
                }
            }
            .clipped()
        }
        .padding(.vertical, Theme.Space.xs)
        // Dokunma: her sütun bir düğme (harf + rakam).
        .overlay {
            HStack(spacing: 0) {
                ForEach(w, id: \.self) { d in
                    Button { withAnimation(reduceMotion ? nil : .snappy) { first = d } } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(DefterFormat.dayTitle(d) + " " + DefterFormat.weekdayName(d) + (d == today ? ", bugün" : ""))
                    .accessibilityAddTraits(d == first ? .isSelected : [])
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 24).onEnded { g in
            guard abs(g.translation.width) > 50, abs(g.translation.width) > abs(g.translation.height) else { return }
            let target = DayLogic.shift(first, by: g.translation.width > 0 ? -7 : 7)
            withAnimation(reduceMotion ? nil : .snappy) { first = target }
        })
    }
}

/// Neler görünsün: konum durakları, kayıtlar, takvimler (Takvim'in takvim listesi gibi).
struct CalendarFilterMenu: View {
    var store: MacCalendarStore

    var body: some View {
        Menu {
            Toggle(isOn: Binding(get: { store.showStays }, set: { store.showStays = $0 })) {
                Label("Konum durakları", systemImage: "mappin.and.ellipse")
            }
            Toggle(isOn: Binding(get: { store.showEntries }, set: { store.showEntries = $0 })) {
                Label("Kayıtlar", systemImage: "waveform")
            }
            let sources = Dictionary(grouping: store.calendars, by: \.source)
            ForEach(sources.keys.sorted(), id: \.self) { src in
                Section(src) {
                    ForEach(sources[src] ?? []) { cal in
                        Toggle(cal.title, isOn: Binding(get: { !store.hiddenCalendars.contains(cal.id) },
                                                        set: { store.setCalendar(cal.id, shown: $0) }))
                    }
                }
            }
            if store.isFiltering {
                Divider()
                Button("Hepsini göster") { store.showStays = true; store.showEntries = true; store.hiddenCalendars = [] }
            }
        } label: {
            Image(systemName: store.isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                .foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44)
                .contentShape(Capsule())
        }
        .glassCapsule()
        .accessibilityLabel("Neler görünsün")
    }
}
#endif
