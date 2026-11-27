import SwiftUI
import MapKit
import CoreLocation

struct TimelineScreen: View {
    @Environment(AppModel.self) private var model
    @State private var camera: MapCameraPosition = .automatic
    @State private var stayToEdit: Stay?
    @State private var picking = false
    @State private var editingDoc = false
    /// Telefonda Takvim'den açılan günün rota sayfası (21 Kas): gün sabit, başlık ve şerit yok.
    var pinned: String? = nil
    /// Rota sayfasında gezilen gün (22 Kas, Osman: "Maps gibi rahat gezilmiyor"): açıldığı günden başlar.
    @State private var routeDay: String?
    /// Listede dokunulan durak: harita ona yaklaşır.
    @State private var focus: Stay?

    var body: some View {
        @Bindable var model = model
        let key = routeDay ?? pinned ?? model.timelineDay
        let dayBinding = Binding(get: { key }, set: { v in
            focus = nil
            if pinned != nil { routeDay = v } else { model.timelineDay = v }
        })
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                #if os(iOS)
                if pinned != nil {
                    // Google Maps zaman çizelgesi gibi: ‹ gün ›, tarihe dokununca takvim, yana kaydırınca gün değişir.
                    DaySwitcher(day: dayBinding, today: model.todayKey, onTitle: { picking = true })
                        .daySwipe(dayBinding, today: model.todayKey)
                }
                if pinned == nil {
                // Başlık günün kendisi; dokununca takvim. Altında hafta şeridi (yana kaydırınca hafta değişir).
                Button { picking = true } label: {
                    PageHeader(eyebrow: [DefterFormat.relativeDay(key, today: model.todayKey), DefterFormat.weekdayName(key)]
                                    .compactMap { $0 }.joined(separator: " · "),
                               title: DefterFormat.dayTitle(key) + (key.prefix(4) != model.todayKey.prefix(4) ? " " + key.prefix(4) : "")) {
                        Image(systemName: "chevron.down").font(Theme.f(.subheadline).weight(.semibold))
                            .foregroundStyle(Theme.free)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Takvimi açar")
                WeekStrip(day: $model.timelineDay, today: model.todayKey)
                    .padding(.horizontal, Theme.Space.xs)
                    .padding(.vertical, Theme.Space.s)
                    .card()
                }
                #else
                DaySwitcher(day: $model.timelineDay, today: model.todayKey, onTitle: { picking = true })
                    .padding(.top, Theme.Space.s)
                #endif

                DayMap(day: model.days[key], camera: $camera, focus: focus, onStay: { stayToEdit = $0 })
                    #if os(iOS)
                    // Rota sayfasında harita ekranın yarısı (Google Maps gibi), liste altında kayar.
                    .containerRelativeFrame(.vertical) { h, _ in pinned == nil ? 220 : max(300, h * 0.48) }
                    #else
                    .frame(minHeight: 320, idealHeight: 380)
                    #endif
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .card()
            }
            .padding(.horizontal, Theme.edge)
            .padding(.bottom, Theme.Space.m)
            .readableWidth()

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.sectionGap) {
                    if model.days[key] != nil {
                        if let flow = model.flow(for: key), !flow.rows.isEmpty {
                            let mesaj = model.days[key].map(MesajYerlesim.maddeler) ?? []
                            FlowList(flow: flow, day: key, showEntries: false, onStay: { s in
                                // Rota sayfasında durağa dokunmak haritayı oraya götürür; düzenleme iğneden.
                                if pinned != nil { withAnimation(.snappy) { focus = s } } else { stayToEdit = s }
                            }, rowExtra: { r in
                                // Mesajlardan günlük: o durakta ne konuşulmuş (22 Kas).
                                AnyView(VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                    ForEach(MesajYerlesim.satirda(mesaj, r, gun: key)) { MesajMaddeRow(madde: $0) }
                                    ForEach(model.days[key].map { HarcamaYerlesim.satirda($0, r) } ?? []) { HarcamaRow(h: $0) }
                                    #if os(iOS)
                                    if case .stay(let s) = r.item { StayLibraryPhotos(stay: s) }
                                    #endif
                                })
                            }).cardPadded()
                            // Durağa oturmayan harcamalar ve günün toplamı (22 Kas).
                            if let day = model.days[key], !day.harcamalar.isEmpty { HarcamaOzeti(day: day).cardPadded() }
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                NoticeView(title: "Bu gün için konum yok",
                                           message: "iPhone konum gönderdikçe duraklar burada belirir.")
                                #if os(iOS)
                                // İzin bağlamında istenir (HIG privacy): çizelge konuma ihtiyaç duyduğu yerde.
                                if let action = model.location.nextAction {
                                    Button { model.requestLocationAccess() } label: {
                                        Label(action.title, systemImage: "location")
                                    }
                                    .buttonStyle(.inlineLink)
                                    .frame(minHeight: 44)
                                }
                                #endif
                            }
                        }
                        // Aynı günün günlüğü haritanın altında (Osman, 19 Kas).
                        DayDocSection(key: key, editing: $editingDoc)
                        Button {
                            model.journalDay = key == model.todayKey ? nil : key
                            model.tab = .journal
                        } label: {
                            Label("Günün tamamını Günlük'te aç", systemImage: "calendar")
                        }
                        .buttonStyle(.inlineLink)
                        .frame(minHeight: 44)
                    } else if let err = model.dayErrors[key] {
                        NoticeView(title: "Gün yüklenemedi", message: err, isError: true)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, Theme.edge)
                .padding(.top, 2)
                .padding(.bottom, Theme.Space.l)
                .readableWidth()
            }
            .daySwipe(dayBinding, today: model.todayKey)
        }
        #if os(iOS)
        .background { if pinned != nil { ContentPopBlocker().frame(width: 0, height: 0) } }
        #endif
        .screenBackground()
        .pageBar(DefterFormat.dayTitle(key))
        #if os(iOS)
        .toolbar {
            if key != model.todayKey {
                ToolbarItem(placement: pinned == nil ? .topBarLeading : .topBarTrailing) {
                    Button("Bugün") { dayBinding.wrappedValue = model.todayKey }
                }
            }
        }
        #endif
        .task(id: key) {
            // Kadrajı DayMap kurar (gün değişince); burada .automatic'e çekmek o kadrajı bozuyordu.
            if model.days[key] == nil { await model.load(key) }
        }
        .refreshable { await model.load(key) }
        .sheet(item: $stayToEdit) { StaySheet(stay: $0, day: key) }
        .sheet(isPresented: $picking) { DayPickerSheet(selected: key) { dayBinding.wrappedValue = $0; picking = false } }
        .onChange(of: key) { editingDoc = false }
        .onAppear { if AppModel.arg("-pickDay") != nil { picking = true } }   // ekran görüntüsü için
    }
}

