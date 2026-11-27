import SwiftUI
import Charts

/// İstatistik paneli (Osman, 23 Kas 2026; örnek Time Atlas panosu): gidilen yerler, yollar,
/// fotoğraflar ve harcamalar, bir yıl ya da bütün zaman için. Veri sunucunun gün özetlerinden
/// (`/v1/istatistik`); ilk açılışta sunucu bütün günleri bir kez özetler.
struct IstatistikView: View {
    @Environment(AppModel.self) private var model
    @State private var yil: String? = String(Calendar.current.component(.year, from: Date()))
    @State private var veri: Istatistik?
    @State private var hata: String?
    @State private var metrik: Metrik = .yol

    enum Metrik: String, CaseIterable, Identifiable {
        case yol = "Yol", foto = "Fotoğraf", yeniYer = "Yeni yer", harcama = "Harcama"
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionGap) {
                yilSecici
                if let v = veri {
                    ozet(v)
                    PageSection(title: v.yil == nil ? "Yıllara göre" : "Aylara göre") {
                        Picker("Ölçü", selection: $metrik) {
                            ForEach(Metrik.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    } content: {
                        zamanGrafigi(v).frame(height: 190).cardPadded()
                    }
                    if !v.kmTur.isEmpty {
                        PageSection("Yolculuk türleri") { turGrafigi(v).cardPadded() }
                    }
                    if !v.enCok.isEmpty {
                        PageSection("En çok vakit geçirilen yerler") { enCok(v).cardPadded() }
                    }
                    Text("Ev dışındaki duraklar; yol ve durak konumdan, fotoğraf kitaplıktan, harcama karttan.")
                        .font(Theme.meta).foregroundStyle(Theme.inkFaint)
                } else if let hata {
                    NoticeView(title: "İstatistik yüklenemedi", message: hata, isError: true,
                               actionTitle: "Yeniden dene") { Task { await yukle() } }
                } else {
                    ProgressView("Günler özetleniyor").frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .padding(.horizontal, Theme.edge)
            .padding(.bottom, Theme.Space.xl)
        }
        .screenBackground()
        .navigationTitle("İstatistik")
        .task(id: yil) { await yukle() }
    }

    func yukle() async {
        guard let api = model.api else { hata = APIError.notConfigured.localizedDescription; return }
        hata = nil
        do { veri = try await api.istatistik(yil: yil) } catch { hata = error.localizedDescription }
    }

    // MARK: Parçalar

    var yilSecici: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.xs) {
                secim("Tümü", nil)
                ForEach(veri?.yillar ?? [], id: \.self) { secim($0, $0) }
            }
        }
        .holdsDaySwipe()
    }

    func secim(_ ad: String, _ deger: String?) -> some View {
        let on = yil == deger
        return Button { withAnimation(.snappy) { yil = deger } } label: {
            Text(ad).font(Theme.ui.weight(on ? .semibold : .regular))
                .padding(.horizontal, Theme.Space.m).padding(.vertical, 6)
                .foregroundStyle(on ? Color.white : Theme.ink)
                .background(Capsule().fill(on ? Theme.accentFill : Theme.sheet))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    func ozet(_ v: Istatistik) -> some View {
        let o = v.ozet
        let kolon = [GridItem(.adaptive(minimum: 150), spacing: Theme.Space.s)]
        return LazyVGrid(columns: kolon, alignment: .leading, spacing: Theme.Space.s) {
            kutu("Gün", sayi(o.gun), "konum verisi olan", "calendar")
            kutu("Yer", sayi(o.yer), v.yil == nil ? "farklı yer" : "\(sayi(o.yeniYer)) yeni", "mappin.and.ellipse")
            kutu("Yol", "\(sayi(o.km)) km", o.ucus > 0 ? "\(o.ucus) uçuş dahil" : "durak arası", "point.topleft.down.to.point.bottomright.curvepath")
            kutu("Fotoğraf", sayi(o.foto), "konumlu çekim", "photo.on.rectangle")
            kutu("Evde", "\(sayi(o.evSaat)) sa", "durakların içinde", "house")
            if o.harcamaAdet > 0 {
                kutu("Harcama", para(o.harcama), "\(sayi(o.harcamaAdet)) işlem", "creditcard")
            }
        }
    }

    func kutu(_ baslik: String, _ deger: String, _ alt: String, _ simge: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(baslik, systemImage: simge).font(Theme.caption).foregroundStyle(Theme.inkSecondary)
            Text(deger).font(Theme.f(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(alt).font(Theme.meta).foregroundStyle(Theme.inkFaint).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Space.m)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.sheet))
    }

    struct Nokta: Identifiable { var etiket: String; var tur: String; var deger: Double; var id: String { etiket + tur } }

    func noktalar(_ v: Istatistik) -> [Nokta] {
        // Bütün zaman: yıllık toplam (98 ay okunmaz); yıl seçiliyse aylık.
        let gruplar: [(String, [Istatistik.Ay])]
        if v.yil == nil {
            gruplar = Dictionary(grouping: v.aylik) { String($0.ay.prefix(4)) }.sorted { $0.key < $1.key }
        } else {
            gruplar = v.aylik.map { (DefterFormat.ayKisa($0.ay), [$0]) }
        }
        return gruplar.flatMap { etiket, aylar -> [Nokta] in
            switch metrik {
            case .yol:
                return [Nokta(etiket: etiket, tur: "Yürüyüş", deger: aylar.map(\.kmYuruyus).reduce(0, +)),
                        Nokta(etiket: etiket, tur: "Toplu taşıma", deger: aylar.map { $0.kmToplu ?? 0 }.reduce(0, +)),
                        Nokta(etiket: etiket, tur: "Araç", deger: aylar.map(\.kmArac).reduce(0, +)),
                        Nokta(etiket: etiket, tur: "Uçak", deger: aylar.map(\.kmUcak).reduce(0, +))]
            case .foto: return [Nokta(etiket: etiket, tur: "Fotoğraf", deger: Double(aylar.map(\.foto).reduce(0, +)))]
            case .yeniYer: return [Nokta(etiket: etiket, tur: "Yeni yer", deger: Double(aylar.map(\.yeniYer).reduce(0, +)))]
            case .harcama: return [Nokta(etiket: etiket, tur: "Harcama", deger: aylar.map(\.harcama).reduce(0, +))]
            }
        }
    }

    func zamanGrafigi(_ v: Istatistik) -> some View {
        Chart(noktalar(v)) { n in
            BarMark(x: .value("Zaman", n.etiket), y: .value(metrik.rawValue, n.deger))
                .foregroundStyle(by: .value("Tür", n.tur))
                .cornerRadius(3)
        }
        .chartForegroundStyleScale(metrik == .yol
            ? ["Yürüyüş": Color.green, "Toplu taşıma": Color.orange, "Araç": Theme.accent, "Uçak": Color.indigo]
            : [metrik == .foto ? "Fotoğraf" : metrik == .yeniYer ? "Yeni yer" : "Harcama": Theme.accent])
        .chartLegend(metrik == .yol ? .visible : .hidden)
    }

    func turGrafigi(_ v: Istatistik) -> some View {
        // Bisiklet yalnız hızdan çıkar (8–25 km/s): trafikteki araç ya da tramvay da olabilir.
        let adlar = ["yuruyus": "Yürüyüş", "arac": "Araç", "ucak": "Uçak", "bisiklet": "Bisiklet hızında", "diger": "Türü belirsiz",
                     "otobus": "Otobüs", "tramvay": "Tramvay", "metro": "Metro", "tren": "Tren", "vapur": "Vapur"]
        let satirlar = v.kmTur.map { (adlar[$0.key] ?? $0.key, $0.value) }.sorted { $0.1 > $1.1 }
        let enFazla = satirlar.map(\.1).max() ?? 1
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            ForEach(satirlar, id: \.0) { ad, km in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(ad).font(Theme.ui).foregroundStyle(ad == "Türü belirsiz" ? Theme.inkSecondary : Theme.ink)
                        Spacer()
                        Text("\(sayi(Int(km.rounded()))) km").font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                    }
                    GeometryReader { g in
                        Capsule().fill(Theme.accentSoft)
                            .overlay(alignment: .leading) {
                                Capsule().fill(ad == "Türü belirsiz" ? Theme.inkFaint : Theme.accent)
                                    .frame(width: max(4, g.size.width * km / enFazla))
                            }
                    }
                    .frame(height: 5)
                }
            }
        }
    }

    func enCok(_ v: Istatistik) -> some View {
        let enFazla = v.enCok.map(\.saat).max() ?? 1
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            ForEach(v.enCok) { y in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(y.ad).font(Theme.ui).foregroundStyle(Theme.ink).lineLimit(1)
                        Spacer()
                        Text("\(saat(y.saat)) · \(y.gun) gün").font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                    }
                    GeometryReader { g in
                        Capsule().fill(Theme.accentSoft)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Theme.accent).frame(width: g.size.width * y.saat / enFazla)
                            }
                    }
                    .frame(height: 5)
                }
            }
        }
    }

    // MARK: Biçim

    func sayi(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "tr_TR"))) }
    func para(_ t: Double) -> String { "\(Int(t.rounded()).formatted(.number.locale(Locale(identifier: "tr_TR")))) TL" }
    func saat(_ s: Double) -> String { s >= 100 ? "\(sayi(Int(s))) sa" : "\(s.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "tr_TR")))) sa" }
}
