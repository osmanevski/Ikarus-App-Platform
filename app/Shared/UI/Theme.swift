import SwiftUI
import Observation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// MARK: - Görünüm (TASARIM §0): Almıla'nın Sade ve Cam'ı
//
// Üç seçim, başka yok: görünüm (Sade · Cam), renk (6 ton, açık/koyu), arka plan (fotoğraf ya da yok).
// Renkli (renk çerçeve + iç panel) bilerek yok: telefonda içeriği daraltıyordu.

public enum Stil: String, CaseIterable, Identifiable, Sendable {
    /// Kartlar opak yaprak, 1 pt çizgi.
    case sade
    /// Kartlar %90 yaprak, beyaz kenar ve üst parıltı; asıl yeri fotoğrafın üstü.
    case cam
    public var id: String { rawValue }
    public var title: String { self == .sade ? "Sade" : "Cam" }
}

/// Altı renk; her birinin açık ve koyu zemin tonu (Almıla `--ton-a` / `--ton-k`).
public enum Renk: String, CaseIterable, Identifiable, Sendable {
    /// Sistem: Apple'ın nötr tonları ve Mac'in vurgu rengi (Takvim, Notlar gibi); içerik
    /// tokenları da nötre geçer. Öteki altısı Almıla'nın sıcak paletiyle çalışır.
    case sistem, kahve, siyah, lacivert, zeytin, bordo, antrasit
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .sistem: "Sistem"
        case .kahve: "Kahve"
        case .siyah: "Siyah"
        case .lacivert: "Lacivert"
        case .zeytin: "Zeytin"
        case .bordo: "Bordo"
        case .antrasit: "Antrasit"
        }
    }
    public var acik: UInt32 {
        switch self {
        case .sistem: 0xF5F5F7
        case .kahve: 0xEADCCB
        case .siyah: 0xF2EDE4
        case .lacivert: 0xE3EAF0
        case .zeytin: 0xE3E8DC
        case .bordo: 0xF0E3DF
        case .antrasit: 0xE4E4E0
        }
    }
    public var koyu: UInt32 {
        switch self {
        case .sistem: 0x1E1E1E
        case .kahve: 0x351101
        case .siyah: 0x0F0E0C
        case .lacivert: 0x0F1A2B
        case .zeytin: 0x1B2214
        case .bordo: 0x2A0C10
        case .antrasit: 0x1E1F22
        }
    }
}

/// Hazır arka plan fotoğrafları (Almıla'dan beşi) ve perdeli kenar renkleri.
public enum Arka: String, CaseIterable, Identifiable, Sendable {
    case kizkulesi, bogaz, suleymaniye, gol, dag
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .kizkulesi: "Kız Kulesi"
        case .bogaz: "Boğaz"
        case .suleymaniye: "Süleymaniye"
        case .gol: "Göl"
        case .dag: "Dağ"
        }
    }
    var resim: String { "arka-\(rawValue)" }
    var kucuk: String { "arka-\(rawValue)-k" }
    /// Görünen bölgenin üst ve alt %6'lık şeridinin perdeli (.62) ortalaması.
    var kenarlar: (ust: UInt32, alt: UInt32) {
        switch self {
        case .kizkulesi: (0x093E51, 0x112730)
        case .bogaz: (0x0A1421, 0x090C12)
        case .suleymaniye: (0x615F5B, 0x1C2A39)
        case .gol: (0x4D5152, 0x141311)
        case .dag: (0x303836, 0x0A0E0E)
        }
    }
}

/// Seçimlerden türeyen görünüm. Kural tablosu: `app/docs/TASARIM.md` §0.
public struct Look: Hashable, Sendable {
    public var stil: Stil = .sade
    public var renk: Renk = .kahve
    public var arka: Arka? = nil
    /// Açık/koyu seçimi (renk dairesine ikinci dokunuş). nil: sistemin ayarını izler.
    public var koyu: Bool? = nil

    public init(stil: Stil = .sade, renk: Renk = .kahve, arka: Arka? = nil, koyu: Bool? = nil) {
        self.stil = stil; self.renk = renk; self.arka = arka; self.koyu = koyu
    }

