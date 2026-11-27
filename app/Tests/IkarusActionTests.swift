import XCTest

/// İkarus eylemleri (v1.8), kendiliğinden öneri ve komut paleti: saf mantık.
final class IkarusActionTests: XCTestCase {
    let ist = TimeZone(identifier: "Europe/Istanbul")!

    func date(_ s: String) -> Date { IkarusAction.parseDate(s)! }

    func comps(_ d: Date) -> (Int, Int, Int, Int, Int) {
        var c = Calendar(identifier: .gregorian); c.timeZone = ist
        let x = c.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        return (x.year!, x.month!, x.day!, x.hour!, x.minute!)
    }

    // MARK: Eylem bloğu ve cevap

    func testBlockExtractedFromAnswer() {
        let ans = "Ekleyeyim mi?\n```ikarus-eylem\n[{\"kind\":\"reminder\",\"title\":\"İlaç al\",\"due\":\"2026-11-21T10:00\"}]\n```"
        let r = IkarusActionBlock.extract(ans)
        XCTAssertEqual(r.text, "Ekleyeyim mi?")
        XCTAssertEqual(r.actions.count, 1)
        XCTAssertEqual(r.actions[0].kind, .reminder)
        XCTAssertEqual(r.actions[0].title, "İlaç al")
        let c = comps(r.actions[0].due!)
        XCTAssertEqual(c.3, 10); XCTAssertEqual(c.2, 21)
    }

    func testBrokenBlockLeavesTextIntact() {
        let ans = "Cevap\n```ikarus-eylem\n{bozuk\n```"
        XCTAssertEqual(IkarusActionBlock.extract(ans).text, ans)
        XCTAssertTrue(IkarusActionBlock.extract(ans).actions.isEmpty)
        XCTAssertEqual(IkarusActionBlock.extract("düz").text, "düz")
    }

