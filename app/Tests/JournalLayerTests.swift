import XCTest

/// v1.8 Günlük katmanı: özet sayılar, yazma önerileri, fotoğraf modeli.
final class JournalLayerTests: XCTestCase {
    func testWordsCountsTurkishWithApostrophes() {
        XCTAssertEqual(InsightsLogic.words("Moda'da kahve içtik, **güzeldi**.\n- Ali ile"), 6)
        XCTAssertEqual(InsightsLogic.words(""), 0)
        XCTAssertEqual(InsightsLogic.words("2026'da 3 gün"), 3)
    }

    func testStreakCountsFromYesterdayUntilTodayWritten() {
        let days: Set<String> = ["2026-11-17", "2026-11-18", "2026-11-19", "2026-11-01", "2026-11-02"]
        XCTAssertTrue(InsightsLogic.streaks(days, today: "2026-11-20") == (3, 3))
        XCTAssertTrue(InsightsLogic.streaks(days.union(["2026-11-20"]), today: "2026-11-20") == (4, 4))
        XCTAssertTrue(InsightsLogic.streaks(days, today: "2026-11-22") == (0, 3))
        XCTAssertTrue(InsightsLogic.streaks([], today: "2026-11-20") == (0, 0))
        // Ay sonu geçişi.
        XCTAssertTrue(InsightsLogic.streaks(["2026-10-31", "2026-11-01"], today: "2026-11-01") == (2, 2))
    }

    func day(_ json: String) throws -> Day {
        try DefterJSON.decoder.decode(Day.self, from: Data(json.utf8))
    }

    static let full = """
    {"day":"2026-11-20","entries":[
      {"id":"e1","day":"2026-11-20","created_at":"2026-11-20T08:22:00+03:00","kind":"voice","status":"done"},
      {"id":"e2","day":"2026-11-20","created_at":"2026-11-20T19:38:00+03:00","kind":"voice","status":"done"}],
     "timeline":[
      {"type":"stay","id":"s1","start":"2026-11-20T05:00:00+03:00","end":"2026-11-20T08:12:00+03:00","place":{"id":"p1","name":"Ev","lat":41,"lon":29},"entry_ids":[]},
      {"type":"move","id":"m1","start":"2026-11-20T08:12:00+03:00","end":"2026-11-20T08:31:00+03:00","mode":"walking","distance_m":1400,"path":[],"entry_ids":[]},
      {"type":"stay","id":"s2","start":"2026-11-20T10:46:00+03:00","end":"2026-11-20T18:32:00+03:00","place":{"id":"p2","name":"Ofis","lat":41,"lon":29},"entry_ids":[]},
      {"type":"stay","id":"s3","start":"2026-11-20T19:26:00+03:00","end":"2026-11-20T20:08:00+03:00","place":{"id":"p3","name":"Moda Sahili","lat":41,"lon":29},"entry_ids":[]}],
     "grid":[],"fields":{"ozet":null,"kisiler":["Ali"],"yerler":[],"etiketler":[]},
     "photos":[{"id":"f1","day":"2026-11-20","entry_id":"e2","media_type":"image/jpeg","width":2560,"height":1920,"taken_at":null,"created_at":"2026-11-20T20:00:00+03:00"}]}
    """

    func testPromptsComeFromTheDaysMomentsFirst() throws {
        let d = try day(Self.full)
        let p = WritingPrompts.build(day: d, today: "2026-11-20", limit: 10)
        XCTAssertEqual(p.first?.kind, .stay)
        XCTAssertEqual(p.first?.text, "Bugünün en uzun durağı Ofis oldu (7 sa 46 dk). Orada nasıl geçti?")
        XCTAssertTrue(p.contains { $0.kind == .lastStay && $0.text.contains("Moda Sahili") })
        XCTAssertTrue(p.contains { $0.kind == .person && $0.text == "Ali ile neler konuştunuz?" })
        XCTAssertTrue(p.contains { $0.kind == .walk && $0.text.contains("1,4 km") })
        XCTAssertTrue(p.contains { $0.kind == .entries && $0.text.contains("2 sesli kayıt") })
        XCTAssertTrue(p.contains { $0.kind == .photos })
        // Ev hiçbir zaman "en uzun durak" olmaz (05:00–08:12 Ofis'ten kısa olsa da kural bu).
        XCTAssertFalse(p.contains { $0.text.contains("durağı Ev") })
        XCTAssertEqual(WritingPrompts.build(day: d, today: "2026-11-20").count, 3)
    }

