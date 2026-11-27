import XCTest

/// Mac takvim görünümlerinin saf mantığı: hafta/ay ızgarası, dönem kaydırma, şerit dizilişi.
final class MacCalendarTests: XCTestCase {
    func testWeekStartsOnMonday() {
        // 20 Kasım 2026 Cuma.
        let w = MacCalendar.weekKeys(containing: "2026-11-20")
        XCTAssertEqual(w.first, "2026-11-16")
        XCTAssertEqual(w.last, "2026-11-22")
        XCTAssertEqual(w.count, 7)
        // Pazar, kendi haftasının son günü.
        XCTAssertEqual(MacCalendar.weekKeys(containing: "2026-11-22").first, "2026-11-16")
        XCTAssertEqual(MacCalendar.weekKeys(containing: "2026-11-20").map(MacCalendar.shortWeekday),
                       ["Pzt", "Sal", "Çar", "Per", "Cum", "Cmt", "Paz"])
    }

    func testMonthGridFillsWholeWeeks() {
        let g = MacCalendar.monthGrid("2026-11-20")
        XCTAssertEqual(g.count % 7, 0)
        // 1 Kasım 2026 Pazar: önünde altı boş hücre.
        XCTAssertEqual(g.prefix(6).compactMap { $0 }.count, 0)
        XCTAssertEqual(g[6], "2026-11-01")
        XCTAssertEqual(g.compactMap { $0 }.count, 30)
        XCTAssertEqual(g.compactMap { $0 }.last, "2026-11-30")
    }

    func testMonthGrid6AlwaysSixWeeks() {
        // Kasım 2026 Pazar başlar: 26 Ekim'den 6 Aralık'a, 42 gün.
        let nov = MacCalendar.monthGrid6("2026-11-20")
        XCTAssertEqual(nov.count, 42)
        XCTAssertEqual(nov.first, "2026-10-26")
        XCTAssertEqual(nov[6], "2026-11-01")
        XCTAssertEqual(nov.last, "2026-12-06")
        // Şubat 2027 Pazartesi başlar ve dört haftadır; yine 6 satır, sonu Mart'tan.
        let feb = MacCalendar.monthGrid6("2027-02-01")
        XCTAssertEqual(feb.count, 42)
        XCTAssertEqual(feb.first, "2027-02-01")
        XCTAssertEqual(feb.last, "2027-03-14")
    }

    func testShiftByMode() {
        XCTAssertEqual(MacCalendar.shift("2026-11-20", mode: .day, by: -1), "2026-11-19")
        XCTAssertEqual(MacCalendar.shift("2026-11-20", mode: .week, by: -1), "2026-11-13")
        XCTAssertEqual(MacCalendar.shift("2026-03-31", mode: .month, by: -1), "2026-02-28")
        XCTAssertEqual(MacCalendar.shift("2024-02-29", mode: .year, by: 1), "2025-02-28")
        XCTAssertEqual(MacCalendar.shift("2026-11-20", mode: .year, by: -1), "2025-11-20")
        XCTAssertEqual(MacCalendar.clampToToday("2026-12-20", today: "2026-11-20"), "2026-11-20")
    }

    func testForwardStopsAtToday() {
        XCTAssertFalse(MacCalendar.canGoForward("2026-11-20", mode: .day, today: "2026-11-20"))
        XCTAssertTrue(MacCalendar.canGoForward("2026-11-19", mode: .day, today: "2026-11-20"))
        XCTAssertFalse(MacCalendar.canGoForward("2026-11-17", mode: .week, today: "2026-11-20"))
        XCTAssertTrue(MacCalendar.canGoForward("2026-11-10", mode: .week, today: "2026-11-20"))
        XCTAssertTrue(MacCalendar.canGoForward("2026-10-31", mode: .month, today: "2026-11-20"))
        XCTAssertFalse(MacCalendar.canGoForward("2026-11-01", mode: .year, today: "2026-11-20"))
    }

    func testTitles() {
        XCTAssertEqual(MacCalendar.title("2026-11-20", mode: .week, today: "2026-11-20").0, "16 – 22 Kasım")
        XCTAssertEqual(MacCalendar.title("2026-11-20", mode: .week, today: "2026-11-20").1, "Bu hafta")
        XCTAssertEqual(MacCalendar.title("2026-12-02", mode: .week, today: "2026-12-10").0, "30 Kasım – 6 Aralık")
        XCTAssertEqual(MacCalendar.title("2026-11-20", mode: .year, today: "2026-11-20").0, "2026")
        XCTAssertEqual(MacCalendar.yearMonths("2026-11-20").count, 12)
    }

    func testMinutesFromDayStart() {
        // 20 Kasım 08:00 İstanbul = gün başından (05:00) 180 dakika.
        var c = DateComponents(); c.year = 2026; c.month = 11; c.day = 20; c.hour = 8
        var cal = Calendar(identifier: .gregorian); cal.timeZone = DayLogic.timeZone
        XCTAssertEqual(MacCalendar.minutes(cal.date(from: c)!, day: "2026-11-20"), 180, accuracy: 0.01)
    }

    func testOverlappingBlocksShareWidth() {
        let s = MacGridLayout.lanes([
            .init(id: "a", start: 60, end: 120),
            .init(id: "b", start: 90, end: 150),
            .init(id: "c", start: 130, end: 160),   // a bitti: a'nın şeridine girer
            .init(id: "d", start: 300, end: 330),   // ayrı küme: tek şerit
        ])
        XCTAssertEqual(s["a"], .init(lane: 0, lanes: 2))
        XCTAssertEqual(s["b"], .init(lane: 1, lanes: 2))
        XCTAssertEqual(s["c"], .init(lane: 0, lanes: 2))
        XCTAssertEqual(s["d"], .init(lane: 0, lanes: 1))
        XCTAssertEqual(MacGridLayout.visualEnd(start: 10, end: 10, minMinutes: 25), 35)
    }
}

final class MacWeekScrollTests: XCTestCase {
    func testDaysFromAnyStart() {
        XCTAssertEqual(MacCalendar.days(from: "2026-11-19", count: 7).first, "2026-11-19")
        XCTAssertEqual(MacCalendar.days(from: "2026-11-19", count: 7).last, "2026-11-25")
        XCTAssertEqual(MacCalendar.daysBetween("2026-11-16", "2026-11-20"), 4)
        XCTAssertEqual(MacCalendar.daysBetween("2026-11-20", "2026-11-16"), -4)
        XCTAssertEqual(MacCalendar.daysBetween("2026-10-30", "2026-11-02"), 3)
    }

    func testWeekTitleFollowsVisibleDays() {
        let t = MacCalendar.weekTitle(MacCalendar.days(from: "2026-11-12", count: 7), today: "2026-11-20")
        XCTAssertEqual(t.0, "12 – 18 Kasım")
        XCTAssertEqual(MacCalendar.latestWeekStart(today: "2026-11-20"), "2026-11-16")
    }
}
