import XCTest

/// API.md örnekleri. Sözleşmedeki `"…"` damgaları gerçek bir damgayla
/// doldurulmuş; geri kalanı bire bir sözleşmeden.
final class JSONTests: XCTestCase {
    func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try DefterJSON.decoder.decode(t, from: Data(json.utf8))
    }

    let entryJSON = """
    {"id": "uuid", "day": "2026-11-19", "created_at": "2026-11-19T14:05:00+03:00", "kind": "voice",
     "text": null,
     "transcript": "…", "transcript_kind": "whisper",
     "status": "queued", "error": null,
     "duration_s": 42.5,
     "audio": {"state": "pending", "drive_id": null},
     "location": {"lat": 41.0, "lon": 29.0, "acc": 12.0},
     "stay_id": null}
    """

    func testEntry() throws {
        let e = try decode(Entry.self, entryJSON)
        XCTAssertEqual(e.kind, .voice)
        XCTAssertEqual(e.status, .queued)
        XCTAssertEqual(e.audio?.state, .pending)
        XCTAssertEqual(e.durationS, 42.5)
        XCTAssertEqual(e.location?.acc, 12.0)
        XCTAssertNil(e.stayId)
        XCTAssertEqual(e.createdAt, DefterJSON.parseDate("2026-11-19T11:05:00Z"))
    }

    func testDay() throws {
        let json = """
        {"day": "2026-11-19",
         "entries": [\(entryJSON)],
         "timeline": [
           {"type": "stay", "id": "uuid", "start": "2026-11-19T05:00:00+03:00", "end": "2026-11-19T08:12:00+03:00",
            "place": {"id": "uuid", "name": "Ev", "named_by": "osman",
                      "lat": 41.0, "lon": 29.0},
            "entry_ids": ["uuid"]},
           {"type": "move", "id": "uuid2", "start": "2026-11-19T08:12:00+03:00", "end": "2026-11-19T08:31:00+03:00",
            "mode": "walking",
            "distance_m": 3200, "path": [[41.0, 29.0], [41.01, 29.02]],
            "entry_ids": []}
         ],
         "grid": [{"slot": "2026-11-19T05:00:00+03:00", "place_id": "uuid",
                   "label": "Ev", "moving": false},
                  {"slot": "2026-11-19T05:30:00+03:00", "place_id": null, "label": null, "moving": false}],
         "fields": {"ozet": null, "kisiler": [], "yerler": ["Ev", "Moda Sahili"],
                    "etiketler": []}}
        """
        let d = try decode(Day.self, json)
        XCTAssertEqual(d.timeline.count, 2)
        XCTAssertEqual(d.stays.first?.place.name, "Ev")
        XCTAssertEqual(d.stays.first?.place.namedBy, "osman")
        XCTAssertEqual(d.moves.first?.mode, .walking)
        XCTAssertEqual(d.moves.first?.distanceM, 3200)
        XCTAssertEqual(d.moves.first?.path.count, 2)
        XCTAssertEqual(d.grid.count, 2)
        XCTAssertNil(d.grid[1].placeId)
        XCTAssertEqual(d.fields.yerler, ["Ev", "Moda Sahili"])
        XCTAssertNil(d.fields.ozet)
    }

    func testUnknownModeAndNullNamedByAreTolerated() throws {
        let json = """
        {"day": "2026-11-19", "entries": [], "grid": [], "fields": {"ozet": null, "kisiler": [], "yerler": [], "etiketler": []},
         "timeline": [
          {"type": "stay", "id": "s", "start": "2026-11-19T20:19:00+03:00", "end": null,
           "place": {"id": "p", "name": null, "named_by": null, "lat": 41.0, "lon": 29.0}, "entry_ids": []},
          {"type": "move", "id": "m", "start": "2026-11-19T08:12:00+03:00", "end": "2026-11-19T08:31:00+03:00",
           "mode": "hovercraft", "distance_m": 3200, "path": [], "entry_ids": []}]}
        """
        let d = try decode(Day.self, json)
        XCTAssertNil(d.stays[0].end)
        XCTAssertNil(d.stays[0].place.name)
        XCTAssertEqual(d.moves[0].mode, .unknown)
    }

    /// Sunucu şeridinin notları: yazılı kayıtta audio "missing", adsız yer name:null,
    /// hareket dilimi place_id/label null, places sarılı dizi.
    func testServerLaneNotes() throws {
        let text = try decode(Entry.self, """
        {"id": "t", "day": "2026-11-12", "created_at": "2026-11-12T13:05:00+03:00", "kind": "text",
         "text": "not", "transcript": null, "transcript_kind": null, "status": "done", "error": null,
         "duration_s": null, "audio": {"state": "missing", "drive_id": null}, "location": null, "stay_id": null}
        """)
        XCTAssertEqual(text.audio?.state, .missing)
        XCTAssertEqual(text.body, "not")
        let g = try decode(GridSlot.self, #"{"slot": "2026-11-12T08:30:00+03:00", "place_id": null, "label": null, "moving": true}"#)
        XCTAssertTrue(g.moving); XCTAssertNil(g.placeId)
        struct W: Decodable { let places: [Place] }
        let w = try decode(W.self, #"{"places": [{"id": "p", "name": null, "named_by": null, "lat": 41.0, "lon": 29.0}]}"#)
        XCTAssertNil(w.places[0].name)
    }

    func testDaysAskErrorHealth() throws {
        let days = try decode(DaysResponse.self, """
        {"days": [{"day": "2026-11-19", "entry_count": 3, "voice_count": 2, "first_line": "…",
        "places": ["Ev"]}]}
        """)
        XCTAssertEqual(days.days.first?.voiceCount, 2)

        let ask = try decode(AskResponse.self, """
        {"answer": "…", "sources": [{"kind": "entry", "ref": "…", "title": "…"}],
        "engine": "stub"}
        """)
        XCTAssertEqual(ask.sources.first?.kind, .entry)
        XCTAssertEqual(ask.engine, "stub")

        let err = try decode(APIErrorBody.self, #"{"error": {"code": "snake_case", "message": "Türkçe açıklama"}}"#)
        XCTAssertEqual(err.error.code, "snake_case")

        let h = try decode(Health.self, #"{"ok": true, "version": "0.1.0", "engine": "stub"}"#)
        XCTAssertTrue(h.ok)

        XCTAssertEqual(try decode(LocationsResult.self, #"{"accepted": 3, "duplicates": 0}"#).accepted, 3)
    }

    func testOutgoingMetaMatchesContract() throws {
        let meta = EntryMeta(id: "abc", createdAt: DefterJSON.parseDate("2026-11-19T11:05:00Z")!, kind: .voice,
                             lat: 41.0, lon: 29.0, acc: 12.0, durationS: 42.5)
        let obj = try JSONSerialization.jsonObject(with: DefterJSON.encoder.encode(meta)) as! [String: Any]
        XCTAssertEqual(obj["created_at"] as? String, "2026-11-19T14:05:00+03:00")
        XCTAssertEqual(obj["kind"] as? String, "voice")
        XCTAssertEqual(obj["duration_s"] as? Double, 42.5)
        XCTAssertTrue(obj["text"] is NSNull, "text anahtarı null olarak gitmeli")
        XCTAssertEqual(Set(obj.keys), ["id", "created_at", "kind", "text", "lat", "lon", "acc", "duration_s"])

        let p = LocationPoint(id: "p1", ts: DefterJSON.parseDate("2026-11-19T11:05:00Z")!, lat: 41, lon: 29,
                              acc: 35, source: .visitArrival)
        let po = try JSONSerialization.jsonObject(with: DefterJSON.encoder.encode(p)) as! [String: Any]
        XCTAssertEqual(po["source"] as? String, "visit_arrival")
        XCTAssertTrue(po["speed"] is NSNull)

        let seg = ActivitySegment(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 60), type: .walking, confidence: .high)
        let so = try JSONSerialization.jsonObject(with: DefterJSON.encoder.encode(seg)) as! [String: Any]
        XCTAssertEqual(Set(so.keys), ["start", "end", "type", "confidence"])
    }

    func testDemoDataDecodesAndHasRealisticDay() throws {
        let raw = try DemoData.rawJSON()
        let sub = DemoData.substitute(raw, today: "2026-11-19")
        XCTAssertFalse(sub.contains("{D"), "yer tutucu kalmamalı")
        XCTAssertTrue(sub.contains("2026-11-20T00:30:00+03:00") || sub.contains("2026-11-19T00:30:00+03:00"))

        let f = try DemoData.load(today: "2026-11-19")
        let today = try XCTUnwrap(f.days["2026-11-19"])
        XCTAssertEqual(today.grid.count, 48)
        XCTAssertGreaterThanOrEqual(today.entries.filter { $0.kind == .voice }.count, 3)
        XCTAssertEqual(today.entries.filter { $0.kind == .text }.count, 1)
        XCTAssertTrue(today.stays.contains { $0.place.name == "Ev" })
        XCTAssertTrue(today.moves.contains { $0.mode == .walking })
        // Her kayıt günün içinde (05:00 sınırı).
        for e in today.entries { XCTAssertEqual(DayLogic.dayKey(for: e.createdAt), "2026-11-19") }
        // Her entry_id gerçek bir kayda işaret eder.
        let ids = Set(today.entries.map(\.id))
        for t in today.timeline { for id in t.entryIds { XCTAssertTrue(ids.contains(id)) } }
        XCTAssertNotNil(f.days["2026-11-18"])
        XCTAssertEqual(f.daysList.days.first?.day, "2026-11-19")
    }

    func testDemoAPIRenameAndFixStay() async throws {
        let api = try DemoAPI(today: "2026-11-19")
        let day = try await api.day("2026-11-19")
        let stay = try XCTUnwrap(day.stays.first { $0.place.name == "Köşe Kahve, Beşiktaş" })
        try await api.renamePlace(id: stay.place.id, name: "Sabah kafesi")
        let after = try await api.day("2026-11-19")
        XCTAssertEqual(after.stays.first { $0.id == stay.id }?.place.name, "Sabah kafesi")
        try await api.fixStay(id: stay.id, placeId: nil, name: "Yandaki kafe")
        let fixed = try await api.day("2026-11-19")
        XCTAssertEqual(fixed.stays.first { $0.id == stay.id }?.place.name, "Yandaki kafe")
    }
}

final class DayFlowTests: XCTestCase {
    func d(_ s: String) -> Date { DefterJSON.parseDate(s)! }

    func testAttachOrder() throws {
        let f = try DemoData.load(today: "2026-11-19")
        let day = try XCTUnwrap(f.days["2026-11-19"])
        let local = Entry(id: "local-1", day: "2026-11-19", createdAt: d("2026-11-19T15:00:00+03:00"),
                          kind: .voice, status: .queued)
        let early = Entry(id: "local-0", day: "2026-11-19", createdAt: d("2026-11-19T04:00:00+03:00"),
                          kind: .text, text: "çizelge öncesi", status: .done)
        let flow = DayFlow.build(day: day, extra: [local, early, day.entries[0]])
        // Sunucunun kaydı ikinci kez eklenmez.
        XCTAssertEqual(flow.rows.flatMap(\.entries).filter { $0.id == day.entries[0].id }.count, 1)
        // Yerel kayıt, 15:00'i kapsayan ofis durağına bağlanır.
        let office = try XCTUnwrap(flow.rows.first { row in
            if case .stay(let s) = row.item { return s.place.name == "Ofis" } else { return false }
        })
        XCTAssertTrue(office.entries.contains { $0.id == "local-1" })
        XCTAssertEqual(flow.loose.map(\.id), ["local-0"])
        XCTAssertEqual(flow.rows.map(\.item.start), flow.rows.map(\.item.start).sorted())
    }
}
