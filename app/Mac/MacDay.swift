import SwiftUI
import MapKit

/// Gün çalışma alanı: telefonun Bugün, Sayfa, Çizelge ve gün sayfası ekranlarının Mac'teki tek karşılığı.
/// Ana sütun (özet, yazı, kayıtlar) ve yanında çizelge (harita + duraklar); her sütun kendi kayar.
/// Pencere daralınca (ya da İkarus bölmesi açılınca) sütunlar birleşir: `MacLayout.dayColumns`.
struct MacDayView: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    var key: String

    @State private var editing = false
    @State private var stayToEdit: Stay?
    @State private var camera: MapCameraPosition = .automatic
    /// Gün haritası büyük pencerede (Osman, 21 Kas: "tıklayınca büyüse, konumları görebilsem").
    @State private var mapOpen = false

    var body: some View {
        GeometryReader { g in
            let columns = MacLayout.dayColumns(g.size.width)
            Group {
                if let day = model.days[key] {
                    HStack(alignment: .top, spacing: Theme.Space.xl - 4) {
                        switch columns {
                        case 2:
                            MacColumn(title: "Günlük", trailing: { docActions }) {
                                docContent(day)
                                SectionHeading(title: "Akış") { entryCount(day) }.padding(.top, Theme.Space.m)
                                flowContent(day)
                            }
                            .frame(maxWidth: .infinity)
                            // Çizelge sağ kenara yaslı; geniş pencerede biraz büyür, boşluk kalmaz.
                            MacColumn(title: "Takvim", trailing: { timelineStats(day) }) { timelineContent(day) }
                                .frame(width: MacLayout.timelineWidth(g.size.width))
                        default:
                            MacColumn(title: "Günlük", trailing: { docActions }) {
                                docContent(day)
                                SectionHeading(title: "Akış") { entryCount(day) }.padding(.top, Theme.Space.s)
                                flowContent(day)
                                SectionHeading(title: "Takvim") { timelineStats(day) }.padding(.top, Theme.Space.s)
                                timelineContent(day)
                            }
                        }
                    }
                } else if let err = model.dayErrors[key] {
                    NoticeView(title: "Gün yüklenemedi", message: err, isError: true, actionTitle: "Ayarlar") { model.showSettings = true }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(.horizontal, Theme.edge)
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .photoDrop(day: key, radius: Theme.radius)
        }
        .task(id: key) {
            await nav.calendar.load(from: key, to: key, demo: model.demoMode)
            await model.load(key)
            // Bugünün sayfası boşsa yazmaya hazır açılır.
            if key == model.todayKey, model.docEditor(key).text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               model.days[key] != nil, AppModel.arg("-macSnapshot") == nil { editing = true }
        }
        .onChange(of: nav.editDoc) { editing = true }
        .onDisappear { Task { await model.docEditor(key).flush() } }
        .sheet(item: $stayToEdit) { StaySheet(stay: $0, day: key) }
    }

    // MARK: Günlük (yazı)

    /// Sütun başlığının sağı: kayıt durumu, sözcük sayısı, Düzenle / Bitti.
    @ViewBuilder var docActions: some View {
        let ed = model.docEditor(key)
        SaveStateLabel(state: ed.state)
        let words = ed.text.split { $0.isWhitespace || $0.isNewline }.count
        if words > 0 { Text("\(words) sözcük").font(Theme.meta).foregroundStyle(Theme.free) }
        MacAddPhotoButton(day: key)
        if editing {
            Button("Bitti") { finish() }.buttonStyle(.inlineLink).fontWeight(.semibold)
                .keyboardShortcut(.escape, modifiers: [])
        } else {
            Button("Düzenle") { editing = true }.buttonStyle(.inlineLink).help("Günlüğü düzenle (⌘E)")
        }
    }

    func finish() {
        editing = false
        Task { await model.docEditor(key).flush() }
    }

    @ViewBuilder func docContent(_ day: Day) -> some View {
        MacDayFields(fields: day.fields)
        MacDocCard(key: key, editing: $editing)
        MacDayPhotos(day: day)
    }

    // MARK: Kayıtlar

    func pairs(_ day: Day) -> [(Entry, String?)] {
        let flow = DayFlow.build(day: day, extra: model.localEntries.filter { $0.day == key })
        let out: [(Entry, String?)] = flow.rows.flatMap { row in
            row.entries.map { e -> (Entry, String?) in
                switch row.item {
                case .stay(let s): (e, s.place.name)
                case .move(let m): (e, DefterFormat.modeName(m.mode))
                }
            }
        } + flow.loose.map { ($0, nil) }
        return out.sorted { $0.0.createdAt < $1.0.createdAt }
    }

    @ViewBuilder func entryCount(_ day: Day) -> some View {
        let n = pairs(day).count
        if n > 0 { Text("\(n)").font(Theme.meta).foregroundStyle(Theme.free) }
    }

    @ViewBuilder func entriesContent(_ day: Day) -> some View {
        if key == model.todayKey {
            MacQuickNote()
            // Kayıtta geçen eser: sorar, Osman "Ekle" demeden yazmaz.
            ForEach(model.suggestions) { SuggestionCard(suggestion: $0, today: key) }
        }
        let list = pairs(day)
        ForEach(list, id: \.0.id) { pair in
            let shots = day.photos.filter { $0.entryId == pair.0.id }
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                EntryRow(entry: pair.0, placeLabel: pair.1)
                    .padding(.top, -Theme.Space.s)   // EntryRow'un kendi üst boşluğu
                if !shots.isEmpty { PhotoStrip(photos: shots, height: 84) }
            }
            .cardPadded()
            .photoDrop(day: key, entryId: pair.0.id)
        }
        if list.isEmpty {
            NoticeView(title: key == model.todayKey ? "Bugün henüz kayıt yok" : "Bu günde kayıt yok",
                       message: "Sesli kayıt ⇧⌘R, yazılı not ⇧⌘N, yeni sayfa ⌘N. Telefondan bıraktıkların da burada belirir.")
        }
    }

    /// Telefondaki Akış (Osman, 21 Kas: "noktalı ve çizgili tasarımını seviyorum"): duraklar dolu
    /// nokta, yolculuklar halka, kayıtlar bulundukları durağın altında; tek dikey çizgi.
    @ViewBuilder func flowContent(_ day: Day) -> some View {
        if key == model.todayKey {
            MacQuickNote()
            ForEach(model.suggestions) { SuggestionCard(suggestion: $0, today: key) }
        }
        let flow = DayFlow.build(day: day, extra: model.localEntries.filter { $0.day == key })
        let mesaj = MesajYerlesim.maddeler(day)
        if flow.rows.isEmpty && flow.loose.isEmpty && !(mesaj.isEmpty && day.harcamalar.isEmpty) {
            // Konum verisi olmayan gün: mesaj maddeleri saat sırasıyla, harcamalar altta (22 Kas).
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                ForEach(mesaj) { MesajMaddeRow(madde: $0) }
                if !day.harcamalar.isEmpty { HarcamaOzeti(day: day) }
            }
            .cardPadded()
        } else if flow.rows.isEmpty && flow.loose.isEmpty {
            NoticeView(title: key == model.todayKey ? "Gün yeni başlıyor" : "Bu günde akış yok",
                       message: "Konum geldikçe duraklar ve yolculuklar, kayıtların da onların altında belirir.")
        } else {
            FlowList(flow: flow, day: key, onStay: { stayToEdit = $0 }, entryView: { e in
                AnyView(VStack(alignment: .leading, spacing: Theme.Space.s) {
                    EntryRow(entry: e)
                    let shots = day.photos.filter { $0.entryId == e.id }
                    if !shots.isEmpty { PhotoStrip(photos: shots, height: 84).padding(.bottom, Theme.Space.s) }
                }
                .photoDrop(day: key, entryId: e.id))
            }, rowExtra: { r in
                // Mesajlardan günlük maddeleri ve harcamalar o saatin durağında (22 Kas).
                let m = MesajYerlesim.satirda(mesaj, r, gun: key)
                let hc = HarcamaYerlesim.satirda(day, r)
                return AnyView(VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    ForEach(m) { MesajMaddeRow(madde: $0) }
                    ForEach(hc) { HarcamaRow(h: $0) }
                    // Durakta çekilenler, bu Mac'in Fotoğraflar kitaplığından (kopyalanmaz; 23 Kas).
                    if case .stay(let s) = r.item { StayLibraryPhotos(stay: s, height: 84, limit: 12) }
                })
            }).cardPadded()
            let yerlesen = Set(flow.rows.flatMap { MesajYerlesim.satirda(mesaj, $0, gun: key).map(\.madde) })
            let kalan = mesaj.filter { !yerlesen.contains($0.madde) }
            if !kalan.isEmpty || !day.harcamalar.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    if !kalan.isEmpty {
                        Text("Mesajlardan").font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                        ForEach(kalan) { MesajMaddeRow(madde: $0) }
                    }
                    if !day.harcamalar.isEmpty { HarcamaOzeti(day: day) }
                }
                .cardPadded()
            }
        }
    }

    // MARK: Çizelge

    @ViewBuilder func timelineStats(_ day: Day) -> some View {
        let km = day.moves.compactMap(\.distanceM).reduce(0, +)
        let parts = [day.stays.isEmpty ? nil : "\(day.stays.count) durak", DefterFormat.distance(km)].compactMap { $0 }
        if !parts.isEmpty { Text(parts.joined(separator: " · ")).font(Theme.meta).foregroundStyle(Theme.free) }
    }

    /// Takvim'in gün görünümü: üstte harita, tüm-gün etkinlikleri ve anımsatıcılar; altında saat
    /// ızgarası (solda duraklar, sağda Takvim etkinlikleri ve kayıtlar, şimdiki an çizgisi).
    @ViewBuilder func timelineContent(_ day: Day) -> some View {
        if !day.timeline.isEmpty {
            // Küçük harita oynar (kaydırma, yakınlaştırma, durağa tıklama; Osman 21 Kas: "küçük hâlinde
            // hareket ettirmeyi seviyordum"). Büyük harita yalnız köşedeki düğmeyle açılır.
            DayMap(day: day, camera: $camera, onStay: { stayToEdit = $0 })
                .frame(height: 190)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    Button { mapOpen = true } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.ink2)
                            .padding(7)
                            .background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Haritayı büyüt")
                    .accessibilityLabel("Haritayı büyüt")
                    .padding(Theme.Space.s)
                }
                .card()
            .sheet(isPresented: $mapOpen) {
                MacDayMapSheet(key: day.day)
            }
        }
        MacAllDayStrip(key: key)
        MacHourGrid(key: key, today: model.todayKey, events: nav.calendar.visible(key),
                    day: nav.calendar.showStays ? day : nil,
                    entries: nav.calendar.showEntries ? pairs(day).map(\.0) : [], onStay: { stayToEdit = $0 })
            .padding(.vertical, Theme.Space.m)
            .padding(.trailing, Theme.Space.s)
            .card()
        if day.timeline.isEmpty {
            Text("Bu gün için konum yok. iPhone konum gönderdikçe duraklar ızgaranın solunda belirir.")
                .font(Theme.meta).foregroundStyle(Theme.free)
        }
    }
}

