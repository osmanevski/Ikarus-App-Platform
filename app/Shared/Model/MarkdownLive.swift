import Foundation

// Canlı önizlemeli Markdown düzenleyicisi için saf ayrıştırma (Obsidian/Bear kalıbı).
// Metin değişmez; düzenleyici bu aralıklara göre yalnız çizimi biçimler: işaretler (`#`, `**`,
// `[[ ]]`…) imlecin bulunmadığı satırlarda gizlenir. Aralıklar NSString (UTF-16) birimindedir:
// Türkçe harfler ve emoji NSTextView ile aynı sayılır.

public enum MDLiveKind: Equatable, Sendable {
    /// Başlık içeriği (işaret hariç), düzey 1–6.
    case heading(Int)
    case bold, italic, code
    /// Gizlenebilir sözdizimi: `## `, `**`, `` ` ``, `[[`, `hedef|`, `]]`, `> `, görev satırında `- `.
    case marker
    /// Madde imi karakteri (`-`, `*`, `+`): satır etkin değilken • olarak çizilir.
    case bullet
    /// Sıralı madde işareti (`1.`): görünür kalır, ikincil renkte.
    case ordered
    /// Görev kutusu `[ ]` / `[x]`: etkin değilken onay kutusu olarak çizilir, tıklanınca değişir.
    case task(checked: Bool)
    /// Tamamlanmış görevin metni.
    case done
    /// Alıntı içeriği (`> ` sonrası).
    case quote
    /// Bağlantı etiketi; `target` wiki hedefi ya da URL.
    case link(target: String, wiki: Bool)
    /// Çitli kod bloğu satırı (çit dahil).
    case codeBlock
}

public struct MDLiveRun: Equatable, Sendable {
    public var range: NSRange
    public var kind: MDLiveKind
    public init(_ range: NSRange, _ kind: MDLiveKind) { self.range = range; self.kind = kind }
}

