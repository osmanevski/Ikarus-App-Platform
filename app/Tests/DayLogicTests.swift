import XCTest

final class DayLogicTests: XCTestCase {
    func d(_ s: String) -> Date { DefterJSON.parseDate(s)! }

    func testBeforeFiveBelongsToPreviousDay() {
        XCTAssertEqual(DayLogic.dayKey(for: d("2026-11-20T04:59:59+03:00")), "2026-11-19")
        XCTAssertEqual(DayLogic.dayKey(for: d("2026-11-20T00:00:00+03:00")), "2026-11-19")
    }

    func testFiveStartsNewDay() {
        XCTAssertEqual(DayLogic.dayKey(for: d("2026-11-20T05:00:00+03:00")), "2026-11-20")
        XCTAssertEqual(DayLogic.dayKey(for: d("2026-11-19T23:59:00+03:00")), "2026-11-19")
    }

    func testOtherTimeZonesAreConvertedToIstanbul() {
        // 01:30Z = 04:30 İstanbul → önceki gün; 02:00Z = 05:00 → yeni gün.
        XCTAssertEqual(DayLogic.dayKey(for: d("2026-11-20T01:30:00Z")), "2026-11-19")
        XCTAssertEqual(DayLogic.dayKey(for: d("2026-11-20T02:00:00Z")), "2026-11-20")
        XCTAssertEqual(DayLogic.dayKey(for: d("2026-11-20T03:30:00+01:00")), "2026-11-20")
    }

    func testStartEndAndContains() {
        XCTAssertEqual(DayLogic.start(of: "2026-11-19"), d("2026-11-19T05:00:00+03:00"))
        XCTAssertEqual(DayLogic.end(of: "2026-11-19"), d("2026-11-20T05:00:00+03:00"))
        XCTAssertTrue(DayLogic.contains(d("2026-11-20T03:00:00+03:00"), day: "2026-11-19"))
        XCTAssertFalse(DayLogic.contains(d("2026-11-19T04:00:00+03:00"), day: "2026-11-19"))
    }

    func testGridHas48HalfHourSlotsFromFive() {
        let slots = DayLogic.slotStarts(for: "2026-11-19")
        XCTAssertEqual(slots.count, 48)
        XCTAssertEqual(slots.first, d("2026-11-19T05:00:00+03:00"))
        XCTAssertEqual(slots.last, d("2026-11-20T04:30:00+03:00"))
        XCTAssertEqual(DayLogic.slotIndex(of: d("2026-11-19T05:29:00+03:00"), day: "2026-11-19"), 0)
        XCTAssertEqual(DayLogic.slotIndex(of: d("2026-11-19T14:05:00+03:00"), day: "2026-11-19"), 18)
        XCTAssertEqual(DayLogic.slotIndex(of: d("2026-11-20T04:59:00+03:00"), day: "2026-11-19"), 47)
        XCTAssertNil(DayLogic.slotIndex(of: d("2026-11-20T05:00:00+03:00"), day: "2026-11-19"))
    }

    func testShiftAcrossMonthAndYear() {
        XCTAssertEqual(DayLogic.shift("2026-11-30", by: 1), "2026-12-01")
        XCTAssertEqual(DayLogic.shift("2027-01-01", by: -1), "2026-12-31")
    }

    func testFormatting() {
        XCTAssertEqual(DefterFormat.duration(45), "45 sn")
        XCTAssertEqual(DefterFormat.duration(14 * 60), "14 dk")
        XCTAssertEqual(DefterFormat.duration(2 * 3600 + 8 * 60), "2 sa 8 dk")
        XCTAssertEqual(DefterFormat.timer(42.5), "0:42")
        XCTAssertEqual(DefterFormat.distance(1430), "1,4 km")
        XCTAssertEqual(DefterFormat.distance(446), "450 m")
        XCTAssertEqual(DefterFormat.dayTitle("2026-11-19"), "19 Kasım")
        XCTAssertEqual(DefterFormat.clock(d("2026-11-19T11:05:00Z")), "14:05")
    }
}

final class MotionSegmentsTests: XCTestCase {
    func d(_ s: String) -> Date { DefterJSON.parseDate(s)! }

    func testConsecutiveSameTypesMergeAndLastRunsUntilNow() {
        let s = [
            MotionSegments.Sample(start: d("2026-11-19T08:00:00+03:00"), type: .stationary, confidence: .high),
            MotionSegments.Sample(start: d("2026-11-19T08:12:00+03:00"), type: .walking, confidence: .medium),
            MotionSegments.Sample(start: d("2026-11-19T08:20:00+03:00"), type: .walking, confidence: .high),
            MotionSegments.Sample(start: d("2026-11-19T08:31:00+03:00"), type: .automotive, confidence: .low),
        ]
        let out = MotionSegments.build(s, until: d("2026-11-19T09:00:00+03:00"))
        XCTAssertEqual(out.map(\.type), [.stationary, .walking, .automotive])
        XCTAssertEqual(out[1].start, d("2026-11-19T08:12:00+03:00"))
        XCTAssertEqual(out[1].end, d("2026-11-19T08:31:00+03:00"))
        XCTAssertEqual(out[1].confidence, .high)
        XCTAssertEqual(out[2].end, d("2026-11-19T09:00:00+03:00"))
    }

    func testTypePriority() {
        XCTAssertEqual(MotionSegments.pickType(stationary: true, walking: false, running: false, cycling: false, automotive: true), .automotive)
        XCTAssertEqual(MotionSegments.pickType(stationary: false, walking: false, running: false, cycling: false, automotive: false), .unknown)
    }
}