/// Çizelge'de tarihe basınca: konum verisi olan günleri işaretli takvim; yıl/ay başlıktan seçilir.
struct DayPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    var selected: String
    var allowsFuture = false
    var onSelect: (String) -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    MonthCalendar(selected: selected, marksKind: .location, allowsFuture: allowsFuture, onSelect: onSelect)
                        .padding(Theme.Space.s)
                        .card()
                    Text("İşaretli günlerde konum kaydı var. Ay adına basıp yılı ve ayı seçebilirsin.")
                        .font(Theme.meta).foregroundStyle(Theme.free)
                }
                .padding(.horizontal, Theme.edge)
                .padding(.top, Theme.Space.m)
            }
            .sheetBackground()
            .navigationTitle("Gün seç")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } } }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(minWidth: 420, minHeight: 460)
        #endif
        .sheetChrome()
    }
}

/// Gün gezinimi (TASARIM §8.1): başlık solda, içerikte; önceki/sonraki çubuk eylemi olarak sağda.
struct DaySwitcher: View {
    @Binding var day: String
    var today: String
    var onTitle: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.s) {
            Button { onTitle?() } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text([DefterFormat.relativeDay(day, today: today), DefterFormat.weekdayName(day)]
                            .compactMap { $0 }.joined(separator: " · "))
                        .font(Theme.caption).foregroundStyle(Theme.free)
                    Text(DefterFormat.dayTitle(day) + (day.prefix(4) != today.prefix(4) ? " " + day.prefix(4) : ""))
                        .font(Theme.pageTitle).tracking(Theme.pageTracking).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(onTitle == nil)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint(onTitle != nil ? "Takvimi açar" : "")
            Spacer()
            Button { day = DayLogic.shift(day, by: -1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.plain)
                .headerIcon()
                .accessibilityLabel("Önceki gün")
            Button { day = DayLogic.shift(day, by: 1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.plain)
                .headerIcon()
                .disabled(day >= today)
                .opacity(day >= today ? 0.4 : 1)
                .accessibilityLabel("Sonraki gün")
        }
    }
}