    func testResponseSkipsBadActionButKeepsAnswer() throws {
        let json = """
        {"answer":"Tamam","sources":[],"engine":"claude","model":"opus",
         "actions":[{"kind":"uçur","title":"x"},{"kind":"collection_add","collection":"kitaplar","title":"Tutunamayanlar","fields":{"Durum":"Planlandı"}},"bozuk"]}
        """
        let r = try JSONDecoder().decode(AskResponse.self, from: Data(json.utf8))
        XCTAssertEqual(r.answer, "Tamam")
        XCTAssertEqual(r.actions?.map(\.kind), [.collectionAdd])
        XCTAssertEqual(r.actions?.first?.fields?["Durum"], "Planlandı")
        // Eski sunucu: alan yok.
        let old = try JSONDecoder().decode(AskResponse.self, from: Data(#"{"answer":"a","sources":[]}"#.utf8))
        XCTAssertNil(old.actions)
    }

    func testCompletenessAndEventEnd() {
        XCTAssertFalse(IkarusAction(kind: .event, title: "Toplantı").isComplete)
        let start = date("2026-11-21T10:00")
        let e = IkarusAction(kind: .event, title: "Toplantı", start: start, end: start.addingTimeInterval(-60))
        XCTAssertTrue(e.isComplete)
        XCTAssertEqual(e.effectiveEnd, start.addingTimeInterval(3600))     // geçersiz bitiş → bir saat
        XCTAssertFalse(IkarusAction(kind: .journalAppend, title: "", day: "2026-11-20", body: "  ").isComplete)
        XCTAssertFalse(IkarusAction(kind: .collectionAdd, title: "X").isComplete)
    }

    func testEncodeRoundTrip() throws {
        let a = IkarusAction(kind: .reminder, title: "Su iç", due: date("2026-11-21T09:30"))
        let back = try JSONDecoder().decode(IkarusAction.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(back.title, "Su iç")
        XCTAssertEqual(back.due, a.due)
    }

    // MARK: Kendiliğinden öneri

    func testNudgeTiming() {
        XCTAssertEqual(IkarusNudge.due(hour: 8, docEmpty: false, dismissed: []), .morning)
        XCTAssertNil(IkarusNudge.due(hour: 8, docEmpty: false, dismissed: [.morning]))
        XCTAssertNil(IkarusNudge.due(hour: 14, docEmpty: true, dismissed: []))
        XCTAssertEqual(IkarusNudge.due(hour: 21, docEmpty: true, dismissed: []), .evening)
        XCTAssertEqual(IkarusNudge.due(hour: 1, docEmpty: true, dismissed: []), .evening)   // gece yarısı sonrası önceki günün akşamı
        XCTAssertNil(IkarusNudge.due(hour: 21, docEmpty: false, dismissed: []))            // günlük yazılmış
        XCTAssertNil(IkarusNudge.due(hour: 21, docEmpty: true, dismissed: [.evening]))
    }

    // MARK: Komut paleti

    /// Cuma 20 Kasım 2026, 21:05 İstanbul.
    var now: Date { date("2026-11-20T21:05") }
    let writable = [("kitaplar", "Kitaplar"), ("filmler", "Filmler"), ("siirler", "Şiir Defteri")]

    func testWhenParsesTurkishDayAndTime() {
        let a = PaletteParser.when("yarın 10'da ilaç al", now: now)
        XCTAssertEqual(a.rest, "ilaç al")
        XCTAssertTrue(comps(a.date!) == (2026, 11, 21, 10, 0))

        let b = PaletteParser.when("saat 9:30 Ali'yi ara", now: now)               // saat geçti → yarın
        XCTAssertEqual(b.rest, "Ali'yi ara")
        XCTAssertTrue(comps(b.date!) == (2026, 11, 21, 9, 30))

        let c = PaletteParser.when("pazartesi rapor teslim", now: now)             // gün var saat yok → 09:00
        XCTAssertEqual(c.rest, "rapor teslim")
        XCTAssertTrue(comps(c.date!) == (2026, 11, 23, 9, 0))

        let d = PaletteParser.when("3 kitap oku", now: now)                        // düz sayı saat değil
        XCTAssertNil(d.date)
        XCTAssertEqual(d.rest, "3 kitap oku")

        let e = PaletteParser.when("bugün 23:15 çöpü çıkar", now: now)
        XCTAssertTrue(comps(e.date!) == (2026, 11, 20, 23, 15))
    }

    func testIntentDetection() {
        XCTAssertEqual(PaletteParser.intent("yarın 10'da ilaç al hatırlat", collections: writable)?.0, .reminder)
        XCTAssertEqual(PaletteParser.intent("Hatırlat: su iç", collections: writable)?.1, "su iç")
        XCTAssertEqual(PaletteParser.intent("takvime ekle cuma 14:00 diş", collections: writable)?.0, .event)
        XCTAssertEqual(PaletteParser.intent("takvime ekle cuma 14:00 diş", collections: writable)?.1, "cuma 14:00 diş")
        XCTAssertEqual(PaletteParser.intent("günlüğe yaz bugün çok yoruldum", collections: writable)?.0, .journal)
        let k = PaletteParser.intent("Kitaplar'a ekle Tutunamayanlar", collections: writable)
        XCTAssertEqual(k?.0, .collection("kitaplar")); XCTAssertEqual(k?.1, "Tutunamayanlar")
        XCTAssertEqual(PaletteParser.intent("Dune filmlere ekle", collections: writable)?.0, .collection("filmler"))
        XCTAssertNil(PaletteParser.intent("Kitaplar", collections: writable))
    }

    func testCommandsOrder() {
        let cols = [("kitaplar", "Kitaplar"), ("filmler", "Filmler")]
        // Boş: yalnız gezinme.
        let empty = PaletteParser.commands(query: "", now: now, today: "2026-11-20", collections: cols, writable: writable)
        XCTAssertTrue(empty.allSatisfy { $0.kind == .go })
        // Yer adı: önce git, sonra sor, sonra yap.
        let go = PaletteParser.commands(query: "kitap", now: now, today: "2026-11-20", collections: cols, writable: writable)
        XCTAssertEqual(go.first?.target, .collection("kitaplar"))
        XCTAssertTrue(go.contains { $0.kind == .ask })
        // Soru: önce sor.
        let q = PaletteParser.commands(query: "geçen hafta ne okudum", now: now, today: "2026-11-20", collections: cols, writable: writable)
        XCTAssertEqual(q.first?.kind, .ask)
        // Açık istek: önce o kart, genel "yap" listesi tekrar etmez.
        let r = PaletteParser.commands(query: "yarın 10'da ilaç al hatırlat", now: now, today: "2026-11-20", collections: cols, writable: writable)
        guard case .action(let a)? = r.first?.target else { return XCTFail("ilk komut eylem değil") }
        XCTAssertEqual(a.kind, .reminder); XCTAssertEqual(a.title, "ilaç al")
        XCTAssertEqual(r.filter { $0.kind == .act }.count, 1)
        // Günlüğe ek bugünün gününe gider.
        let j = PaletteParser.commands(query: "günlüğe yaz harika bir gündü", now: now, today: "2026-11-20", collections: cols, writable: writable)
        guard case .action(let ja)? = j.first?.target else { return XCTFail() }
        XCTAssertEqual(ja.day, "2026-11-20"); XCTAssertEqual(ja.body, "harika bir gündü")
    }

    func testQuestionDetection() {
        XCTAssertTrue(PaletteParser.looksLikeQuestion("Ali'yle en son ne zaman görüştüm"))
        XCTAssertTrue(PaletteParser.looksLikeQuestion("dün mutlu muydum"))
        XCTAssertFalse(PaletteParser.looksLikeQuestion("mutlu bir gün"))
        XCTAssertFalse(PaletteParser.looksLikeQuestion("Kitaplar"))
    }

    /// 26 Kas: saatsiz istek tüm gün etkinliği; tarih yalnız gün olarak gelir.
    func testAllDayEventDecodes() throws {
        let j = #"{"kind":"event","title":"Konser","start":"2026-12-21","all_day":true}"#
        let a = try JSONDecoder().decode(IkarusAction.self, from: Data(j.utf8))
        XCTAssertEqual(a.allDay, true)
        XCTAssertTrue(a.isComplete)
        XCTAssertEqual(comps(a.start!).0, 2026); XCTAssertEqual(comps(a.start!).2, 21)
        XCTAssertEqual(a.effectiveEnd, Calendar.current.startOfDay(for: a.start!))
        let again = try JSONDecoder().decode(IkarusAction.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(again.allDay, true)
    }
}
