import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(Kilit.self) private var kilit
    #endif
    @State private var token = ""
    /// Notlar'daki dişliden sayfa olarak açıldı: "Bitti" düğmesi gösterilir.
    var presented = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section("Görünüm") {
                    HapPicker(options: Stil.allCases.map { ($0, $0.title) }, selection: $model.look.stil, label: "Görünüm")
                        .padding(.vertical, Theme.Space.xs)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    ColorPicker6(look: $model.look)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                    BackgroundPicker(look: $model.look)
                }
                .formRowBackground()

                #if os(iOS)
                if kilit.available {
                    Section {
                        Toggle("\(kilit.biometryName) ile kilitle", isOn: Binding(get: { kilit.enabled }, set: { kilit.enabled = $0 }))
                    } header: { Text("Gizlilik") } footer: {
                        if Theme.showsExplanations {
                        Text("Açılışta ve uygulama bir dakikadan uzun arka planda kaldığında sorulur. Siri, widget ve Denetim Merkezi kaydı kilitten etkilenmez.")
                        }
                    }
                    .formRowBackground()
                }
                #endif

                Section {
                    Toggle("Demo veri", isOn: $model.demoMode)
                } header: { Text("Veri") } footer: {
                    if Theme.showsExplanations {
                    Text("Açıkken uygulama sunucuya bağlanmaz; İstanbul'da örnek bir günle çalışır. Konum ve hareket toplanmaz.")
                    }
                }
                .formRowBackground()

                Section {
                    TextField("Sunucu adresi", text: $model.serverURL)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    SecureField(model.hasToken ? "Token kayıtlı (değiştirmek için yaz)" : "Token", text: $token)
                    Button("Token'ı kaydet") { model.setToken(token); token = "" }
                        .disabled(token.isEmpty)
                    Button("Bağlantıyı dene") { Task { await model.checkHealth() } }
                    if let h = model.healthText {
                        Text(h).metaText()
                    }
                } header: { Text("Sunucu") } footer: {
                    if Theme.showsExplanations {
                    Text("Örnek: https://alan-adin/defter — uçlar /v1 altında. Token yalnız bu cihazın Anahtar Zinciri'nde durur.")
                    }
                }
                .formRowBackground()
                .disabled(model.demoMode)

                Section {
                    #if os(iOS)
                    LabeledContent("Konum izni", value: model.location.permission.title)
                    LabeledContent("İzleme", value: model.location.monitoringTitle)
                    LabeledContent("Hareket izni", value: model.motion.permissionTitle)
                    if let action = model.location.nextAction {
                        Button(action.title) { model.requestLocationAccess() }
                    }
                    if model.location.permission == .whenInUse {
                        Text("Çizelge not almasan da oluşsun diye \"Her zaman\" gerekir.")
                            .metaText()
                    }
                    LabeledContent("Fotoğraf konumları", value: model.photoLocations.access.title)
                    if model.photoLocations.enabled {
                        if model.photoLocations.access == .denied {
                            Button("Ayarlar'da aç") {
                                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                            }
                        } else if model.photoLocations.scanning {
                            Text("Fotoğraflar taranıyor…").metaText()
                        } else if let s = model.photoLocations.lastScan {
                            Text("Son tarama: \(s.found) yeni çekim konumu").metaText()
                        }
                        Button("Fotoğraf konumlarını kapat", role: .destructive) { model.photoLocations.disable() }
                    } else {
                        Button("Fotoğraf konumlarını kullan") { Task { await model.photoLocations.enable() } }
                        Text("Çektiğin fotoğrafların yalnız saati ve konumu okunur, çizelgede boşlukları doldurur. Fotoğrafın kendisi telefondan çıkmaz.")
                            .metaText()
                    }
                    #else
                    Text("Mac konum yazmaz; zaman çizelgesini iPhone'un gönderdiğinden okur.")
                        .foregroundStyle(Theme.inkSecondary)
                    #endif
                } header: { Text("Konum") } footer: {
                    if Theme.showsExplanations {
                    #if os(iOS)
                    Text("Sürekli GPS açılmaz. Yalnız bir yere varış/ayrılış ve ~500 m'lik yer değişikliklerinde tek bir konum alınır.")
                    #endif
                    }
                }
                .formRowBackground()

                Section {
                    let q = model.queueSnapshot
                    LabeledContent("Bekleyen", value: "\(q.total)")
                    LabeledContent("Kayıt", value: "\(q.entries)")
                    LabeledContent("Konum noktası", value: "\(q.points)")
                    LabeledContent("Hareket parçası", value: "\(q.segments)")
                    LabeledContent("Drive onayı beklenen ses", value: "\(q.awaitingAudio)")
                    if let e = q.lastError {
                        Text(e).font(Theme.meta).foregroundStyle(Theme.ink)
                    }
                    Button("Şimdi gönder") { Task { await model.flush() } }
                        .disabled(model.demoMode)
                } header: { Text("Kuyruk") } footer: {
                    if Theme.showsExplanations {
                    Text("Çevrimdışıyken her şey telefonda bekler. Ses dosyası, sunucu asıl sesin Drive'a yüklendiğini doğrulayınca silinir.")
                    }
                }
                .formRowBackground()

                Section {
                    LabeledContent("Sürüm", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    LabeledContent("API", value: "v1.1")
                }
                .formRowBackground()
            }
            .formStyle(.grouped)
            .sheetBackground()
            .navigationTitle("Ayarlar")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if presented {
                    ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() } }
                }
            }
            .task { await model.refreshLocal() }
        }
        .sheetChrome()
    }
}