    public var foto: Bool { arka != nil }
    /// İçerik şeması: fotoğraf üstünde hep koyu; yoksa seçim; seçim de yoksa sistem (nil).
    public var scheme: ColorScheme? { foto ? .dark : koyu.map { $0 ? .dark : .light } }
    /// Fotoğrafın üstündeki perde: en az .62; kenarı parlak fotoğrafta serbest ikincil metin
    /// (#C4BDB1) 4.5:1 kalana kadar koyulaşır (en çok .90).
    public var perde: Double {
        guard let a = arka else { return 0 }
        return max(Look.gerekenPerde(a.kenarlar.ust), Look.gerekenPerde(a.kenarlar.alt))
    }

    static func luminance(_ c: [Double]) -> Double {
        let l = c.map { v -> Double in let x = v / 255; return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
    }
    static func rgb(_ h: UInt32) -> [Double] { [Double((h >> 16) & 0xFF), Double((h >> 8) & 0xFF), Double(h & 0xFF)] }
    /// Perdeli (.62) kenar renginden ham rengi çözer, #C4BDB1 için 4.5:1 veren en düşük perdeyi bulur.
    static func gerekenPerde(_ perdeli: UInt32) -> Double {
        let p = [15.0, 14.0, 12.0]
        let ham = zip(rgb(perdeli), p).map { min(255, max(0, ($0 - 0.62 * $1) / 0.38)) }
        let metin = luminance(rgb(0xC4BDB1))
        var a = 0.62
        while a < 0.9 {
            let bg = zip(ham, p).map { $0 * (1 - a) + $1 * a }
            if (metin + 0.05) / (luminance(bg) + 0.05) >= 4.5 { break }
            a += 0.02
        }
        return a
    }
}

/// Geçerli görünüm. Gözlenebilir: tokenı `body` içinde okuyan her görünüm seçim değişince yeniden çizilir
/// (açık sayfalar dahil); kök görünüm ayrıca `.id` ile yeniden kurulur.
@Observable public final class LookStore: @unchecked Sendable {
    public static let shared = LookStore()
    public var look = Look()
}

/// Tasarım tokenları — tek kaynak. Kural tablosu: `app/docs/TASARIM.md`.
/// Ekranlarda sabit renk/punto/aralık yazılmaz; buradan alınır. Yüzeyler: `Surfaces.swift`.
public enum Theme {
    public static var look: Look { LookStore.shared.look }

    // MARK: Renk — içerik tokenları (açık / koyu; Almıla `:root` ve `[data-theme="koyu"]`)
    /// Kart yüzeyi ("yaprak"). Opak; Cam'da saydamlığı `card()` verir.
    static let t_sheet        = Tone(0xFBF9F5, 0x181613)
    /// Kart içindeki çukur alan: yazı alanı, çip, kod bloğu.
    static let t_sunk         = Tone(0xEAE4D9, 0x211E1A)
    static let t_ink          = Tone(0x0F0E0C, 0xF2EDE4)
    static let t_ink2         = Tone(0x2B2824, 0xDCD5C9)
    /// İkincil metin ("grafit"). Açık değer Almıla'nınkinden bir tık koyu: en koyu açık zeminde (Kahve) 4.5:1.
    static let t_inkSecondary = Tone(0x66615A, 0xA39C90, hc: (0x47433C, 0xCFC8BC))
    /// Yalnız metin olmayan öğeler (düğüm, ikon). Metinde kullanma.
    static let t_inkFaint     = Tone(0x807970, 0x7D776D, hc: (0x66615A, 0xA39C90))
    static let t_rule         = Tone(0xDDD5C8, 0x2C2924, hc: (0x9C9486, 0x5E584F))
    /// Mürekkep dolgunun üstündeki metin (birincil düğme, seçili hap, bildirim).
    static let t_onInk        = Tone(0xF2EDE4, 0x0F0E0C)
    /// Vurgu ("aşı"): dokunulabilir metin, seçili sekme, tint. Seçili rengin ailesinden (Osman, 21 Kas:
    /// "vurgu renkleri de temaya uygun değişmeli"): Kahve/Siyah turuncu, Lacivert mavi, Zeytin yeşil,
    /// Bordo gül, Antrasit çelik. Değerler `tools/kontrast.py` ile ölçülü (vurgu ≥ 4.5, YK ≥ 7).
    static var vurgu: Vurgu { Vurgu.of(look.renk) }
    static var w_accent: Color { let v = vurgu; return Color(light: v.accent.0, dark: v.accent.1, hcLight: v.hc.0, hcDark: v.hc.1) }
    /// Vurgu dolgusu (şimdiki durak, gönder, yolculuk) ve üstündeki mürekkep.
    static var w_accentFill: Color { let v = vurgu; return Color(light: v.fill.0, dark: v.fill.1) }
    static var w_onAccent: Color { let v = vurgu; return Color(light: v.onFill.0, dark: v.onFill.1) }
    static var w_accentSoft: Color { let v = vurgu; return Color(light: v.soft.0, dark: v.soft.1) }
    /// Süren kayıt ve gecikme ("kızıl"). Dinlenirken kayıt düğmesi mürekkeptir.
    public static let record       = Color(light: 0xA63D2A, dark: 0xE2826B)
    public static let onRecord     = Color(light: 0xFBF9F5, dark: 0x0F0E0C)
    /// Bugün (K2, 21 Kas): Apple Takvim'in kırmızısı (açıkta krem zeminde 3:1 için bir tık koyu). Bugün dairesi ve başlığı, şimdiki saat hapı
    /// ve çizgisi. Kızıl (`record`) yalnız süren kayıt ve gecikmede kalır.
    public static let today        = Color(light: 0xE02F26, dark: 0xFF453A)

