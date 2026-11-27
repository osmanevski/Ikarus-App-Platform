import SwiftUI
import AppKit

// Canlı önizlemeli Markdown düzenleyicisi (Obsidian / Bear kalıbı). Kayıt düz Markdown'dır;
// düzenleyici `MarkdownLive.parse` aralıklarına göre yalnız çizimi biçimler. İmlecin bulunduğu
// satırda işaretler görünür, öteki satırlarda gizlenir (glif üretilmez, metin değişmez).
// TextKit 1: glif gizleme `NSLayoutManagerDelegate.shouldGenerateGlyphs`, madde imi / onay kutusu
// / alıntı çizgisi `LiveLayoutManager.drawGlyphs` ile.

extension NSAttributedString.Key {
    static let mdHidden = NSAttributedString.Key("ikarus.mdHidden")
    static let mdBullet = NSAttributedString.Key("ikarus.mdBullet")
    static let mdTask = NSAttributedString.Key("ikarus.mdTask")          // Bool (işaretli mi)
    static let mdTaskBox = NSAttributedString.Key("ikarus.mdTaskBox")    // NSValue(range): tıklanabilir kutu
    static let mdQuote = NSAttributedString.Key("ikarus.mdQuote")
    static let mdLink = NSAttributedString.Key("ikarus.mdLink")          // String: hedef
}

/// Yazı tipleri ve renkler: okuma görünümüyle (`MarkdownView`) aynı ölçüler.
@MainActor enum LiveStyle {
    /// Sistem stili boyutu × Mac yazı ölçeği (Görüntü > Büyüt/Küçült).
    static func size(_ s: NSFont.TextStyle) -> CGFloat { (NSFont.preferredFont(forTextStyle: s).pointSize * Theme.zoomScale).rounded() }
    static var body: NSFont { NSFont.systemFont(ofSize: size(.body)) }
    static func heading(_ level: Int) -> NSFont {
        switch level {
        case 1: NSFont.systemFont(ofSize: size(.title2), weight: .bold)
        case 2: NSFont.systemFont(ofSize: size(.title3), weight: .semibold)
        default: NSFont.systemFont(ofSize: size(.headline), weight: .bold)
        }
    }
    static var code: NSFont { NSFont.monospacedSystemFont(ofSize: size(.footnote), weight: .regular) }
    static var ink: NSColor { NSColor(Theme.ink) }
    static var secondary: NSColor { NSColor(Theme.inkSecondary) }
    static var faint: NSColor { NSColor(Theme.inkFaint) }
    static var accent: NSColor { NSColor(Theme.accent) }
    static var sunk: NSColor { NSColor(Theme.sunk) }
    static var paragraph: NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = Theme.journalLineSpacing
        p.paragraphSpacing = 0
        return p
    }
    static var base: [NSAttributedString.Key: Any] {
        [.font: body, .foregroundColor: ink, .paragraphStyle: paragraph]
    }
}

// MARK: - Yerleşim: gizleme ve çizim

