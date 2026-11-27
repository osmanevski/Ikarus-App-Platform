import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// MARK: - Yüzeyler (TASARIM §0, §8): ekran zemini, kart, sayfa ritmi
//
// Ekranlar renk ya da saydamlık kararı vermez; buradaki dört şeyi kullanır:
//   .screenBackground()  zemin (renk tonu ya da fotoğraf + perde)
//   .card()              içerik yüzeyi (Sade: opak yaprak + çizgi · Cam: %90 yaprak + beyaz kenar)
//   PageHeader           etiket satırı → büyük başlık
//   SectionHeading       kartın üstündeki bölüm adı (+ sağda tek satır içi eylem)
// Kartın içinde ikinci bir kart olmaz; içerideki küçük yüzey `Theme.sunk`tır.

/// Ekran zemini: seçili rengin tonu ya da fotoğraf + perde.
struct Backdrop: View {
    /// Sayfalarda (sheet) fotoğraf yok: düz ton.
    var photo = true

    var body: some View {
        let look = Theme.look
        ZStack {
            Theme.ground
            if photo, let a = look.arka {
                GeometryReader { g in
                    Image(a.resim).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height).clipped()
                }
                Color(hex: 0x0F0E0C, opacity: look.perde)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension View {
    /// Ekranın zemini. Liste ve formun kendi zeminini gizler.
    func screenBackground() -> some View {
        self.scrollContentBackground(.hidden).background { Backdrop() }
    }

    /// Sayfa (sheet) zemini: fotoğrafsız düz ton.
    func sheetBackground() -> some View {
        self.scrollContentBackground(.hidden).background { Backdrop(photo: false) }
    }

    /// Kart: içerik yüzeyi. İç boşluğu çağıran verir.
    func card(radius: CGFloat = Theme.radius) -> some View {
        modifier(CardSurface(shape: RoundedRectangle(cornerRadius: radius, style: .continuous)))
    }

    /// Kartla aynı kural, başka biçim (hap, daire).
    func cardSurface<S: InsettableShape>(_ shape: S) -> some View { modifier(CardSurface(shape: shape)) }

    /// Kart + standart iç boşluk + tam genişlik.
    func cardPadded() -> some View {
        self.padding(Theme.cardPad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
    }

    /// Form satırı zemini: yaprak.
    func formRowBackground() -> some View { self.listRowBackground(Theme.sheet) }

    /// Sistem çubuğu satır içi; başlık içerikte (`PageHeader`) çizildiği için çubukta yinelenmez.
    /// `title` geri düğmesi ve VoiceOver için kalır. Mac'te pencere başlığı olur.
    func pageBar(_ title: String) -> some View {
        #if os(iOS)
        self.navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
        #else
        self.navigationTitle(title)
        #endif
    }

    /// Sayfalardaki liste: satırlar yaprak kartlarda (iOS gruplu görünüm).
    func cardListStyle() -> some View {
        #if os(iOS)
        self.listStyle(.insetGrouped)
        #else
        self.listStyle(.inset)
        #endif
    }

    /// Sayfa (sheet) kabuğu: vurgu ve şema.
    func sheetChrome() -> some View {
        self.tint(Theme.accent).preferredColorScheme(Theme.look.scheme)
    }
}

/// Kart yüzeyinin tek kuralı.
private struct CardSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var opaque

    func body(content: Content) -> some View {
        let cam = Theme.look.stil == .cam && !opaque
        content
            .background { shape.fill(cam ? Theme.sheet.opacity(0.9) : Theme.sheet).shadow(color: Theme.shadow, radius: 2, y: 1) }
            .overlay {
                Group {
                    if cam {
                        shape.strokeBorder(LinearGradient(colors: [Theme.camHi, Theme.camLine], startPoint: .top,
                                                          endPoint: .init(x: 0.5, y: 0.25)), lineWidth: 1)
                    } else {
                        shape.strokeBorder(Theme.rule, lineWidth: 1)
                    }
                }
                .allowsHitTesting(false)
            }
    }
}

/// `List` içindeki satırın kart zemini: ardışık satırlar tek kart gibi görünür.
/// Yalnız `List`in gerektiği yerde (koleksiyon: uzun liste, arama, bağlam menüsü).
struct CardRowBackground: View {
    var first: Bool
    var last: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.displayScale) private var scale

    var body: some View {
        let r = Theme.radius
        let shape = UnevenRoundedRectangle(topLeadingRadius: first ? r : 0, bottomLeadingRadius: last ? r : 0,
                                           bottomTrailingRadius: last ? r : 0, topTrailingRadius: first ? r : 0, style: .continuous)
        let cam = Theme.look.stil == .cam && !opaque
        ZStack(alignment: .top) {
            shape.fill(cam ? Theme.sheet.opacity(0.9) : Theme.sheet)
            shape.strokeBorder(cam ? Theme.camLine : Theme.rule, lineWidth: 1)
                .mask(Rectangle().padding(.top, first ? 0 : 1).padding(.bottom, last ? 0 : 1))
            if !first {
                Rectangle().fill(Theme.rule).frame(height: 1 / scale).padding(.leading, Theme.cardPad)
            }
        }
        .padding(.horizontal, Theme.edge)
    }
}

/// Kart içindeki satır ayracı (1 piksel).
struct RowDivider: View {
    var inset: CGFloat = Theme.cardPad
    @Environment(\.displayScale) private var scale
    var body: some View {
        Rectangle().fill(Theme.rule).frame(height: 1 / scale).padding(.leading, inset)
            .accessibilityHidden(true)
    }
}

// MARK: - Sayfa ritmi

/// Sayfa başı: etiket satırı (tarih, sayı, yol) → büyük başlık. Her sekme kökünde ve itilen sayfada aynı.
/// Etiket satırı boşken de yer tutar: sekmeler arasında başlık zıplamaz.
struct PageHeader<Trailing: View>: View {
    var eyebrow: String?
    var title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: Theme.Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(eyebrow?.isEmpty == false ? eyebrow! : " ")
                    .font(Theme.caption).foregroundStyle(Theme.free).lineLimit(1)
                Text(title)
                    .font(Theme.pageTitle).tracking(Theme.pageTracking).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(eyebrow: String? = nil, title: String) {
        self.init(eyebrow: eyebrow, title: title) { EmptyView() }
    }
}

/// Bölüm başlığı: zeminde, kartın üstünde. Sağda en çok bir satır içi eylem.
struct SectionHeading<Trailing: View>: View {
    var title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Text(title).font(Theme.sectionTitle).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 2)
    }
}