    /// İçerik tonunun bu renkteki hâli (K1, 21 Kas): Kahve, Siyah, Bordo sıcak paleti olduğu gibi
    /// kullanır; Antrasit, Lacivert, Zeytin aynı açıklıkta kendi tonuna (soğuk gri, lacivert gri,
    /// yeşil gri) çevrilir. Sıcak krem içerik soğuk zeminde kahverengi kalıyordu.
    static func tone(_ t: Tone) -> Color {
        guard let a = Aile.of(look.renk) else {
            return Color(light: t.light, dark: t.dark, hcLight: t.hc?.0, hcDark: t.hc?.1)
        }
        return Color(light: a.map(t.light), dark: a.map(t.dark),
                     hcLight: t.hc.map { a.map($0.0) }, hcDark: t.hc.map { a.map($0.1) })
    }

    // MARK: Renk — Sistem paleti (nötr)
    /// Sistem rengi seçiliyken içerik tokenları Apple'ın nötr gri tonlarına ve Mac'in vurgu
    /// rengine geçer; öteki renklerde Almıla'nın sıcak paleti (`w_`) kullanılır.
    public static var neutral: Bool { look.renk == .sistem && !look.foto }
    #if os(iOS)
    /// Apple mavisi. `.tintColor` uygulamanın kendi tint'ini (bakır AccentColor) döndürüyordu.
    static let systemAccent = Color(light: 0x007AFF, dark: 0x0A84FF)
    #else
    static let systemAccent = Color(nsColor: .controlAccentColor)
    #endif
    public static var sheet: Color { neutral ? Color(light: 0xFFFFFF, dark: 0x262628) : tone(t_sheet) }
    public static var sunk: Color { neutral ? Color(light: 0xF0F0F2, dark: 0x323234) : tone(t_sunk) }
    public static var ink: Color { neutral ? Color(light: 0x1D1D1F, dark: 0xF5F5F7) : tone(t_ink) }
    public static var ink2: Color { neutral ? Color(light: 0x3A3A3C, dark: 0xE5E5EA) : tone(t_ink2) }
    public static var inkSecondary: Color { neutral ? Color(light: 0x6E6E73, dark: 0x98989D, hcLight: 0x48484A, hcDark: 0xC7C7CC) : tone(t_inkSecondary) }
    public static var inkFaint: Color { neutral ? Color(light: 0x8E8E93, dark: 0x6E6E73, hcLight: 0x6E6E73, hcDark: 0x98989D) : tone(t_inkFaint) }
    public static var rule: Color { neutral ? Color(light: 0xD2D2D7, dark: 0x38383A, hcLight: 0x8E8E93, hcDark: 0x636366) : tone(t_rule) }
    public static var accent: Color { neutral ? systemAccent : w_accent }
    public static var accentFill: Color { neutral ? systemAccent : w_accentFill }
    public static var onAccent: Color { neutral ? Color(light: 0xFFFFFF, dark: 0xFFFFFF) : w_onAccent }
    public static var accentSoft: Color { neutral ? systemAccent.opacity(0.16) : w_accentSoft }
    public static var onInk: Color { neutral ? Color(light: 0xFFFFFF, dark: 0x1D1D1F) : tone(t_onInk) }

