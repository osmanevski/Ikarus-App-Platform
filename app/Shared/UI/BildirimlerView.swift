import SwiftUI

// Bildirimler (21 Kas, Osman: "Telegram'dan gelenler mesaj dizisi gibi değil, hücre hücre belirsin").
// Durum panosu: üstte açık maddeler kart olarak (sen kapatana ya da sorun düzelene kadar), sonra
// özetler, taramaların son hâli tek kartta, en altta son günlerde kapananlar. Telegram aynen sürer.

struct BildirimlerView: View {
    @Environment(AppModel.self) private var model
    @State private var tumKapananlar = false

    var liste: BildirimListe { model.bildirim }
    var ozetler: [Bildirim] { Array(liste.digerleri.filter { $0.tur == "ozet" }.prefix(3)) }
    /// Her taramanın yalnız son hâli; gerçek bulgu (yeni ilan, yeni platform) kendi satırında.
    var taramalar: [Bildirim] {
        var seen = Set<String>()
        return liste.digerleri.filter { $0.tur == "tarama" }.filter { seen.insert($0.anahtar).inserted }.prefix(6).map { $0 }
    }
    var kapananlar: [Bildirim] {
        let hafta = Date().addingTimeInterval(-7 * 86_400)
        return liste.digerleri.filter { $0.durum == "cozuldu" && ($0.cozulduTarih ?? $0.sonTarih ?? .distantPast) > hafta }
    }

    var body: some View {
        #if os(macOS)
        macBody
        #else
        phoneBody
        #endif
    }