/// Günün türetilmiş alanları (özet, kişiler, yerler, etiketler): tek kartta, çipler simgeyle ayrılır.
struct MacDayFields: View {
    var fields: DayFields

    var body: some View {
        let hasOzet = fields.ozet?.isEmpty == false
        let chips = !fields.kisiler.isEmpty || !fields.yerler.isEmpty || !fields.etiketler.isEmpty
        if hasOzet || chips {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                if let ozet = fields.ozet, hasOzet {
                    FieldRow(label: "Özet") {
                        Text(ozet).journalText().fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                if chips {
                    FlowLayout(spacing: Theme.Space.xs + 2) {
                        ForEach(fields.kisiler, id: \.self) { Chip(text: $0, symbol: "person") }
                        ForEach(fields.yerler, id: \.self) { Chip(text: $0, symbol: "mappin") }
                        ForEach(fields.etiketler, id: \.self) { Chip(text: $0, symbol: "number") }
                    }
                }
            }
            .cardPadded()
        }
    }
}

/// Gün belgesi: okurken Markdown, yazarken düz metin; yazdıkça kendiliğinden kaydolur (`DocEditor`).
struct MacDocCard: View {
    @Environment(AppModel.self) private var model
    var key: String
    @Binding var editing: Bool
    @FocusState private var focused: Bool