    // MARK: Renk — çerçeve (seçime bağlı)
    /// Ekran zemininin düz rengi: seçili rengin açık ya da koyu tonu.
    public static var ground: Color { let r = look.renk; return Color(light: r.acik, dark: r.koyu) }
    /// Zeminin üstündeki serbest ikincil metin (sayfa etiketi, boş durum). Fotoğrafta grafit
    /// çamurlaşır; orada #C4BDB1.
    public static var free: Color { look.foto ? Color(hex: 0xC4BDB1) : inkSecondary }
    /// Zeminin üstündeki metin olmayan soluk öğe.
    public static var freeFaint: Color { look.foto ? Color(hex: 0xA39C90) : inkFaint }
    /// Alt çubuğun (Konuş · Yaz) arkasındaki geçiş: düz zeminde zeminin kendisi, fotoğrafta perde rengi.
    public static var barFade: Color { look.foto ? Color(hex: 0x0F0E0C) : ground }
    /// Cam kartın kenarı ve üst parıltısı.
    static let camLine = Color(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.55, darkAlpha: 0.09)
    static let camHi   = Color(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.85, darkAlpha: 0.16)
    static let shadow  = Color(light: 0x0F0E0C, dark: 0x000000, lightAlpha: 0.07, darkAlpha: 0.30)

    /// Notion kutucuk tonları: yalnız sayfa simgesinin (emoji) küçük zemini. Anlam taşımaz,
    /// koleksiyonu tanıtır; metin rengi olmaz. Ölçüm: `tools/kontrast.py`.
    static let notionTints: [String: (UInt32, UInt32)] = [
        "gray": (0xF1F1EF, 0x2A2A28), "brown": (0xF4EEEE, 0x352721), "orange": (0xFBECDD, 0x3A281C),
        "yellow": (0xFBF3DB, 0x362C1E), "green": (0xEDF3EC, 0x1E2D26), "blue": (0xE7F3F8, 0x152C38),
        "purple": (0xF6F3F9, 0x2D2435), "pink": (0xFAF1F5, 0x38232D), "red": (0xFDEBEC, 0x3A2422),
    ]
    public static func notionTint(_ name: String?) -> Color {
        guard let name, let t = notionTints[name] else { return sunk }
        return Color(light: t.0, dark: t.1)
    }

    // MARK: Yazı — her yer SF, Almıla ölçeği
    // Telefonda Dinamik Yazı ile büyür. Mac'te sistem stilleri sabit boyutta çizilir; orada
    // Görüntü > Büyüt/Küçült (`MacZoom`) `zoomScale`'i değiştirir, bütün stiller onunla ölçeklenir.

    /// Mac yazı ölçeği (1 = sistem boyutu). Telefonda kullanılmaz.
    nonisolated(unsafe) public static var zoomScale: CGFloat = 1

    /// Bir yazı stilinin bu platformdaki fontu: telefonda sistem stili, Mac'te ölçekli boyut.
    public static func f(_ style: Font.TextStyle, design: Font.Design = .default) -> Font {
        #if os(macOS)
        let base: CGFloat
        switch style {
        case .largeTitle: base = 26
        case .title: base = 22
        case .title2: base = 17
        case .title3: base = 15
        case .headline: return .system(size: 13 * zoomScale, weight: .bold, design: design)
        case .subheadline: base = 11
        case .body: base = 13
        case .callout: base = 12
        case .footnote, .caption, .caption2: base = 10
        default: base = 13
        }
        return .system(size: (base * zoomScale).rounded(), design: design)
        #else
        return .system(style, design: design)
        #endif
    }