/// Renk: altı ton. Daire rengin koyu tonudur; seçili olanın içinde güneş/ay açık/koyu durumunu
/// gösterir. Yeni renge dokunmak rengi seçer (fotoğraf kalkar); seçili renge yeniden dokunmak
/// açık ↔ koyu çevirir. Ayrı bir "Açık / koyu" ayarı yoktur.
struct ColorPicker6: View {
    @Binding var look: Look
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Şu an görünen açık/koyu (seçim yoksa sistem).
    private var koyu: Bool { look.koyu ?? (scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: 0) {
                ForEach(Renk.allCases) { r in button(r).frame(maxWidth: .infinity) }
            }
            Text(hint).font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Theme.Space.xs)
    }

    private var hint: String {
        if look.foto { return "Renge dokununca fotoğraf kalkar." }
        return "\(look.renk.title) · \(koyu ? "koyu" : "açık"). Seçili renge yeniden dokununca açık ↔ koyu."
    }

    private func button(_ r: Renk) -> some View {
        let on = !look.foto && look.renk == r
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                if on { look.koyu = !koyu } else { look.renk = r; look.arka = nil }
            }
        } label: {
            ZStack {
                Circle().fill(r == .sistem
                              ? AnyShapeStyle(LinearGradient(stops: [.init(color: Color(hex: r.acik), location: 0.5),
                                                                     .init(color: Color(hex: r.koyu), location: 0.5)],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                              : AnyShapeStyle(Color(hex: r.koyu)))
                    .overlay(Circle().strokeBorder(Theme.inkFaint.opacity(0.5), lineWidth: 1))
                    .frame(width: 34, height: 34)
                if on {
                    Circle().strokeBorder(Theme.ink, lineWidth: 2).frame(width: 42, height: 42)
                    Image(systemName: koyu ? "moon.fill" : "sun.max.fill")
                        .font(Theme.f(.footnote).weight(.semibold))
                        .foregroundStyle(Color(hex: koyu ? 0xF2EDE4 : 0xF2C26B))
                }
            }
            .frame(width: 46, height: 46)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(r.title)
        .accessibilityValue(on ? (koyu ? "seçili, koyu" : "seçili, açık") : "")
        .accessibilityHint(on ? "Açık ve koyu arasında geçer" : "Rengi seçer")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Arka plan: "Yok" (düz renk) ya da beş fotoğraftan biri. Fotoğrafın üstünde içerik hep koyudur.
struct BackgroundPicker: View {
    @Binding var look: Look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let cols = Array(repeating: GridItem(.flexible(), spacing: Theme.Space.s + 2), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text("Arka plan").font(Theme.caption).foregroundStyle(Theme.inkSecondary)
            LazyVGrid(columns: cols, spacing: Theme.Space.m) {
                tile(nil, title: "Yok") { Theme.ground }
                ForEach(Arka.allCases) { a in
                    tile(a, title: a.title) { Image(a.kucuk).resizable().scaledToFill() }
                }
            }
        }
        .padding(.vertical, Theme.Space.xs)
    }

    private func tile<V: View>(_ a: Arka?, title: String, @ViewBuilder swatch: () -> V) -> some View {
        let on = look.arka == a
        let shape = RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { look.arka = a }
        } label: {
            VStack(spacing: Theme.Space.xs) {
                Color.clear
                    .aspectRatio(1.5, contentMode: .fit)
                    .overlay { swatch() }
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(on ? Theme.accentFill : Theme.rule, lineWidth: on ? 2.5 : 1))
                    .overlay(alignment: .topTrailing) {
                        if on {
                            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(Theme.onAccent, Theme.accentFill)
                                .font(Theme.f(.body)).padding(4)
                        }
                    }
                Text(title).font(Theme.caption).foregroundStyle(on ? Theme.ink : Theme.inkSecondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(a == nil ? "Fotoğraf yok" : title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
