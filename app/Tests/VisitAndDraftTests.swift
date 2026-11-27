import XCTest

/// H3: ziyaret noktaları sabit kimlikli, geçersiz ziyaret yazılmaz.
final class VisitPointsTests: XCTestCase {
    let arrival = Date(timeIntervalSince1970: 1_763_550_000)
    let departure = Date(timeIntervalSince1970: 1_763_560_000)

    func testArrivalKeepsSameIdAcrossArrivalAndDepartureNotifications() {
        // iOS önce yalnız varışı, sonra varış + ayrılışı bildirir.
        let first = VisitPoints.points(arrival: arrival, departure: nil, lat: 40.98620, lon: 29.02750, acc: 35)
        let second = VisitPoints.points(arrival: arrival, departure: departure, lat: 40.98620, lon: 29.02750, acc: 35)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(second.count, 2)
        XCTAssertEqual(first[0].id, second[0].id, "aynı varış aynı kimlik: sunucu tekilleştirir")
        XCTAssertEqual(second[0].source, .visitArrival)
        XCTAssertEqual(second[1].source, .visitDeparture)
        XCTAssertNotEqual(second[0].id, second[1].id)
    }

    func testMissedArrivalIsStillWrittenFromDepartureNotification() {
        // Varış bildirimi kaçmışsa ayrılış bildirimi varışı yine yazar (Gemini önerisinin hatası).
        let pts = VisitPoints.points(arrival: arrival, departure: departure, lat: 41, lon: 29, acc: 50)
        XCTAssertTrue(pts.contains { $0.source == .visitArrival })
    }

    func testIdsAreUUIDsTheServerAccepts() {
        let p = VisitPoints.points(arrival: arrival, departure: nil, lat: 41, lon: 29, acc: 10)[0]
        XCTAssertNotNil(UUID(uuidString: p.id), "sunucu norm_id UUID ister")
        XCTAssertEqual(p.id, p.id.lowercased())
    }

    func testDifferentVisitsGetDifferentIds() {
        let a = VisitPoints.points(arrival: arrival, departure: nil, lat: 41, lon: 29, acc: 10)[0]
        let b = VisitPoints.points(arrival: arrival.addingTimeInterval(1), departure: nil, lat: 41, lon: 29, acc: 10)[0]
        let c = VisitPoints.points(arrival: arrival, departure: nil, lat: 41.001, lon: 29, acc: 10)[0]
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertNotEqual(a.id, c.id)
    }

    func testInvalidVisitIsNotWritten() {
        XCTAssertTrue(VisitPoints.points(arrival: arrival, departure: nil, lat: 41, lon: 29, acc: -1).isEmpty,
                      "acc < 0 geçersiz; eskiden acc 0 diye gidiyordu")
        XCTAssertTrue(VisitPoints.points(arrival: arrival, departure: nil, lat: 200, lon: 29, acc: 10).isEmpty)
        XCTAssertTrue(VisitPoints.points(arrival: arrival, departure: nil, lat: .nan, lon: 29, acc: 10).isEmpty)
    }
}

/// H1: günlük taslağı diskte durur, açılışta okunur, kabulde silinir.
final class DraftStoreTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("defter-d-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testDraftSurvivesRestartAndIsRemovedAfterAccept() {
        let a = DraftStore(directory: dir)
        a.save(DocDraft(day: "2026-11-19", text: "Kafede yazdım", baseVersion: 3, savedAt: Date()))
        // Uygulama kapanıp açıldı: yeni örnek aynı klasörü okur.
        let b = DraftStore(directory: dir)
        let d = b.load("2026-11-19")
        XCTAssertEqual(d?.text, "Kafede yazdım")
        XCTAssertEqual(d?.baseVersion, 3)
        XCTAssertEqual(b.all().map(\.day), ["2026-11-19"])
        b.remove("2026-11-19")
        XCTAssertNil(b.load("2026-11-19"))
        XCTAssertTrue(b.all().isEmpty)
    }

    func testLatestTextWins() {
        let s = DraftStore(directory: dir)
        s.save(DocDraft(day: "2026-11-18", text: "ilk", baseVersion: nil, savedAt: Date()))
        s.save(DocDraft(day: "2026-11-18", text: "ilk ve son", baseVersion: nil, savedAt: Date()))
        XCTAssertEqual(s.load("2026-11-18")?.text, "ilk ve son")
        XCTAssertEqual(s.all().count, 1)
    }
}