    /// Sayfa başlığı (sekme kökü, koleksiyon, not).
    public static var pageTitle: Font { f(.largeTitle).weight(.bold) }
    public static let pageTracking: CGFloat = -0.8
    /// Gün başlığı (içerikte, kartların üstünde).
    public static var dayTitle: Font { f(.title2).weight(.bold) }
    /// Bölüm başlığı (kartın üstünde, zeminde).
    public static var sectionTitle: Font { f(.headline) }
    /// Günlük metni, döküm, not gövdesi.
    public static var journal: Font { f(.body) }
    public static let journalLineSpacing: CGFloat = 3
    public static var placeName: Font { f(.body).weight(.medium) }
    public static var ui: Font { f(.body) }
    public static var meta: Font { f(.footnote).monospacedDigit() }
    /// Etiket: sayfa etiketi, alan adı, kart içi küçük başlık, çip.
    public static var caption: Font { f(.caption).weight(.medium) }
    public static var noteTitle: Font { f(.callout).weight(.medium) }
    public static var noteHeading: Font { f(.title).weight(.bold) }
    public static var mdH1: Font { f(.title2).weight(.bold) }
    public static var mdH2: Font { f(.title3).weight(.semibold) }
    public static var mdH3: Font { f(.headline) }
    public static var code: Font { f(.footnote, design: .monospaced) }
    public static var tileTitle: Font { f(.subheadline).weight(.medium) }
    public static var button: Font { f(.callout).weight(.medium) }
    /// Notion sayfa simgesi (emoji).
    public static var tileEmoji: Font { f(.title3) }
    public static var rowEmoji: Font { f(.body) }

    // MARK: Aralık ve ölçü
    public enum Space {
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
    }
    public static let gutter: CGFloat = 28
    /// Kart, yazı alanı, düğme.
    public static let radius: CGFloat = 12
    /// Kart içindeki küçük yüzey (kod bloğu, simge karesi).
    public static let radiusSmall: CGFloat = 8
    public static let recordSize: CGFloat = 88
    public static let captureSize: CGFloat = 168
    public static let hairline: CGFloat = 1
    public static let contentMaxWidth: CGFloat = 720
    /// Notlar ana ekranı Mac'te biraz daha geniş (iki sütun + 3'lü ızgara).
    public static let notesMaxWidth: CGFloat = 880
    /// Koleksiyon kutucuğunun en az yüksekliği (simge + ad + sayı).
    public static let tileHeight: CGFloat = 104
    /// Notion kapağı (koleksiyon ve not sayfasının başı).
    public static let coverHeight: CGFloat = 120
    /// Satırdaki sayfa simgesinin karesi.
    public static let iconSize: CGFloat = 32
    /// Kartın iç boşluğu.
    public static let cardPad: CGFloat = 14
    /// Bölümler (başlık + kart) arası.
    public static let sectionGap: CGFloat = 24

    #if os(iOS)
    public static let edge: CGFloat = Space.l
    /// Telefonda açıklama paragrafı yok (Osman'ın tercihi); Mac'te kısa dipnot kalır.
    public static let showsExplanations = false
    #else
    public static let edge: CGFloat = Space.xl
    public static let showsExplanations = true
    #endif
}

extension Color {
    /// Açık/koyu moda göre çözülen renk (iki platform).
    /// `hcLight`/`hcDark`: Yüksek Kontrast (Kontrastı Artır) açıkken kullanılan karşılıklar.
    init(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1,
         hcLight: UInt32? = nil, hcDark: UInt32? = nil) {
        #if os(iOS)
        self.init(uiColor: UIColor { t in
            let high = t.accessibilityContrast == .high
            return t.userInterfaceStyle == .dark
                ? UIColor(hex: high ? (hcDark ?? dark) : dark, alpha: darkAlpha)
                : UIColor(hex: high ? (hcLight ?? light) : light, alpha: lightAlpha)
        })
        #else
        self.init(nsColor: NSColor(name: nil) { ap in
            switch ap.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua]) {
            case .darkAqua: NSColor(hex: dark, alpha: darkAlpha)
            case .accessibilityHighContrastDarkAqua: NSColor(hex: hcDark ?? dark, alpha: darkAlpha)
            case .accessibilityHighContrastAqua: NSColor(hex: hcLight ?? light, alpha: lightAlpha)
            default: NSColor(hex: light, alpha: lightAlpha)
            }
        })
        #endif
    }

    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

#if os(iOS)
extension UIColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
#else
extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
#endif

// MARK: - Metin değiştiricileri

extension View {
    /// Günlük metni (Osman'ın sözü).
    func journalText() -> some View {
        self.font(Theme.journal)
            .lineSpacing(Theme.journalLineSpacing)
            .foregroundStyle(Theme.ink)
    }

    /// Saat, süre, sayı: kart içinde.
    func metaText() -> some View {
        self.font(Theme.meta).foregroundStyle(Theme.inkSecondary)
    }