final class LiveLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    override init() { super.init(); delegate = self }
    required init?(coder: NSCoder) { super.init(coder: coder); delegate = self }

    /// `mdHidden` karakterlerin glifi üretilmez: yer kaplamaz, metin olduğu gibi kalır.
    func layoutManager(_ lm: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes: UnsafePointer<Int>, font: NSFont, forGlyphRange range: NSRange) -> Int {
        guard let ts = lm.textStorage, range.length > 0 else { return 0 }
        var changed = false
        var newProps = [NSLayoutManager.GlyphProperty](repeating: [], count: range.length)
        for i in 0..<range.length {
            newProps[i] = props[i]
            let ci = characterIndexes[i]
            if ci < ts.length, ts.attribute(.mdHidden, at: ci, effectiveRange: nil) != nil {
                newProps[i] = .null
                changed = true
            }
        }
        guard changed else { return 0 }
        newProps.withUnsafeBufferPointer { p in
            lm.setGlyphs(glyphs, properties: p.baseAddress!, characterIndexes: characterIndexes, font: font, forGlyphRange: range)
        }
        return range.length
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let ts = textStorage, let tc = textContainers.first else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)

        func rect(_ r: NSRange) -> NSRect {
            var g = glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            if g.length == 0 { g.length = 1 }
            return boundingRect(forGlyphRange: g, in: tc).offsetBy(dx: origin.x, dy: origin.y)
        }

        ts.enumerateAttribute(.mdQuote, in: chars) { v, r, _ in
            guard v != nil else { return }
            enumerateLineFragments(forGlyphRange: glyphRange(forCharacterRange: r, actualCharacterRange: nil)) { frag, _, _, _, _ in
                let bar = NSRect(x: origin.x, y: frag.minY + origin.y + 2, width: 2.5, height: frag.height - 4)
                LiveStyle.faint.setFill()
                NSBezierPath(roundedRect: bar, xRadius: 1.25, yRadius: 1.25).fill()
            }
        }
        ts.enumerateAttribute(.mdBullet, in: chars) { v, r, _ in
            guard v != nil else { return }
            let b = rect(r)
            let d: CGFloat = 5
            LiveStyle.secondary.setFill()
            NSBezierPath(ovalIn: NSRect(x: b.midX - d / 2, y: b.midY - d / 2 + 1, width: d, height: d)).fill()
        }
        ts.enumerateAttribute(.mdTask, in: chars) { v, r, _ in
            guard let checked = v as? Bool else { return }
            let b = rect(r)
            let s = min(b.height - 2, 14)
            let box = NSRect(x: b.minX, y: b.midY - s / 2, width: s, height: s)
            let path = NSBezierPath(roundedRect: box, xRadius: 3.5, yRadius: 3.5)
            if checked {
                LiveStyle.accent.setFill(); path.fill()
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: box.minX + s * 0.25, y: box.midY))
                tick.line(to: NSPoint(x: box.minX + s * 0.43, y: box.minY + s * 0.7))
                tick.line(to: NSPoint(x: box.minX + s * 0.76, y: box.minY + s * 0.3))
                tick.lineWidth = 1.8; tick.lineCapStyle = .round; tick.lineJoinStyle = .round
                NSColor.white.setStroke(); tick.stroke()
            } else {
                path.lineWidth = 1.3
                LiveStyle.secondary.setStroke(); path.stroke()
            }
        }
    }
}

// MARK: - Metin görünümü

final class LiveTextView: NSTextView {
    var onFocus: ((Bool) -> Void)?
    /// Pencereye girince (ya da pencere değişince) yeniden biçim: öncesinde verilen nitelikler
    /// düz metin görünümünde pencereye yerleşirken sıfırlanabiliyor.
    var onWindow: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
    }
    var onOpenLink: ((String, String) -> Void)?     // (hedef, etiket)

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder(); if ok { onFocus?(true) }; return ok
    }
    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder(); if ok { onFocus?(false) }; return ok
    }

    private func charIndex(_ event: NSEvent) -> Int? {
        guard let lm = layoutManager, let tc = textContainer, let ts = textStorage, ts.length > 0 else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        let pt = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        var frac: CGFloat = 0
        let g = lm.glyphIndex(for: pt, in: tc, fractionOfDistanceThroughGlyph: &frac)
        let r = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
        guard r.insetBy(dx: -2, dy: -2).contains(pt) else { return nil }
        return lm.characterIndexForGlyph(at: g)
    }

    override func mouseDown(with event: NSEvent) {
        if let ci = charIndex(event), let ts = textStorage {
            // Onay kutusu: tek tık çevirir (geri alınabilir değişiklik).
            if let v = ts.attribute(.mdTaskBox, at: ci, effectiveRange: nil) as? NSValue,
               let t = MarkdownLive.toggle(string, box: v.rangeValue),
               shouldChangeText(in: t.range, replacementString: t.replacement) {
                ts.replaceCharacters(in: t.range, with: t.replacement)
                didChangeText()
                undoManager?.setActionName("Görev")
                return
            }
            // Bağlantı: ⌘-tık açar.
            if event.modifierFlags.contains(.command), let target = ts.attribute(.mdLink, at: ci, effectiveRange: nil) as? String {
                var r = NSRange()
                _ = ts.attribute(.mdLink, at: ci, effectiveRange: &r)
                onOpenLink?(target, (string as NSString).substring(with: r))
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let lm = layoutManager, let tc = textContainer, let ts = textStorage, ts.length > 0 else { return }
        ts.enumerateAttribute(.mdTaskBox, in: NSRange(location: 0, length: ts.length)) { v, r, _ in
            guard v != nil else { return }
            let rect = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: tc)
            addCursorRect(rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y), cursor: .pointingHand)
        }
    }

    /// İçeriğin yüksekliği (SwiftUI boyutu için).
    func contentHeight(width: CGFloat) -> CGFloat {
        guard let lm = layoutManager, let tc = textContainer else { return 0 }
        tc.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc).height
        let extra = lm.extraLineFragmentRect.height
        return ceil(max(used, extra, LiveStyle.body.boundingRectForFont.height)) + 2
    }
}