struct DayMap: View {
    var day: Day?
    @Binding var camera: MapCameraPosition
    /// Listede seçilen durak: harita ona yaklaşır (nil: günün tamamı).
    var focus: Stay? = nil
    var onStay: (Stay) -> Void

    var body: some View {
        Map(position: $camera) {
            if let day {
                ForEach(day.moves) { m in
                    MapPolyline(coordinates: m.path.compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) : nil })
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round,
                                                                 dash: m.mode == .walking || m.mode == .running ? [2, 5] : []))
                }
                ForEach(uniqueStays(day)) { s in
                    Annotation(s.place.name ?? "Adsız yer",
                               coordinate: CLLocationCoordinate2D(latitude: s.place.lat, longitude: s.place.lon),
                               anchor: .center) {
                        Button { onStay(s) } label: {
                            Circle().fill(Theme.ink).frame(width: 12, height: 12)
                                .overlay(Circle().stroke(Theme.sheet, lineWidth: 2.5))
                                .padding(16)   // dokunma alanı 44
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(s.place.name ?? "Adsız yer")
                    }
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapCompass() }
        // Kadraj noktalardan (Osman, 21 Kas): "otomatik" tek durakta binaya kadar yaklaşıyordu,
        // nerede olunduğu anlaşılmıyordu. En az ≈600 m (Osman, 21 Kas: 1,3 km fazla uzaktı).
        .onAppear { fit() }
        .onChange(of: fitKey) { fit(force: true) }   // yeni gün: el ile kaydırılmış olsa da günün tamamı
        .onChange(of: camera.positionedByUser) { if focus == nil { fit() } }
        .onChange(of: focus?.id) {
            if let s = focus {
                withAnimation(.snappy) {
                    camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: s.place.lat, longitude: s.place.lon),
                                                        latitudinalMeters: 700, longitudinalMeters: 700))
                }
            } else { fit() }
        }
    }

    var fitKey: String { "\(day?.day ?? "")-\(day?.stays.count ?? 0)-\(day?.moves.count ?? 0)" }

    /// Kullanıcı haritayı kendisi oynatmadıysa günün noktalarını kapsayan kadraj.
    func fit(force: Bool = false) {
        guard force || !camera.positionedByUser, let b = Self.box(day) else { return }
        camera = .region(b.region)
    }

    static func box(_ day: Day?) -> GeoBox? {
        guard let day else { return nil }
        var pts: [(lat: Double, lon: Double)] = day.stays.map { ($0.place.lat, $0.place.lon) }
        for m in day.moves { pts += m.path.compactMap { $0.count >= 2 ? ($0[0], $0[1]) : nil } }
        return GeoBox.around(pts, pad: 0.25, minSpan: 0.0055)
    }

    /// Aynı yere günde birden çok gelişte haritada tek işaret.
    func uniqueStays(_ d: Day) -> [Stay] {
        var seen = Set<String>(); var out: [Stay] = []
        for s in d.stays.reversed() where !seen.contains(s.place.id) { seen.insert(s.place.id); out.append(s) }
        return out
    }
}