    #if os(macOS)
    /// Mac (Osman, 21 Kas: "dikine liste bilgisayarda mantıklı değil"): Gün çalışma alanı gibi
    /// yan yana sütunlar. Geniş pencerede üç (Açık · Özetler · Taramalar ve kapananlar), dar
    /// pencerede iki (Açık · geri kalanı).
    var macBody: some View {
        GeometryReader { g in
            HStack(alignment: .top, spacing: Theme.Space.xl - 4) {
                MacColumn(title: "Açık", trailing: { macCount(liste.acik.count) }) { acikIcerik }
                    .frame(maxWidth: .infinity)
                if g.size.width >= 1050 {
                    MacColumn(title: "Özetler", trailing: { EmptyView() }) { ozetIcerik }
                        .frame(maxWidth: .infinity)
                    MacColumn(title: "Taramalar", trailing: { EmptyView() }) {
                        taramaIcerik
                        if !kapananlar.isEmpty {
                            SectionHeading(title: "Çözüldü", trailing: { kapananDugme }).padding(.top, Theme.Space.m)
                            kapananIcerik
                        }
                    }
                    .frame(width: min(380, g.size.width * 0.28))
                } else {
                    MacColumn(title: "Özetler", trailing: { EmptyView() }) {
                        ozetIcerik
                        if !taramalar.isEmpty {
                            SectionHeading(title: "Taramalar", trailing: { EmptyView() }).padding(.top, Theme.Space.m)
                            taramaIcerik
                        }
                        if !kapananlar.isEmpty {
                            SectionHeading(title: "Çözüldü", trailing: { kapananDugme }).padding(.top, Theme.Space.m)
                            kapananIcerik
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, Theme.edge)
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .task {
            while !Task.isCancelled {
                await model.loadBildirimler()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func macCount(_ n: Int) -> some View {
        Text(n == 0 ? "" : "\(n)").font(Theme.meta).foregroundStyle(Theme.inkFaint)
    }

    @ViewBuilder var acikIcerik: some View {
        if liste.acik.isEmpty {
            if model.bildirimYuklendi { bosKart }
        } else {
            ForEach(liste.acik) { BildirimKart(b: $0) }
        }
    }

    @ViewBuilder var ozetIcerik: some View {
        if ozetler.isEmpty {
            Text("Henüz özet yok.").font(Theme.meta).foregroundStyle(Theme.inkSecondary)
        } else {
            ForEach(ozetler) { OzetKart(b: $0) }
        }
    }

    @ViewBuilder var taramaIcerik: some View {
        if taramalar.isEmpty {
            Text("Henüz tarama yok.").font(Theme.meta).foregroundStyle(Theme.inkSecondary)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(taramalar.enumerated()), id: \.element.id) { i, b in
                    if i > 0 { Rectangle().fill(Theme.rule).frame(height: Theme.hairline) }
                    TaramaSatir(b: b)
                }
            }
            .cardPadded()
        }
    }

    @ViewBuilder var kapananDugme: some View {
        if kapananlar.count > 4 {
            Button(tumKapananlar ? "Daha az" : "Tümü (\(kapananlar.count))") {
                withAnimation(.snappy) { tumKapananlar.toggle() }
            }
            .buttonStyle(InlineLinkStyle())
        }
    }

    var kapananIcerik: some View {
        VStack(spacing: 0) {
            let shown = tumKapananlar ? kapananlar : Array(kapananlar.prefix(4))
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, b in
                if i > 0 { Rectangle().fill(Theme.rule).frame(height: Theme.hairline) }
                KapananSatir(b: b)
            }
        }
        .cardPadded()
    }
    #endif

    var bosKart: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "checkmark.circle").font(.title2).foregroundStyle(Theme.inkSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Açık madde yok").font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Yeni bir uyarı gelince burada kart olarak durur.").font(Theme.meta).foregroundStyle(Theme.inkSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardPadded()
    }

    var phoneBody: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    #if os(iOS)
                    PageHeader(eyebrow: eyebrow, title: "Bildirimler")
                    #endif
                    if !liste.acik.isEmpty {
                        PageSection("Açık") {
                            VStack(spacing: Theme.Space.s) {
                                ForEach(liste.acik) { BildirimKart(b: $0) }
                            }
                        }
                    } else if model.bildirimYuklendi {
                        HStack(spacing: Theme.Space.m) {
                            Image(systemName: "checkmark.circle").font(.title2).foregroundStyle(Theme.inkSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Açık madde yok").font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                                Text("Yeni bir uyarı gelince burada kart olarak durur.").font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardPadded()
                    }
                    if !ozetler.isEmpty {
                        PageSection("Özetler") {
                            VStack(spacing: Theme.Space.s) { ForEach(ozetler) { OzetKart(b: $0) } }
                        }
                    }
                    if !taramalar.isEmpty {
                        PageSection("Taramalar") {
                            VStack(spacing: 0) {
                                ForEach(Array(taramalar.enumerated()), id: \.element.id) { i, b in
                                    if i > 0 { Rectangle().fill(Theme.rule).frame(height: Theme.hairline) }
                                    TaramaSatir(b: b)
                                }
                            }
                            .cardPadded()
                        }
                    }
                    if !kapananlar.isEmpty {
                        PageSection(title: "Çözüldü") {
                            if kapananlar.count > 4 {
                                Button(tumKapananlar ? "Daha az" : "Tümü (\(kapananlar.count))") {
                                    withAnimation(.snappy) { tumKapananlar.toggle() }
                                }
                                .buttonStyle(InlineLinkStyle())
                            }
                        } content: {
                            VStack(spacing: 0) {
                                let shown = tumKapananlar ? kapananlar : Array(kapananlar.prefix(4))
                                ForEach(Array(shown.enumerated()), id: \.element.id) { i, b in
                                    if i > 0 { Rectangle().fill(Theme.rule).frame(height: Theme.hairline) }
                                    KapananSatir(b: b)
                                }
                            }
                            .cardPadded()
                        }
                    }
                }
                .padding(.horizontal, Theme.edge)
                #if os(macOS)
                .padding(.top, Theme.Space.l)
                #endif
                .padding(.bottom, Theme.Space.xxl)
                .readableWidth()
            }
            .background(Theme.ground)
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .refreshable { await model.loadBildirimler() }
            .task {
                // Açıkken dakikada bir tazele: sağlık ve yedek uyarıları kendiliğinden kapanır.
                while !Task.isCancelled {
                    await model.loadBildirimler()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
        }
    }

    var eyebrow: String? {
        guard model.bildirimYuklendi else { return nil }
        return liste.acik.isEmpty ? "Hepsi yolunda" : "\(liste.acik.count) açık"
    }
}

enum BildirimZaman {
    static let rel: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter(); f.locale = Locale(identifier: "tr_TR"); f.unitsStyle = .short; return f
    }()
    static func once(_ d: Date?) -> String? {
        guard let d else { return nil }
        if Date().timeIntervalSince(d) < 60 { return "az önce" }
        return rel.localizedString(for: d, relativeTo: Date())
    }
    /// "3 gündür", "5 saattir" — açık bir maddenin ne zamandır durduğu.
    static func suredir(_ d: Date?) -> String? {
        guard let d else { return nil }
        let s = Date().timeIntervalSince(d)
        if s < 3600 { return "yeni" }
        if s < 86_400 { return "\(Int(s / 3600)) saattir" }
        return "\(Int(s / 86_400)) gündür"
    }
}

/// Açık madde kartı: seviye simgesi, başlık, yapılacak, ne zamandır açık, düğmeler.
struct BildirimKart: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    var b: Bildirim
    @State private var acik = false

    var simge: (String, Color) {
        switch (b.tur, b.seviye) {
        case (_, "hata"): ("exclamationmark.octagon.fill", Theme.today)
        case (_, "uyari"): ("exclamationmark.triangle.fill", Color.orange)
        case ("yapilacak", _): ("checklist", Theme.inkSecondary)
        default: ("info.circle", Theme.inkSecondary)
        }
    }

    var meta: String {
        var p = [b.kaynakAdi]
        if let s = BildirimZaman.suredir(b.ilkTarih) { p.append(s) }
        if b.sayac > 1 { p.append(b.tur == "yapilacak" ? "\(b.sayac). hatırlatma" : "\(b.sayac) kez görüldü") }
        return p.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                Image(systemName: simge.0).font(.system(size: 17, weight: .semibold)).foregroundStyle(simge.1)
                    .frame(width: 22).padding(.top, 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.baslik).font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let y = b.yapilacak, !y.isEmpty {
                        Text(y).font(Theme.f(.subheadline)).foregroundStyle(Theme.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if acik, let m = b.metin, !m.isEmpty {
                        Text(m).font(Theme.f(.subheadline)).foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                            .textSelection(.enabled)
                    }
                    Text(meta).font(Theme.meta).foregroundStyle(Theme.inkFaint).padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            if !b.eylemler.isEmpty || b.baglanti != nil {
                HStack(spacing: Theme.Space.s) {
                    ForEach(b.eylemler, id: \.id) { e in
                        Button { Task { await model.bildirimEylem(b, e) } } label: {
                            Text(e.etiket).font(Theme.f(.subheadline).weight(.medium))
                                .padding(.horizontal, Theme.Space.m).frame(height: 34)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        .background(Theme.sunk, in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if let s = b.baglanti, let url = URL(string: s) {
                        Button { openURL(url) } label: {
                            Image(systemName: "arrow.up.right").font(Theme.f(.footnote).weight(.semibold))
                                .frame(width: 34, height: 34).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        .background(Theme.sunk, in: Circle())
                        .accessibilityLabel("Kaynağı aç")
                    }
                }
                .padding(.leading, 22 + Theme.Space.m)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardPadded()
        .contentShape(Rectangle())
        .onTapGesture { if b.metin?.isEmpty == false { withAnimation(.snappy) { acik.toggle() } } }
        .accessibilityElement(children: .contain)
    }
}

/// Özet kartı: başlık, ne zaman, gövdenin başı; dokununca tamamı.
struct OzetKart: View {
    var b: Bildirim
    @State private var acik = false

    /// Hermes özetleri Markdown yazıyor (`**Bugün öne çıkanlar**`); satır sonları korunur.
    static func md(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(b.baslik).font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: Theme.Space.s)
                if let z = BildirimZaman.once(b.sonTarih) { Text(z).font(Theme.meta).foregroundStyle(Theme.inkFaint) }
            }
            if let m = b.metin, !m.isEmpty {
                Text(Self.md(m)).font(Theme.f(.subheadline)).foregroundStyle(Theme.ink2)
                    .lineLimit(acik ? nil : 3).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardPadded()
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy) { acik.toggle() } }
    }
}

/// Taramanın son hâli: kaynak, sonuç, ne zaman.
struct TaramaSatir: View {
    var b: Bildirim
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Text(b.kaynakAdi).font(Theme.ui.weight(.medium)).foregroundStyle(Theme.ink).frame(width: 92, alignment: .leading)
            Text(b.baslik).font(Theme.ui).foregroundStyle(Theme.ink2).lineLimit(2)
            Spacer(minLength: Theme.Space.s)
            if let z = BildirimZaman.once(b.sonTarih) { Text(z).font(Theme.meta).foregroundStyle(Theme.inkFaint) }
        }
        .padding(.vertical, Theme.Space.s)
    }
}

/// Kapanmış madde: kim kapattı (sen ya da kendiliğinden), ne zaman.
struct KapananSatir: View {
    var b: Bildirim
    var nasil: String {
        let z = BildirimZaman.once(b.cozulduTarih ?? b.sonTarih) ?? ""
        if let e = b.eylem {
            let etiket = b.eylemler.first { $0.id == e }?.etiket ?? "Tamam"
            return "\(etiket) dedin · \(z)"
        }
        return "Düzeldi · \(z)"
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Image(systemName: "checkmark.circle").foregroundStyle(Theme.inkFaint).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(b.baslik).font(Theme.ui).foregroundStyle(Theme.inkSecondary).lineLimit(2)
                Text("\(b.kaynakAdi) · \(nasil)").font(Theme.meta).foregroundStyle(Theme.inkFaint)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Theme.Space.s)
    }
}