extension SectionHeading where Trailing == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}

/// Bölüm: başlık + içerik, aralarında sabit boşluk.
struct PageSection<Trailing: View, Content: View>: View {
    var title: String
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeading(title: title, trailing: trailing)
            content()
        }
    }
}

extension PageSection where Trailing == EmptyView {
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}

/// Satır içi eylem: vurgu rengi metin, zeminsiz; dokunma alanı 44.
struct InlineLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.button)
            // Tek renkli vurguda (Siyah) dokunulabilir yazı ağırlıkla ayrılır.
            .fontWeight(Theme.vurgu.mono ? .semibold : nil)
            .foregroundStyle(Theme.accent)
            .frame(minHeight: 28)
            .contentShape(Rectangle().inset(by: -8))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Büyük düğme: birincil mürekkep dolgu, ikincil kart yüzeyi.
struct BlockButtonStyle: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
        configuration.label
            .font(Theme.ui.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, Theme.Space.l)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(primary ? Theme.onInk : Theme.ink)
            .modifier(BlockBack(primary: primary, shape: shape))
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

private struct BlockBack<S: InsettableShape>: ViewModifier {
    let primary: Bool
    let shape: S
    func body(content: Content) -> some View {
        if primary { content.background(Theme.ink, in: shape) } else { content.cardSurface(shape) }
    }
}

extension ButtonStyle where Self == InlineLinkStyle {
    static var inlineLink: InlineLinkStyle { InlineLinkStyle() }
}
extension ButtonStyle where Self == BlockButtonStyle {
    static var block: BlockButtonStyle { BlockButtonStyle() }
    static var blockSecondary: BlockButtonStyle { BlockButtonStyle(primary: false) }
}