    var body: some View {
        let ed = model.docEditor(key)
        Group {
            if editing {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    TextField("Bugün neler oldu?", text: Binding(get: { ed.text }, set: { ed.edit($0) }), axis: .vertical)
                        .textFieldStyle(.plain)
                        .journalText()
                        .lineLimit(4...)
                        .focused($focused)
                        .onAppear { focused = true }
                    if isBlank(ed.text), let day = model.days[key] { prompts(day, ed) }
                }
            } else if ed.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    Button { editing = true } label: {
                        Text("Bu güne bir şey yaz…")
                            .font(Theme.journal).foregroundStyle(Theme.inkSecondary)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if let day = model.days[key] { prompts(day, ed) }
                }
            } else {
                MarkdownView(source: ed.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    // Tek tıklama metin seçimi içindir; düzenleme çift tıklamayla.
                    .simultaneousGesture(TapGesture(count: 2).onEnded { editing = true })
                    .accessibilityHint("Düzenlemek için çift tıkla")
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

    func isBlank(_ t: String) -> Bool { t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// İkarus'un önerisi: soru belgeye alıntı olarak girer, yazmaya geçilir.
    func prompts(_ day: Day, _ ed: DocEditor) -> some View {
        MacWritingPrompts(day: day) { p in
            ed.edit(WritingPrompts.insertion(p, into: ed.text))
            editing = true
            focused = true
        }
    }
}

/// Kayıtlar sütununun başındaki hızlı not: sayfa açmadan yaz, ↩ ile bugüne düşer.
struct MacQuickNote: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""

    var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            TextField("Hızlı not…", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .journalText()
                .lineLimit(1...8)
                .onSubmit(save)
            HStack {
                Text("↩ kaydeder · ⌥↩ yeni satır").font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                Spacer(minLength: 0)
                Button("Kaydet", action: save).buttonStyle(.inlineLink).disabled(empty).opacity(empty ? 0.45 : 1)
            }
        }
        .cardPadded()
    }

    func save() {
        guard !empty else { return }
        let t = text
        text = ""
        Task { await model.saveText(t) }
    }
}


/// Günün büyük haritası: duraklar adlarıyla, yolculuk çizgileri; kaydırılır, yakınlaştırılır.
/// Başlıkta ‹ › ile önceki/sonraki güne geçilir (Osman, 21 Kas), ⌘[ ⌘] de çalışır. Yanda durak
/// listesi: tıklayınca oraya gider; durağa (haritada ya da listede sağ tık) düzenleme açılır.
struct MacDayMapSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var key: String
    @State private var camera: MapCameraPosition = .automatic
    @State private var stayToEdit: Stay?

