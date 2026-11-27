import XCTest

/// Mac arayüzünün saf mantığı: sütun kırılımları, günlük süzgeci, tablo sıralaması.
final class MacLogicTests: XCTestCase {
    func testDayColumnsFollowWidth() {
        // 1440'lık pencerede ana sütun + çizelge; İkarus bölmesi açıkken de öyle.
        XCTAssertEqual(MacLayout.dayColumns(MacLayout.defaultWindow.width - MacLayout.sidebarWidth), 2)
        XCTAssertEqual(MacLayout.dayColumns(MacLayout.defaultWindow.width - MacLayout.sidebarWidth - MacLayout.askWidth), 2)
        // En küçük pencerede iki sütun; bölme de açıksa tek sütun.
        XCTAssertEqual(MacLayout.dayColumns(MacLayout.minWindow.width - MacLayout.sidebarWidth), 2)
        XCTAssertEqual(MacLayout.dayColumns(MacLayout.minWindow.width - MacLayout.sidebarWidth - MacLayout.askWidth), 1)
    }

    let days = [
        JournalDay(day: "2026-11-20", ozet: "Sahilde yürüyüş", kisiler: ["Ali", "Çağla"], yerler: ["Moda"], etiketler: ["spor"]),
        JournalDay(day: "2026-11-19", ozet: "Okulda sınav", kisiler: ["Ali"], yerler: ["Okul"], etiketler: ["okul"]),
        JournalDay(day: "2026-11-18", ozet: "Evde ıspanak yemeği", kisiler: ["Çağla", "Çağla"], yerler: ["Ev"], etiketler: []),
    ]

    func testFacetsCountDaysNotMentions() {
        let f = JournalFacets.build(days)
        // Aynı günde iki kez geçen kişi bir sayılır; eşitlikte Türkçe sıra (Ali, Çağla).
        XCTAssertEqual(f.kisiler, [.init(name: "Ali", count: 2), .init(name: "Çağla", count: 2)])
        XCTAssertEqual(f.yerler.map(\.name), ["Ev", "Moda", "Okul"])
        XCTAssertEqual(JournalFacets.build(days, limit: 1).yerler.count, 1)
    }

    func testFilterCombinesTextAndFacets() {
        var f = JournalFilter()
        XCTAssertTrue(f.isEmpty)
        XCTAssertEqual(f.apply(days).count, 3)
        f.kisiler = ["Ali"]
        XCTAssertEqual(f.apply(days).map(\.day), ["2026-11-20", "2026-11-19"])
        f.yerler = ["Okul"]
        XCTAssertEqual(f.apply(days).map(\.day), ["2026-11-19"])
        f = JournalFilter()
        f.text = "ISPANAK"   // Türkçe katlama: I → ı
        XCTAssertEqual(f.apply(days).map(\.day), ["2026-11-18"])
        f.text = "19 kasım"
        XCTAssertEqual(f.apply(days).map(\.day), ["2026-11-19"])
    }

    func testTableSortNumbersTextAndBlanks() {
        let items = [
            NoteItem(ref: "f:1", title: "Çöl", fields: NoteFields(["Yıl": "1984", "Puan": "7,5"])),
            NoteItem(ref: "f:2", title: "Ayna", fields: NoteFields(["Yıl": "1975", "Puan": "10"])),
            NoteItem(ref: "f:3", title: "Zebra", fields: NoteFields(["Yıl": "2001"])),
        ]
        XCTAssertEqual(MacTableSort.sorted(items, column: "Film", isTitle: true, ascending: true).map(\.title), ["Ayna", "Çöl", "Zebra"])
        XCTAssertEqual(MacTableSort.sorted(items, column: "Yıl", isTitle: false, ascending: false).map(\.title), ["Zebra", "Çöl", "Ayna"])
        // "10" sayı olarak 7,5'ten büyük; puanı olmayan her iki yönde sonda.
        XCTAssertEqual(MacTableSort.sorted(items, column: "Puan", isTitle: false, ascending: false).map(\.title), ["Ayna", "Çöl", "Zebra"])
        XCTAssertEqual(MacTableSort.sorted(items, column: "Puan", isTitle: false, ascending: true).map(\.title), ["Çöl", "Ayna", "Zebra"])
    }
}

final class MacHistoryTests: XCTestCase {
    func testBackReturnsPreviousPlaces() {
        var h = MacHistory()
        let day = MacPlace(section: "day", day: "2026-11-20")
        let journal = MacPlace(section: "journal")
        let books = MacPlace(section: "notes", collection: "kitaplar")
        h.moved(from: day, to: journal)
        h.moved(from: journal, to: books)
        XCTAssertEqual(h.pop(current: books), journal)
        XCTAssertEqual(h.pop(current: journal), day)
        XCTAssertNil(h.pop(current: day))
        XCTAssertFalse(h.canGoBack)
    }

    func testOpeningNoteInSameCollectionIsNotAStep() {
        var h = MacHistory()
        let journal = MacPlace(section: "journal")
        let ders = MacPlace(section: "notes", collection: "ders")
        let note = MacPlace(section: "notes", collection: "ders", noteRef: "a")
        let other = MacPlace(section: "notes", collection: "ders", noteRef: "b")
        h.moved(from: journal, to: ders)
        h.moved(from: ders, to: note)          // ilk not kendiliğinden açıldı
        h.moved(from: note, to: other)         // başka nota geçmek adımdır
        XCTAssertEqual(h.pop(current: other), note)
        XCTAssertEqual(h.pop(current: note), journal)
    }

    func testHistoryIsCapped() {
        var h = MacHistory()
        for i in 0..<80 { h.moved(from: MacPlace(section: "day", day: "\(i)"), to: MacPlace(section: "day", day: "\(i + 1)")) }
        XCTAssertEqual(h.back.count, MacHistory.limit)
    }
}
