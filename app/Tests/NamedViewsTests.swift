import XCTest

/// Adlı görünümler (şema dosyası → API `views`): süzgeç, sıralama, gruplu pano, zaman çizelgesi.
final class NamedViewsTests: XCTestCase {
    let films = [
        FieldSchema(key: "durum", label: "Durum", type: .select, options: ["İzlenecek", "İzlendi"],
                    colors: ["İzlenecek": "yellow", "İzlendi": "green"]),
        FieldSchema(key: "puan", label: "Puanım (10)", type: .number),
        FieldSchema(key: "platformlar", label: "Platformlar", type: .multi, options: ["Netflix", "MUBI", "Max"],
                    colors: ["Netflix": "red", "MUBI": "orange"]),
        FieldSchema(key: "izleme", label: "Watchlist Tarihi", type: .date),
    ]
    var engine: NamedViewEngine { NamedViewEngine(schema: films, titleLabel: "Film") }

    func item(_ t: String, _ f: [String: String]) -> NoteItem { NoteItem(ref: t, title: t, fields: NoteFields(f)) }

    var items: [NoteItem] {
        [item("A", ["Durum": "İzlendi", "Puanım (10)": "7", "Platformlar": "Netflix, MUBI"]),
         item("B", ["Durum": "İzlenecek", "Watchlist Tarihi": "2026-10-01", "Platformlar": "MUBI"]),
         item("C", ["Durum": "İzlendi", "Puanım (10)": "10"]),
         item("D", ["Durum": "İzlenecek", "Watchlist Tarihi": "2026-11-02"]),
         item("E", ["Durum": "İzlenecek"])]
    }

    func testDecodesServerView() throws {
        let json = #"""
        {"id": "izlenecek", "name": "İzlenecek", "layout": "table", "properties": ["title", "yil"],
         "filter": {"match": "all", "rules": [{"field": "durum", "op": "is", "value": "İzlenecek"}]},
         "sort": [{"field": "izleme", "dir": "desc"}], "group_by": null, "hide_empty_groups": false, "timeline": null}
        """#
        let v = try JSONDecoder().decode(NamedView.self, from: Data(json.utf8))
        XCTAssertEqual(v.filter?.rules.first?.op, .is)
        XCTAssertEqual(v.sort, [NamedViewSort(field: "izleme", dir: .desc)])
        // grupsuz pano ve zamansız çizelge tabloya düşer
        let b = try JSONDecoder().decode(NamedView.self, from: Data(#"{"name": "P", "layout": "board"}"#.utf8))
        XCTAssertEqual(b.layout, .table)
        XCTAssertEqual(b.id, "P")
    }

    func testFilterAndSortLikeNotion() {
        let v = NamedView(id: "i", name: "İzlenecek", layout: .table,
                          filter: NamedViewFilter(match: .all, rules: [NamedViewRule(field: "durum", op: .is, value: "izlenecek")]),
                          sort: [NamedViewSort(field: "izleme", dir: .desc)])
        // Türkçe büyük/küçük duyarsız eşleşme; boş tarih azalan sıralamada da sonda
        XCTAssertEqual(engine.apply(v, to: items).map(\.title), ["D", "B", "E"])
        let w = NamedView(id: "w", name: "İzlenenler", layout: .table,
                          filter: NamedViewFilter(match: .any, rules: [NamedViewRule(field: "durum", op: .is, value: "İzlendi")]),
                          sort: [NamedViewSort(field: "puan", dir: .desc)])
        XCTAssertEqual(engine.apply(w, to: items).map(\.title), ["C", "A"])
        let not = NamedViewFilter(match: .all, rules: [NamedViewRule(field: "durum", op: .isNot, value: "İzlendi"),
                                                       NamedViewRule(field: "platformlar", op: .contains, value: "MUBI")])
        XCTAssertEqual(engine.filter(items, not).map(\.title), ["B"])
        XCTAssertEqual(engine.filter(items, NamedViewFilter(match: .all, rules: [NamedViewRule(field: "platformlar", op: .empty)])).map(\.title),
                       ["C", "D", "E"])
    }

    func testSelectSortsByOptionOrder() {
        let s = engine.sorted(items, [NamedViewSort(field: "durum")])
        XCTAssertEqual(s.map(\.title), ["B", "D", "E", "A", "C"])   // İzlenecek önce: seçenek sırası
        let t = engine.sorted(items, [NamedViewSort(field: NamedView.titleKey, dir: .desc)])
        XCTAssertEqual(t.first?.title, "E")
    }

    func testColumnsFromProperties() {
        let v = NamedView(id: "x", name: "x", layout: .table, properties: ["puan", "bilinmeyen", "durum"])
        XCTAssertEqual(engine.columns(v), ["Film", "Puanım (10)", "Durum"])
    }

    func testBoardGroupsMultiSelect() {
        let g = engine.groups(items, by: "platformlar", hideEmpty: true)
        XCTAssertEqual(g.map(\.title), ["Netflix", "MUBI", "Platformlar yok"])     // Max boş: gizli
        XCTAssertEqual(g[1].items.map(\.title), ["A", "B"])                        // A iki sütunda
        XCTAssertEqual(engine.groups(items, by: "platformlar", hideEmpty: false).count, 4)
    }

    func testTimelineBars() {
        let s = [FieldSchema(key: "tarih", label: "Tarihler", type: .date), FieldSchema(key: "bitis", label: "Bitiş", type: .date)]
        let e = NamedViewEngine(schema: s, titleLabel: "Kitaplar")
        let books = [item("U", ["Tarihler": "2026-09-05", "Bitiş": "2026-09-22"]),
                     item("T", ["Tarihler": "2024-02-16"]),
                     item("Ters", ["Tarihler": "2024-03-08", "Bitiş": "2024-03-01"]),
                     item("Yok", [:])]
        let r = e.bars(books, NamedViewTimeline(start: "tarih", end: "bitis"))
        XCTAssertEqual(r.undated, 1)
        XCTAssertEqual(r.bars.map(\.item.title), ["U", "T", "Ters"])
        let days = Calendar(identifier: .gregorian).dateComponents([.day], from: r.bars[0].start, to: r.bars[0].end).day
        XCTAssertEqual(days, 17)
        XCTAssertEqual(r.bars[1].start, r.bars[1].end)          // tek gün
        XCTAssertEqual(r.bars[2].start, r.bars[2].end)          // bitiş önce: yok sayılır
    }

    func testOptionColors() {
        XCTAssertEqual(films[0].color(of: "İzlendi"), .green)
        XCTAssertEqual(films[2].color(of: "Max"), .default)    // tabloda yok → default
        XCTAssertNil(films[1].color(of: "7"))                  // renk tablosu yok
        XCTAssertEqual(NotionColorName("mor"), .default)
    }

    func testDemoCollectionsCarryViews() throws {
        let n = try DemoNotes.load(today: "2026-11-20")
        let k = try XCTUnwrap(n.collections["kitaplar"]?.response)
        XCTAssertEqual(k.views.map(\.name), ["Tüm Kitaplar", "Okunacak Kitaplar", "Biten Kitaplar", "Kitap Okuma Planı"])
        XCTAssertEqual(k.views.last?.layout, .timeline)
        let e = NamedViewEngine(schema: k.schema, titleLabel: "Kitaplar")
        XCTAssertFalse(e.bars(k.items, k.views[3].timeline!).bars.isEmpty)
        let f = try XCTUnwrap(n.collections["filmler"]?.response)
        XCTAssertEqual(f.views.first { $0.layout == .board }?.groupBy, "platformlar")
    }
}
