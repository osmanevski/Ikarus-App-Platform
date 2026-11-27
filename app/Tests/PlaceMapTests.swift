import XCTest

final class PlaceMapTests: XCTestCase {
    func p(_ id: String, _ name: String, _ lat: Double, _ lon: Double, _ days: [String]) -> PlaceDays {
        PlaceDays(id: id, name: name, lat: lat, lon: lon, days: days)
    }

    func testKindFromName() {
        XCTAssertEqual(PlaceKind.of("Ev"), .home)
        XCTAssertEqual(PlaceKind.of("Örnek Pastane Kafe"), .cafe)
        XCTAssertEqual(PlaceKind.of("Örnek Üniversitesi (ÖÜ) Merkez Kampüsü, Moda"), .school)
        XCTAssertEqual(PlaceKind.of("Yoğurtçu Parkı"), .park)
        XCTAssertEqual(PlaceKind.of("Örnek Sk., Moda"), .street)
        XCTAssertEqual(PlaceKind.of("Moda, Kadıköy"), .street)
        XCTAssertEqual(PlaceKind.of(nil), .other)
    }

    func testClustersFarAndSinglesNear() {
        let yakin = [p("a", "Ev", 40.99, 29.03, ["2026-11-19"]), p("b", "Kafe", 40.991, 29.032, ["2026-11-18"])]
        let uzak = [p("c", "Örnek Camii", 41.20, 28.75, ["2026-09-07"])]
        let sehir = GeoBox(centerLat: 41.0, centerLon: 29.0, latSpan: 0.7, lonSpan: 1.0)
        let far = PlaceMapLogic.clusters(yakin + uzak, in: sehir)
        XCTAssertEqual(far.count, 2)
        XCTAssertEqual(far.first { $0.single == nil }?.places.count, 2)
        let near = PlaceMapLogic.clusters(yakin, in: GeoBox(centerLat: 40.99, centerLon: 29.03, latSpan: 0.02, lonSpan: 0.03))
        XCTAssertEqual(near.count, 2)
        XCTAssertTrue(near.allSatisfy { $0.single != nil })
    }

    func testVisibleDaysNewestFirstAndEmptyArea() {
        let ps = [p("a", "Ev", 40.99, 29.03, ["2026-11-19", "2026-11-18"]), p("b", "Kafe", 40.991, 29.032, ["2026-11-18"]),
                  p("c", "Örnek Camii", 41.20, 28.75, ["2026-09-07"])]
        let alan = GeoBox(centerLat: 40.99, centerLon: 29.03, latSpan: 0.1, lonSpan: 0.1)
        let rows = PlaceMapLogic.visibleDays(ps, in: alan)
        XCTAssertEqual(rows.map(\.day), ["2026-11-19", "2026-11-18"])
        XCTAssertEqual(rows[1].places, ["Ev", "Kafe"])
        XCTAssertTrue(PlaceMapLogic.visibleDays(ps, in: GeoBox(centerLat: 0, centerLon: 0, latSpan: 1, lonSpan: 1)).isEmpty)
    }

    func testDecodePlaceDays() throws {
        let json = #"{"places":[{"id":"x","name":"Ev","named_by":"osman","lat":41.0,"lon":29.0,"days":["2026-11-19"]}]}"#
        struct R: Decodable { let places: [PlaceDays] }
        let r = try JSONDecoder().decode(R.self, from: Data(json.utf8))
        XCTAssertEqual(r.places[0].namedBy, "osman")
        XCTAssertEqual(r.places[0].days, ["2026-11-19"])
    }

    func testNeighbourClustersAcrossCellEdgeMerge() {
        // Göz sınırının iki yanında, birbirine çok yakın iki yer grubu tek küme olur.
        let box = GeoBox(centerLat: 41, centerLon: 29, latSpan: 7, lonSpan: 7)   // göz = 1°
        let a = [p("a", "A", 40.99, 29.05, ["d1"]), p("b", "B", 40.98, 29.05, ["d1"])]
        let b = [p("c", "C", 41.01, 29.05, ["d2"]), p("d", "D", 41.02, 29.05, ["d2"])]
        let far = [p("e", "E", 44.0, 32.0, ["d3"]), p("f", "F", 44.01, 32.0, ["d3"])]
        let c = PlaceMapLogic.clusters(a + b + far, in: box)
        XCTAssertEqual(c.map(\.places.count).sorted(), [2, 4])
    }
}