    var day: Day? { model.days[key] }
    var canGoForward: Bool { key < model.todayKey }

    var body: some View {
        HStack(spacing: 0) {
            DayMap(day: day, camera: $camera, onStay: { stayToEdit = $0 })
                .overlay {
                    if day == nil { ProgressView() }
                    else if day?.timeline.isEmpty == true {
                        Text("Bu gün için konum yok").font(Theme.meta).foregroundStyle(Theme.free)
                            .padding(Theme.Space.s).background(.regularMaterial, in: Capsule())
                    }
                }
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Space.s) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(DefterFormat.dayTitle(key) + (key.prefix(4) != model.todayKey.prefix(4) ? " " + key.prefix(4) : ""))
                            .font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text([DefterFormat.relativeDay(key, today: model.todayKey), DefterFormat.weekdayName(key)]
                                .compactMap { $0 }.joined(separator: " · "))
                            .font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        Button { go(-1) } label: {
                            Image(systemName: "chevron.left").frame(width: 30, height: 26).contentShape(Rectangle())
                        }
                        .keyboardShortcut("[", modifiers: .command)
                        .help("Önceki gün (⌘[)")
                        Button { go(1) } label: {
                            Image(systemName: "chevron.right").frame(width: 30, height: 26).contentShape(Rectangle())
                        }
                        .keyboardShortcut("]", modifiers: .command)
                        .disabled(!canGoForward)
                        .opacity(canGoForward ? 1 : 0.35)
                        .help("Sonraki gün (⌘])")
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink2)
                    .padding(.horizontal, 4)
                    .glassCapsule()
                }
                .padding(Theme.Space.m)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(day?.stays ?? []) { s in
                            Button {
                                withAnimation(.easeInOut(duration: 0.4)) {
                                    camera = .region(GeoBox(centerLat: s.place.lat, centerLon: s.place.lon,
                                                            latSpan: 0.006, lonSpan: 0.006).region)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(s.place.name ?? "Adsız yer").font(Theme.ui).foregroundStyle(Theme.ink).lineLimit(1)
                                    Text(DefterFormat.range(s.start, s.end)).font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, Theme.Space.m).padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu { Button("Yeri düzenle…") { stayToEdit = s } }
                        }
                    }
                }
                Divider()
                HStack {
                    Spacer()
                    Button("Kapat") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                .padding(Theme.Space.m)
            }
            .frame(width: 260)
            .background(Theme.sheet)
        }
        .frame(minWidth: 820, idealWidth: 980, minHeight: 560, idealHeight: 680)
        .task(id: key) { if model.days[key] == nil { await model.load(key) } }
        .sheet(item: $stayToEdit) { StaySheet(stay: $0, day: key) }
    }

    /// Gün değişince kadraj yeniden o günün noktalarına oturur.
    func go(_ n: Int) {
        let next = DayLogic.shift(key, by: n)
        guard n < 0 || next <= model.todayKey else { return }
        camera = .automatic
        key = next
    }
}
