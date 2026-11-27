import XCTest

/// Canlı önizleme ayrıştırıcısı: satır → biçim aralıkları (UTF-16).
final class MarkdownLiveTests: XCTestCase {
    func runs(_ s: String) -> [(String, MDLiveKind)] {
        let ns = s as NSString
        return MarkdownLive.parse(s).map { (ns.substring(with: $0.range), $0.kind) }
    }
    func has(_ s: String, _ text: String, _ kind: MDLiveKind, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(runs(s).contains { $0.0 == text && $0.1 == kind }, "\(text) / \(kind) yok: \(runs(s))", file: file, line: line)
    }

    func testHeadingsHideMarkerOnly() {
        has("## Düzen", "## ", .marker)
        has("## Düzen", "Düzen", .heading(2))
        has("# Ağaç", "Ağaç", .heading(1))
        XCTAssertTrue(runs("#etiket").isEmpty)              // boşluksuz # başlık değil
    }

    func testInlineBoldItalicCode() {
        has("bir **kalın** ve *eğik* ile `kod`", "kalın", .bold)
        has("bir **kalın** ve *eğik* ile `kod`", "eğik", .italic)
        has("bir **kalın** ve *eğik* ile `kod`", "kod", .code)
        XCTAssertEqual(runs("bir **kalın**").filter { $0.1 == .marker }.map(\.0), ["**", "**"])
        // Kod içinde biçim aranmaz
        XCTAssertFalse(runs("`**değil**`").contains { $0.1 == .bold })
        // Kalının yıldızları italik sanılmaz
        XCTAssertFalse(runs("**a**").contains { $0.1 == .italic })
    }

    func testWikiLinks() {
        has("Bkz. [[Ulysses]].", "Ulysses", .link(target: "Ulysses", wiki: true))
        XCTAssertEqual(runs("[[Ulysses]]").filter { $0.1 == .marker }.map(\.0), ["[[", "]]"])
        has("[[Kişisel/Hedefler|hedeflerim]]", "hedeflerim", .link(target: "Kişisel/Hedefler", wiki: true))
        has("[[Kişisel/Hedefler|hedeflerim]]", "[[Kişisel/Hedefler|", .marker)
        has("[[Ders#Hafta 2]]", "#Hafta 2", .marker)
        has("[site](https://ornek.com)", "site", .link(target: "https://ornek.com", wiki: false))
    }

    func testListsTasksQuote() {
        has("- madde", "-", .bullet)
        has("  * iç", "*", .bullet)
        has("12. adım", "12.", .ordered)
        has("- [ ] yapılacak", "- ", .marker)
        has("- [ ] yapılacak", "[ ]", .task(checked: false))
        has("- [x] bitti", "[x]", .task(checked: true))
        has("- [x] bitti", "bitti", .done)
        XCTAssertFalse(runs("- [ ] yapılacak").contains { $0.1 == .bullet })
        has("> alıntı **güçlü**", "alıntı **güçlü**", .quote)
        has("> alıntı **güçlü**", "> ", .marker)
        has("> alıntı **güçlü**", "güçlü", .bold)
    }

    func testFencedCodeIsOpaque() {
        let s = "```\n# değil\n**değil**\n```\nsonra **evet**"
        XCTAssertEqual(runs(s).filter { $0.1 == .codeBlock }.count, 4)
        XCTAssertFalse(runs(s).contains { $0.1 == .heading(1) })
        has(s, "evet", .bold)
    }

    func testUTF16RangesWithTurkishAndEmoji() {
        let s = "🗓️ Şöyle: **çğış**"
        let r = MarkdownLive.parse(s).first { $0.kind == .bold }!
        XCTAssertEqual((s as NSString).substring(with: r.range), "çğış")
    }

    func testLinesAndToggle() {
        XCTAssertEqual(MarkdownLive.lines("a\nbç\n").map(\.length), [1, 2, 0])
        XCTAssertEqual(MarkdownLive.lines("a\r\nb").map(\.length), [1, 1])
        let s = "- [ ] süt"
        let box = MarkdownLive.parse(s).first { if case .task = $0.kind { true } else { false } }!.range
        let t = MarkdownLive.toggle(s, box: box)!
        XCTAssertEqual((s as NSString).replacingCharacters(in: t.range, with: t.replacement), "- [x] süt")
    }
}