// MARK: - Biçimleyici

@MainActor enum LiveStyler {
    /// Bütün metni yeniden biçimler. `active`: işaretleri görünür kalacak satır(lar).
    #if DEBUG
    /// Yalnız ekran görüntüsü (`-macLiveLine N`): her biçimlemede N. satır etkin.
    static let debugLine = AppModel.arg("-macLiveLine").flatMap(Int.init)
    #endif

    static func apply(_ tv: NSTextView, active given: NSRange?) {
        guard let ts = tv.textStorage else { return }
        let full = NSRange(location: 0, length: ts.length)
        let text = ts.string
        let runs = MarkdownLive.parse(text)
        let lines = MarkdownLive.lines(text)
        var active = given
        #if DEBUG
        if let n = debugLine, n < lines.count { active = lines[n] }
        #endif
        func isActive(_ r: NSRange) -> Bool {
            guard let a = active else { return false }
            // Satırı bul: aralığın başladığı satır etkin satırlarla kesişiyor mu?
            let line = lines.first { r.location >= $0.location && r.location <= NSMaxRange($0) } ?? r
            return NSIntersectionRange(line, a).length > 0 || (a.length == 0 && a.location >= line.location && a.location <= NSMaxRange(line))
        }

        ts.beginEditing()
        ts.setAttributes(LiveStyle.base, range: full)
        for run in runs {
            let r = run.range
            guard NSMaxRange(r) <= ts.length, r.length > 0 || run.kind == .quote else { continue }
            let on = isActive(r)
            switch run.kind {
            case .heading(let level):
                // Üst boşluk (paragraphSpacingBefore) yok: işaret gizliyken uygulanmıyor, satır
                // etkinleşince sayfa kayıyordu. Boşluğu Markdown'daki boş satır verir.
                // İşaret dahil bütün satır başlık yazı tipinde: satır yüksekliği etkin/etkin değil aynı.
                let lr = lines.first { r.location >= $0.location && r.location <= NSMaxRange($0) } ?? r
                ts.addAttribute(.font, value: LiveStyle.heading(level), range: NSUnionRange(lr, r))
            case .bold: trait(ts, r, .boldFontMask)
            case .italic: trait(ts, r, .italicFontMask)
            case .code:
                ts.addAttributes([.font: LiveStyle.code, .backgroundColor: LiveStyle.sunk], range: r)
            case .codeBlock:
                if r.length > 0 { ts.addAttributes([.font: LiveStyle.code, .backgroundColor: LiveStyle.sunk], range: r) }
            case .marker:
                if on { ts.addAttribute(.foregroundColor, value: LiveStyle.faint, range: r) }
                else { ts.addAttribute(.mdHidden, value: true, range: r) }
            case .bullet:
                if on { ts.addAttribute(.foregroundColor, value: LiveStyle.secondary, range: r) }
                else { ts.addAttributes([.foregroundColor: NSColor.clear, .mdBullet: true], range: r) }
            case .ordered:
                ts.addAttribute(.foregroundColor, value: LiveStyle.secondary, range: r)
            case .task(let checked):
                ts.addAttribute(.mdTaskBox, value: NSValue(range: r), range: r)
                if !on {
                    ts.addAttributes([.foregroundColor: NSColor.clear, .mdTask: checked], range: r)
                    // Kutu "[ ]" genişliğinden geniş: son karaktere boşluk eklenir, metne yapışmasın.
                    ts.addAttribute(.kern, value: 6, range: NSRange(location: NSMaxRange(r) - 1, length: 1))
                }
            case .done:
                ts.addAttributes([.foregroundColor: LiveStyle.secondary,
                                  .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: r)
            case .quote:
                let p = (LiveStyle.paragraph.mutableCopy() as! NSMutableParagraphStyle)
                p.firstLineHeadIndent = 14; p.headIndent = 14
                // Paragraf biçimi satırın tamamına (ilk karakterinden okunur), çizgi yalnız içeriğe.
                if let lr = lines.first(where: { r.location >= $0.location && r.location <= NSMaxRange($0) }), lr.length > 0 {
                    ts.addAttribute(.paragraphStyle, value: p, range: lr)
                }
                guard r.length > 0 else { continue }
                ts.addAttributes([.foregroundColor: LiveStyle.secondary, .mdQuote: true], range: r)
                trait(ts, r, .italicFontMask)
            case .link(let target, _):
                ts.addAttributes([.foregroundColor: LiveStyle.accent, .mdLink: target], range: r)
            }
        }
        ts.endEditing()
        if let lm = tv.layoutManager {
            lm.invalidateGlyphs(forCharacterRange: full, changeInLength: 0, actualCharacterRange: nil)
            lm.invalidateLayout(forCharacterRange: full, actualCharacterRange: nil)
        }
        tv.typingAttributes = LiveStyle.base
        tv.window?.invalidateCursorRects(for: tv)
    }

    private static func trait(_ ts: NSTextStorage, _ r: NSRange, _ t: NSFontTraitMask) {
        ts.enumerateAttribute(.font, in: r) { v, sub, _ in
            let f = (v as? NSFont) ?? LiveStyle.body
            ts.addAttribute(.font, value: NSFontManager.shared.convert(f, toHaveTrait: t), range: sub)
        }
    }
}

// MARK: - SwiftUI sarmalayıcı

struct MacLiveMarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var onOpenLink: (String, String) -> Void = { _, _ in }
    var focusRequest: Int = 0

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> LiveTextView {
        let storage = NSTextStorage()
        let lm = LiveLayoutManager()
        storage.addLayoutManager(lm)
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        lm.addTextContainer(container)
        let tv = LiveTextView(frame: .zero, textContainer: container)
        tv.isRichText = false                     // yapıştırılan metin biçimsiz: Markdown olarak kalır
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isEditable = true
        tv.isSelectable = true
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainerInset = .zero
        tv.isAutomaticQuoteSubstitutionEnabled = false   // Markdown işaretleri bozulmasın
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.insertionPointColor = LiveStyle.accent
        tv.typingAttributes = LiveStyle.base
        tv.delegate = context.coordinator
        tv.string = text
        tv.onFocus = { [weak coord = context.coordinator, weak tv] on in
            guard let coord, let tv else { return }
            coord.focused = on
            coord.restyle(tv, force: true)
        }
        tv.onOpenLink = { target, label in context.coordinator.parent.onOpenLink(target, label) }
        tv.onWindow = { [weak coord = context.coordinator, weak tv] in
            guard let coord, let tv else { return }
            DispatchQueue.main.async { coord.restyle(tv, force: true) }
        }
        LiveStyler.apply(tv, active: nil)
        return tv
    }

