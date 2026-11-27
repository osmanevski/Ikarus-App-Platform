import XCTest

final class CollectionEditTests: XCTestCase {
    func testDecodeEditableCollectionAndNote() throws {
        let col = #"""
        {"key": "filmler", "label": "Filmler", "kind": "table", "columns": ["Film", "Yıl"], "items": [], "editable": true,
                   "schema": [{"key": "yil", "label": "Yıl", "type": "number", "options": [], "column": true},
                              {"key": "tur", "label": "Tür", "type": "multi", "options": ["Dram"]}]}
        """#
        let c = try DefterJSON.decoder.decode(CollectionResponse.self, from: Data(col.utf8))
        XCTAssertTrue(c.editable)
        XCTAssertEqual(c.schema.map(\.type), [.number, .multi])
        let note = #"""
        {"ref": "filmler:abc", "collection": "filmler", "title": "Dune", "fields": {}, "body_md": "",
                     "data": {"yil": 2021, "tur": ["Bilim Kurgu"], "durum": "İzlendi"}, "editable": true}
        """#
        let n = try DefterJSON.decoder.decode(Note.self, from: Data(note.utf8))
        XCTAssertEqual(n.data?["yil"], .number(2021))
        XCTAssertEqual(n.data?["tur"], .list(["Bilim Kurgu"]))
        XCTAssertTrue(n.editable)
    }

    func testDiffSendsOnlyChangesAndNullForCleared() throws {
        let orig: (title: String, data: [String: FieldValue], body: String) =
            ("Dune", ["yil": .number(2021), "platformlar": .list(["MUBI"]), "durum": .text("İzlendi")], "")
        var data = orig.data
        data["platformlar"] = .null
        data["puan"] = .number(9)
        let e = CollectionItemEdit.diff(title: "Dune", data: data, body: "", from: orig)
        XCTAssertNil(e.title)
        XCTAssertNil(e.bodyMd)
        XCTAssertEqual(e.data, ["platformlar": .null, "puan": .number(9)])
        let json = String(data: try DefterJSON.encoder.encode(e), encoding: .utf8)!
        XCTAssertTrue(json.contains("\"puan\":9"), json)
        XCTAssertTrue(json.contains("\"platformlar\":null"), json)
        XCTAssertTrue(CollectionItemEdit.diff(title: "Dune", data: orig.data, body: "", from: orig).isEmpty)
    }
}

final class SuggestionTests: XCTestCase {
    func testDecodePendingSuggestion() throws {
        let json = #"""
        {"suggestions": [{"id": "a1", "entry_id": "e1", "day": "2026-11-19", "collection": "filmler",
          "collection_label": "Filmler", "title": "Dehşet Bey", "excerpt": "Dehet Bey izledim. Kötüydü.",
          "status": "pending", "created_at": "2026-11-20T10:00:00+03:00", "resolved_at": null, "result": null,
          "action": "create", "fields": {"Durum": "İzlendi", "Puanım (10)": "4"}, "summary": "İzlendi · Puan 4",
          "note": "Kötüydü.", "question": "Filmlere ekleyeyim mi?"}]}
        """#
        let r = try DefterJSON.decoder.decode(SuggestionsResponse.self, from: Data(json.utf8))
        let s = try XCTUnwrap(r.suggestions.first)
        XCTAssertEqual(s.entryId, "e1")
        XCTAssertEqual(s.question, "Filmlere ekleyeyim mi?")
        XCTAssertEqual(s.summary, "İzlendi · Puan 4")
        XCTAssertFalse(s.isUpdate)
        let done = #"""
        {"id": "a1", "entry_id": "e1", "day": "2026-11-19", "collection": "filmler", "collection_label": "Filmler",
         "title": "Dehşet Bey", "excerpt": null, "status": "accepted", "created_at": null, "resolved_at": null,
         "result": {"action": "created", "collection": "filmler", "ref": "filmler:x", "title": "Dehşet Bey",
                    "fields": {"Durum": "İzlendi"}, "message": "Dehşet Bey listeye eklendi."}}
        """#
        let d = try DefterJSON.decoder.decode(EserSuggestion.self, from: Data(done.utf8))
        XCTAssertEqual(d.result?.message, "Dehşet Bey listeye eklendi.")
    }
}