public enum MarkdownLive {
    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }

    static let heading = rx(#"^(#{1,6})[ \t]+"#)
    static let quote = rx(#"^>[ \t]?"#)
    static let task = rx(#"^([ \t]*)([-*+])[ \t]+(\[[ xX]\])(?=[ \t]|$)[ \t]?"#)
    static let bullet = rx(#"^([ \t]*)([-*+])[ \t]+"#)
    static let ordered = rx(#"^([ \t]*)(\d{1,9}[.)])[ \t]+"#)
    static let fence = rx(#"^[ \t]*(```|~~~)"#)
    static let codeSpan = rx(#"`([^`\n]+)`"#)
    static let wiki = rx(#"\[\[([^\]|#\n]+)(#[^\]|\n]*)?(?:\|([^\]\n]+))?\]\]"#)
    static let mdLink = rx(#"(?<!!)\[([^\]\n]+)\]\(([^)\s]+)\)"#)
    static let bold = rx(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    static let italic = rx(#"(?<![*\w])([*_])(?![*_\s])(.+?)(?<![\s*_])\1(?![*\w])"#)

    /// Metnin satırları (satır sonu hariç aralıklar).
    public static func lines(_ text: String) -> [NSRange] {
        let ns = text as NSString
        var out: [NSRange] = []
        var start = 0
        func add(_ end: Int) {
            var len = end - start
            if len > 0, ns.character(at: start + len - 1) == 13 { len -= 1 }   // \r\n
            out.append(NSRange(location: start, length: len))
        }
        for i in 0..<ns.length where ns.character(at: i) == 10 { add(i); start = i + 1 }
        add(ns.length)
        return out
    }

    /// Bütün metnin biçim aralıkları (mutlak, UTF-16).
    public static func parse(_ text: String) -> [MDLiveRun] {
        let ns = text as NSString
        var runs: [MDLiveRun] = []
        var inFence = false
        for line in lines(text) {
            let s = ns.substring(with: line)
            let ls = s as NSString
            func abs(_ r: NSRange) -> NSRange { NSRange(location: line.location + r.location, length: r.length) }
            let full = NSRange(location: 0, length: ls.length)

            if fence.firstMatch(in: s, range: full) != nil {
                runs.append(MDLiveRun(line, .codeBlock))
                inFence.toggle()
                continue
            }
            if inFence { runs.append(MDLiveRun(line, .codeBlock)); continue }

            var contentStart = 0
            if let m = heading.firstMatch(in: s, range: full) {
                runs.append(MDLiveRun(abs(m.range), .marker))
                contentStart = m.range.length
                runs.append(MDLiveRun(abs(NSRange(location: contentStart, length: ls.length - contentStart)),
                                      .heading(m.range(at: 1).length)))
            } else if let m = quote.firstMatch(in: s, range: full) {
                runs.append(MDLiveRun(abs(m.range), .marker))
                contentStart = m.range.length
                // Alıntı aralığı işaretten sonrası: gizli işaretin glifi çizgi konumunu kaydırmasın.
                runs.append(MDLiveRun(abs(NSRange(location: contentStart, length: ls.length - contentStart)), .quote))
            } else if let m = task.firstMatch(in: s, range: full) {
                let box = m.range(at: 3)
                let dash = NSRange(location: m.range(at: 2).location, length: box.location - m.range(at: 2).location)
                runs.append(MDLiveRun(abs(dash), .marker))
                let checked = ls.substring(with: box).lowercased() == "[x]"
                runs.append(MDLiveRun(abs(box), .task(checked: checked)))
                contentStart = m.range.length
                if checked, ls.length > contentStart {
                    runs.append(MDLiveRun(abs(NSRange(location: contentStart, length: ls.length - contentStart)), .done))
                }
            } else if let m = bullet.firstMatch(in: s, range: full) {
                runs.append(MDLiveRun(abs(m.range(at: 2)), .bullet))
                contentStart = m.range.length
            } else if let m = ordered.firstMatch(in: s, range: full) {
                runs.append(MDLiveRun(abs(m.range(at: 2)), .ordered))
                contentStart = m.range.length
            }
            runs += inline(s, from: contentStart).map { MDLiveRun(abs($0.range), $0.kind) }
        }
        return runs
    }

    /// Satır içi biçimler: kod, bağlantı, kalın, italik. Kod ve bağlantı içinde başka biçim aranmaz.
    static func inline(_ s: String, from start: Int) -> [MDLiveRun] {
        let ls = s as NSString
        guard start < ls.length else { return [] }
        let scope = NSRange(location: start, length: ls.length - start)
        var out: [MDLiveRun] = []
        var taken: [NSRange] = []
        func free(_ r: NSRange) -> Bool { !taken.contains { NSIntersectionRange($0, r).length > 0 } }

        for m in codeSpan.matches(in: s, range: scope) {
            out.append(MDLiveRun(NSRange(location: m.range.location, length: 1), .marker))
            out.append(MDLiveRun(m.range(at: 1), .code))
            out.append(MDLiveRun(NSRange(location: NSMaxRange(m.range) - 1, length: 1), .marker))
            taken.append(m.range)
        }
        for m in wiki.matches(in: s, range: scope) where free(m.range) {
            let target = ls.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let alias = m.range(at: 3)
            if alias.location != NSNotFound {
                // [[hedef#bölüm|etiket]]: etiket görünür, "[[hedef#bölüm|" ve "]]" gizlenir.
                out.append(MDLiveRun(NSRange(location: m.range.location, length: alias.location - m.range.location), .marker))
                out.append(MDLiveRun(alias, .link(target: target, wiki: true)))
            } else {
                out.append(MDLiveRun(NSRange(location: m.range.location, length: 2), .marker))
                let head = m.range(at: 2)
                let labelEnd = head.location != NSNotFound ? head.location : NSMaxRange(m.range) - 2
                out.append(MDLiveRun(NSRange(location: m.range.location + 2, length: labelEnd - m.range.location - 2),
                                     .link(target: target, wiki: true)))
                if head.location != NSNotFound { out.append(MDLiveRun(head, .marker)) }
            }
            out.append(MDLiveRun(NSRange(location: NSMaxRange(m.range) - 2, length: 2), .marker))
            taken.append(m.range)
        }
        for m in mdLink.matches(in: s, range: scope) where free(m.range) {
            out.append(MDLiveRun(NSRange(location: m.range.location, length: 1), .marker))
            out.append(MDLiveRun(m.range(at: 1), .link(target: ls.substring(with: m.range(at: 2)), wiki: false)))
            out.append(MDLiveRun(NSRange(location: NSMaxRange(m.range(at: 1)), length: NSMaxRange(m.range) - NSMaxRange(m.range(at: 1))), .marker))
            taken.append(m.range)
        }
        for (re, kind) in [(bold, MDLiveKind.bold), (italic, MDLiveKind.italic)] {
            for m in re.matches(in: s, range: scope) where free(m.range) {
                let mark = m.range(at: 1).length
                out.append(MDLiveRun(NSRange(location: m.range.location, length: mark), .marker))
                out.append(MDLiveRun(m.range(at: 2), kind))
                out.append(MDLiveRun(NSRange(location: NSMaxRange(m.range) - mark, length: mark), .marker))
                if kind == .bold { taken.append(NSRange(location: m.range.location, length: mark)); taken.append(NSRange(location: NSMaxRange(m.range) - mark, length: mark)) }
            }
        }
        return out
    }

    /// Görev kutusunu çevirir: `[ ]` ↔ `[x]`. Döner: değişecek tek karakterin aralığı ve yeni değeri.
    public static func toggle(_ text: String, box: NSRange) -> (range: NSRange, replacement: String)? {
        let ns = text as NSString
        guard box.length == 3, NSMaxRange(box) <= ns.length else { return nil }
        let mid = NSRange(location: box.location + 1, length: 1)
        let c = ns.substring(with: mid)
        return (mid, c == " " ? "x" : " ")
    }
}