    func updateNSView(_ tv: LiveTextView, context: Context) {
        context.coordinator.parent = self
        if tv.string != text, !tv.hasMarkedText() {
            // Dışarıdan gelen değişiklik (sunucudakini al, ilk yükleme): geri al geçmişi temizlenir.
            tv.string = text
            tv.undoManager?.removeAllActions(withTarget: tv.textStorage as Any)
            context.coordinator.restyle(tv, force: true)
        }
        if focusRequest != context.coordinator.lastFocusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            DispatchQueue.main.async { tv.window?.makeFirstResponder(tv); tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0)) }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: LiveTextView, context: Context) -> CGSize? {
        let w = max(120, proposal.width ?? 480)
        return CGSize(width: w, height: tv.contentHeight(width: w))
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacLiveMarkdownEditor
        var focused = false
        var activeLines: NSRange?
        var lastFocusRequest = 0
        init(_ p: MacLiveMarkdownEditor) { parent = p; lastFocusRequest = p.focusRequest }

        /// Etkin satır(lar): seçimin kapsadığı paragraflar; odak yoksa hiçbiri (her şey biçimli).
        func currentLines(_ tv: NSTextView) -> NSRange? {
            guard focused else { return nil }
            let ns = tv.string as NSString
            let sel = tv.selectedRange()
            guard sel.location <= ns.length else { return nil }
            return ns.paragraphRange(for: sel)
        }

        func restyle(_ tv: NSTextView, force: Bool) {
            let lines = currentLines(tv)
            guard force || lines != activeLines else { return }
            activeLines = lines
            LiveStyler.apply(tv, active: lines)
            tv.invalidateIntrinsicContentSize()
        }

        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            if parent.text != tv.string { parent.text = tv.string }
            // Ölü tuşla bileşen yazılırken (^ + a → â) biçim dokunulmaz; bileşen bitince yapılır.
            if !tv.hasMarkedText() { restyle(tv, force: true) }
        }

        func textViewDidChangeSelection(_ n: Notification) {
            guard let tv = n.object as? NSTextView, !tv.hasMarkedText() else { return }
            restyle(tv, force: false)
        }
    }
}
