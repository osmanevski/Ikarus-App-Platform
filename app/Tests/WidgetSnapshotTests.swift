import XCTest

/// Telefon widget'ının gün özeti (25 Kas 2026).
final class WidgetSnapshotTests: XCTestCase {
    func day(_ timeline: String) throws -> Day {
        let json = """
        {"day":"2026-11-25","entries":[{"id":"e1","day":"2026-11-25","created_at":"2026-11-25T09:00:00+03:00","kind":"voice","status":"done"}],
         "timeline":[\(timeline)],"grid":[],"fields":{"ozet":null,"kisiler":[],"yerler":[],"etiketler":[],"filled_by":null,"filled_at":null}}
        """
        return try DefterJSON.decoder.decode(Day.self, from: Data(json.utf8))
    }

    static let stays = """
    {"type":"stay","id":"s1","start":"2026-11-25T05:00:00+03:00","end":"2026-11-25T08:10:00+03:00","place":{"id":"p1","name":"Ev","lat":41,"lon":29},"entry_ids":[]},
    {"type":"move","id":"m1","start":"2026-11-25T08:10:00+03:00","end":"2026-11-25T08:40:00+03:00","mode":"bus","distance_m":9200,"path":[],"entry_ids":[]},
    {"type":"stay","id":"s2","start":"2026-11-25T08:40:00+03:00","end":"2026-11-25T12:00:00+03:00","place":{"id":"p2","name":" ","lat":41.02,"lon":29.05},"entry_ids":[]}
    """

    func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    func testOpenStayIsNowAndUnnamedPlaceGetsLabel() throws {
        let s = WidgetSnapshot.make(try day(Self.stays), now: date("2026-11-25T12:20:00+03:00"))
        XCTAssertEqual(s.stops.map(\.place), ["Ev", "Adsız yer"])
        XCTAssertEqual(s.distanceM, 9200)
        XCTAssertEqual(s.entries, 1)
        XCTAssertEqual(s.now, .at(place: "Adsız yer", since: date("2026-11-25T08:40:00+03:00")))
    }

    func testOldStayIsNotNow() throws {
        let s = WidgetSnapshot.make(try day(Self.stays), now: date("2026-11-25T14:00:00+03:00"))
        XCTAssertEqual(s.now, .unknown)
    }

    func testMovingWhenLastItemIsMove() throws {
        let tl = Self.stays + """
        ,{"type":"move","id":"m2","start":"2026-11-25T12:00:00+03:00","end":null,"mode":"walking","distance_m":300,"path":[],"entry_ids":[]}
        """
        let s = WidgetSnapshot.make(try day(tl), now: date("2026-11-25T12:05:00+03:00"))
        XCTAssertEqual(s.now, .moving(mode: .walking, since: date("2026-11-25T12:00:00+03:00")))
        XCTAssertEqual(s.distanceM, 9500)
    }

    func testSpendingSumsOnlyTRY() throws {
        let json = """
        {"day":"2026-11-25","entries":[],"timeline":[],"grid":[],"fields":{"ozet":null,"kisiler":[],"yerler":[],"etiketler":[]},
         "harcamalar":[{"id":"h1","ad":"Kafe","tutar":120.5,"para":"TRY","kaynak":"akbank-posta"},
                       {"id":"h2","ad":"Market","tutar":379,"para":"TRY","kaynak":"ekstre"},
                       {"id":"h3","ad":"Steam","tutar":9.99,"para":"USD","kaynak":"ekstre"},
                       {"id":"h4","ad":"İade","tutar":-50,"para":"TRY","kaynak":"ekstre"}]}
        """
        let s = WidgetSnapshot.make(try DefterJSON.decoder.decode(Day.self, from: Data(json.utf8)),
                                    now: date("2026-11-25T12:00:00+03:00"))
        XCTAssertEqual(s.spendTRY, 499.5)
        XCTAssertEqual(s.spendCount, 2)
    }

    func testRoundTripsThroughCache() throws {
        let s = WidgetSnapshot.make(try day(Self.stays), now: date("2026-11-25T12:20:00+03:00"))
        let back = try DefterJSON.decoder.decode(WidgetSnapshot.self, from: DefterJSON.encoder.encode(s))
        XCTAssertEqual(back, s)
    }
}