    func testPastDayAndEmptyDayFallBackToReflection() throws {
        let past = WritingPrompts.build(day: try day(Self.full), today: "2026-11-25")
        XCTAssertTrue(past[0].text.hasPrefix("O günün en uzun durağı"))
        let empty = try day(#"{"day":"2026-11-20"}"#)
        let p = WritingPrompts.build(day: empty, today: "2026-11-20")
        XCTAssertEqual(p.count, 3)
        XCTAssertTrue(p.allSatisfy { $0.kind == .reflect })
        XCTAssertEqual(Set(p.map(\.text)).count, 3)                      // tekrar yok
        XCTAssertEqual(p, WritingPrompts.build(day: empty, today: "2026-11-20"))   // aynı gün aynı sıra
    }

    func testInsertionQuotesThePromptOnce() {
        let p = WritingPrompt(kind: .reflect, text: "Bugün seni ne şaşırttı?", symbol: "sparkles")
        XCTAssertEqual(WritingPrompts.insertion(p, into: ""), "> Bugün seni ne şaşırttı?\n\n")
        XCTAssertEqual(WritingPrompts.insertion(p, into: "Sabah"), "Sabah\n\n> Bugün seni ne şaşırttı?\n\n")
        XCTAssertEqual(WritingPrompts.insertion(p, into: "Sabah\n"), "Sabah\n\n> Bugün seni ne şaşırttı?\n\n")
    }

    func testDayPhotosDecodeAndOldServerHasNone() throws {
        let d = try day(Self.full)
        XCTAssertEqual(d.photos.first?.entryId, "e2")
        XCTAssertEqual(d.photos.first?.aspect ?? 0, 4.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(try day(#"{"day":"2026-11-20"}"#).photos, [])
    }

    func testInsightsAndPhotoMetaCoding() throws {
        let i = try DefterJSON.decoder.decode(JournalInsights.self, from: Data("""
        {"days_written":1204,"days_this_year":290,"streak_current":3,"streak_longest":41,"words":512000,
         "places":652,"entries":88,"photos":4,"first_day":"2015-02-01","today_written":false}
        """.utf8))
        XCTAssertEqual(i.streakLongest, 41)
        XCTAssertFalse(i.todayWritten)
        let meta = PhotoMeta(id: "abc-12345", day: "2026-11-20", entryId: "e2", width: 10, height: 20)
        let json = String(decoding: try DefterJSON.encoder.encode(meta), as: UTF8.self)
        XCTAssertEqual(json, #"{"day":"2026-11-20","entry_id":"e2","height":20,"id":"abc-12345","width":10}"#)
    }

    func testDemoAPIPhotosAndInsights() async throws {
        let api = try DemoAPI(today: "2026-11-20")
        let p = try await api.uploadPhoto(meta: PhotoMeta(id: "demo-x-1", day: "2026-11-20"), data: Data([1, 2, 3]))
        let before = try await api.day("2026-11-20").photos.map(\.id)
        XCTAssertEqual(before, [p.id])
        try await api.deletePhoto(id: p.id)
        let afterDelete = try await api.day("2026-11-20").photos
        XCTAssertEqual(afterDelete, [])
        try await api.restorePhoto(id: p.id)
        let data = try await api.photoData(id: p.id)
        XCTAssertEqual(data, Data([1, 2, 3]))
        let i = try await api.insights()
        XCTAssertEqual(i.photos, 1)
        XCTAssertGreaterThan(i.daysWritten, 0)
    }
}