/// Durağa dokununca: yeri adlandır ya da "burada değildim" düzelt.
struct StaySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var stay: Stay
    var day: String
    @State private var name = ""
    @State private var correction = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text(stay.place.name ?? "Adsız yer").font(Theme.sectionTitle).foregroundStyle(Theme.ink)
                        Text(DefterFormat.range(stay.start, stay.end) + " · "
                             + DefterFormat.duration((stay.end ?? Date()).timeIntervalSince(stay.start)))
                            .metaText()
                        if let by = stay.place.namedBy {
                            Text(by == "osman" ? "Adı sen verdin" : "Ad haritadan")
                                .font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                        }
                    }
                    .formRowBackground()
                }

                Section {
                    TextField("Yer adı (ör. Ev, Ofis)", text: $name)
                        .submitLabel(.done)
                        .onSubmit {
                            let n = name.trimmingCharacters(in: .whitespaces)
                            guard !n.isEmpty, n != stay.place.name else { return }
                            Task { await model.renamePlace(stay.place, to: n, day: day); dismiss() }
                        }
                    Button("Adı kaydet") {
                        let n = name
                        Task { await model.renamePlace(stay.place, to: n, day: day); dismiss() }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || name == stay.place.name)
                } header: { Text("Bu yerin adı") } footer: {
                    Text("Ad kalıcıdır; 120 m içindeki sonraki duraklar bu yere bağlanır ve bir daha sorulmaz.")
                }
                .formRowBackground()

                Section {
                    ForEach(nearby) { p in
                        Button {
                            Task { await model.fixStay(stay, placeId: p.id, name: nil, day: day); dismiss() }
                        } label: {
                            HStack {
                                Text(p.name ?? "Adsız yer").foregroundStyle(Theme.ink)
                                Spacer()
                                Text(distanceText(p)).metaText()
                            }
                        }
                    }
                    TextField("Başka bir yer (ör. Yandaki kafe)", text: $correction)
                        .submitLabel(.done)
                        .onSubmit {
                            let c = correction.trimmingCharacters(in: .whitespaces)
                            guard !c.isEmpty else { return }
                            Task { await model.fixStay(stay, placeId: nil, name: c, day: day); dismiss() }
                        }
                    Button("Düzelt") {
                        let c = correction
                        Task { await model.fixStay(stay, placeId: nil, name: c, day: day); dismiss() }
                    }
                    .disabled(correction.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: { Text("Burada değildim") } footer: {
                    Text("Düzeltme kalıcıdır; çizelge yeniden hesaplansa da korunur.")
                }
                .formRowBackground()
            }
            .formStyle(.grouped)
            .sheetBackground()
            .navigationTitle("Durak")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } } }
            .task {
                name = stay.place.name ?? ""
                if model.places.isEmpty { await model.loadPlaces() }
            }
        }
        .sheetChrome()
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 480)
        #endif
    }

    /// Adı olan yerler, durağa yakınlığa göre (en çok 5).
    var nearby: [Place] {
        model.places
            .filter { $0.id != stay.place.id && $0.name != nil }
            .sorted { dist($0) < dist($1) }
            .prefix(5).map { $0 }
    }

    func dist(_ p: Place) -> CLLocationDistance {
        CLLocation(latitude: p.lat, longitude: p.lon).distance(from: CLLocation(latitude: stay.place.lat, longitude: stay.place.lon))
    }

    func distanceText(_ p: Place) -> String { DefterFormat.distance(dist(p)) ?? "burada" }
}


#if os(iOS)
/// Bugün'ün başındaki ince harita (22 Kas): günün rotası bir bakışta; dokununca Günün rotası açılır.
struct TodayMapCard: View {
    var day: Day
    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        DayMap(day: day, camera: $camera, onStay: { _ in })
            .allowsHitTesting(false)
            .frame(height: 160)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(Theme.f(.footnote).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 32, height: 32)
                    .glassCapsule()
                    .padding(Theme.Space.s)
            }
            .card()
            .contentShape(Rectangle())
    }
}
#endif