/// Süzgeç hapı (zeminde): seçiliyken mürekkep dolgu, değilken kart yüzeyi.
struct Pill: View {
    var text: String
    var selected = false
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            Text(text).lineLimit(1)
            if let symbol { Image(systemName: symbol).font(Theme.f(.caption2).weight(.semibold)) }
        }
        .font(Theme.button)
        .foregroundStyle(selected ? Theme.onInk : Theme.ink)
        .padding(.horizontal, Theme.Space.m + 2)
        .frame(minHeight: 36)
        .modifier(PillBack(selected: selected))
        .contentShape(Capsule())
    }
}

private struct PillBack: ViewModifier {
    let selected: Bool
    func body(content: Content) -> some View {
        if selected { content.background(Theme.ink, in: Capsule()) } else { content.cardSurface(Capsule()) }
    }
}

/// Hap seçici (Sade · Cam): çukur kapsül, seçili hap mürekkep zeminli.
struct HapPicker<V: Hashable>: View {
    let options: [(V, String)]
    @Binding var selection: V
    var label: String
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selection
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { selection = value }
                } label: {
                    Text(title)
                        .font(Theme.button)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .foregroundStyle(on ? Theme.onInk : Theme.ink2)
                        .background {
                            if on { Capsule().fill(Theme.ink).matchedGeometryEffect(id: "hap", in: ns) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.sunk, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

// MARK: - Notion görselleri (API v1.6): sayfa simgesi ve kapak

/// Sayfa ya da koleksiyon simgesi: küçük karede emoji (koleksiyonun Notion tonunda);
/// simgesi yoksa çukur karede SF Symbol.
struct PageIcon: View {
    var emoji: String?
    var symbol: String = "doc.text"
    var color: String? = nil
    var size: CGFloat = Theme.iconSize

    var body: some View {
        let has = emoji?.isEmpty == false
        ZStack {
            RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                .fill(has ? Theme.notionTint(color) : Theme.sunk)
            if has, let emoji {
                Text(emoji).font(size > Theme.iconSize ? Theme.tileEmoji : Theme.rowEmoji)
            } else {
                Image(systemName: symbol).font(Theme.f(.footnote).weight(.medium)).foregroundStyle(Theme.inkSecondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Kapak görsellerinin bellek önbelleği. Kimlik içeriğe bağlı (sunucu dosya değişince yeni
/// kimlik verir); bir kez inen görsel uygulama açık kaldıkça geçerlidir.
@MainActor final class CoverCache {
    static let shared = CoverCache()
    private var images: [String: Image] = [:]
    private var failed: Set<String> = []

    func cached(_ id: String) -> Image? { images[id] }

    func load(_ id: String, api: DefterAPI) async -> Image? {
        if let i = images[id] { return i }
        if failed.contains(id) { return nil }
        guard let data = try? await api.coverImage(id: id), let img = Self.image(data) else {
            failed.insert(id)
            return nil
        }
        images[id] = img
        return img
    }

    static func image(_ data: Data) -> Image? {
        #if os(iOS)
        UIImage(data: data).map { Image(uiImage: $0) }
        #else
        NSImage(data: data).map { Image(nsImage: $0) }
        #endif
    }
}

/// Notion kapağı: sayfa başının üstünde kart ölçüsünde şerit. Yalnız kimlik varken konur;
/// inemezse kapanır (kapak süstür, hata göstermez). Arka plan fotoğrafı varken gösterilmez:
/// bir ekranda tek görsel.
struct CoverBanner: View {
    @Environment(AppModel.self) private var model
    var id: String
    /// Kenardan kenara (Notion kapağı): köşesiz, kartsız.
    var bleed = false
    @State private var image: Image?
    @State private var failed = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: bleed ? 0 : Theme.radius, style: .continuous)
        if !failed, !Theme.look.foto {
            Color.clear
                .frame(height: bleed ? Theme.coverHeight + 40 : Theme.coverHeight)
                .frame(maxWidth: .infinity)
                .background(bleed ? Theme.sunk : Color.clear)
                .overlay { if let image { image.resizable().scaledToFill() } }
                .clipShape(shape)
                .modifier(CardIf(on: !bleed))
                .accessibilityHidden(true)
                .task(id: id) {
                    guard let api = model.api else { failed = true; return }
                    if let hit = CoverCache.shared.cached(id) { image = hit; return }
                    image = await CoverCache.shared.load(id, api: api)
                    failed = image == nil
                }
        }
    }
}

private struct CardIf: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View { if on { content.card() } else { content } }
}