    /// İçeriği okunur genişlikte tutar (Mac ve geniş ekran).
    func readableWidth() -> some View {
        self.frame(maxWidth: Theme.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Bir içerik tonunun açık, koyu ve yüksek kontrast değerleri.
struct Tone {
    var light: UInt32
    var dark: UInt32
    var hc: (UInt32, UInt32)?
    init(_ light: UInt32, _ dark: UInt32, hc: (UInt32, UInt32)? = nil) { self.light = light; self.dark = dark; self.hc = hc }
}

/// Soğuk renk aileleri: sıcak tonun açıklığı korunur, renk özü ve doygunluğu ailenin olur.
/// Aynı dönüşüm `tools/kontrast.py`'de; değer değişirse ikisi birlikte.
struct Aile {
    var hue: Double        // derece
    var satCap: Double     // 0…1

    static func of(_ r: Renk) -> Aile? {
        switch r {
        case .antrasit: Aile(hue: 222, satCap: 0.06)
        case .lacivert: Aile(hue: 213, satCap: 0.16)
        case .zeytin: Aile(hue: 88, satCap: 0.12)
        default: nil
        }
    }

    func map(_ hex: UInt32) -> UInt32 {
        let r = Double((hex >> 16) & 0xFF) / 255, g = Double((hex >> 8) & 0xFF) / 255, b = Double(hex & 0xFF) / 255
        let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2
        let s0 = mx == mn ? 0 : (l > 0.5 ? (mx - mn) / (2 - mx - mn) : (mx - mn) / (mx + mn))
        let s = min(s0, satCap), h = hue / 360
        func ch(_ t0: Double, _ p: Double, _ q: Double) -> Double {
            var t = t0; if t < 0 { t += 1 }; if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
        let rr = s == 0 ? l : ch(h + 1.0 / 3, p, q), gg = s == 0 ? l : ch(h, p, q), bb = s == 0 ? l : ch(h - 1.0 / 3, p, q)
        func c(_ v: Double) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return (c(rr) << 16) | (c(gg) << 8) | c(bb)
    }
}

/// Bir rengin vurgu seti (açık, koyu).
struct Vurgu {
    var accent: (UInt32, UInt32)
    var hc: (UInt32, UInt32)
    var fill: (UInt32, UInt32)
    var soft: (UInt32, UInt32)
    /// Dolgunun üstündeki mürekkep.
    var onFill: (UInt32, UInt32) = (0x0F0E0C, 0x0F0E0C)
    /// Tek renk (Siyah): vurgu mürekkebin tonunda; dokunulabilir yazı ağırlıkla ayrılır.
    var mono = false

    static func of(_ r: Renk) -> Vurgu {
        switch r {
        case .lacivert: Vurgu(accent: (0x2C5182, 0x7FA7DB), hc: (0x1F3F68, 0xA2C1E9), fill: (0x5483C0, 0x6F99D0), soft: (0xD1DEEE, 0x1A222C))
        case .zeytin: Vurgu(accent: (0x526B2C, 0xB5D387), hc: (0x3B4F1F, 0xCBE3A8), fill: (0x93B65E, 0xA8C877), soft: (0xE2EBD4, 0x252B1B))
        case .bordo: Vurgu(accent: (0x802E39, 0xD8828D), hc: (0x66212B, 0xE7A4AD), fill: (0xBF5F6C, 0xCD727E), soft: (0xEDD2D6, 0x2C1A1D))
        case .antrasit: Vurgu(accent: (0x40556E, 0x95ABC5), hc: (0x304257, 0xB3C4D8), fill: (0x6E88A6, 0x869EB9), soft: (0xD8DFE7, 0x1E2328))
        // Siyah tek renk (Osman, 21 Kas: "bakır vurguyu sevmiyorum"): açıkta koyu grafit, koyuda kırık
        // beyaz; dolgu aynı tonda, üstü ters mürekkep. Renk yalnız bugünde ve takvim etkinliğinde.
        case .siyah: Vurgu(accent: (0x2B2824, 0xF2EDE4), hc: (0x0F0E0C, 0xFFFFFF), fill: (0x3A3632, 0xDCD5C9),
                           soft: (0xE6E0D6, 0x2A2723), onFill: (0xF2EDE4, 0x0F0E0C), mono: true)
        // Kahve (ve fotoğraflı görünüm): Almıla'nın aşı rengi.
        default: Vurgu(accent: (0x8A5524, 0xE3AF77), hc: (0x663C17, 0xEFC79C), fill: (0xC98A4B, 0xD9A066), soft: (0xF0E2CF, 0x2E2418))
        }
    }
}
