import XCTest

/// API.md v1.1 (Notlarım) örnekleri. `…` yer tutucuları gerçek değerle doldurulmuş.
final class NotesJSONTests: XCTestCase {
    func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try DefterJSON.decoder.decode(t, from: Data(json.utf8))
    }

    func testHome() throws {
        let h = try decode(HomeResponse.self, """
        {"today": {"day": "2026-11-19", "entry_count": 2, "first_line": "Sabah", "has_journal": true},
         "continue": [{"title": "Belki Bir Gün Uçarız", "collection": "kitaplar", "ref": null}],
         "collections": [{"key": "kisisel", "label": "Kişisel", "icon": "person.text.rectangle", "count": 5},
                         {"key": "kitaplar", "label": "Kitaplar", "icon": "books.vertical", "count": 112}],
         "links": [{"key": "yer-imleri", "label": "Yer imleri", "icon": "bookmark", "count": 0}],
         "archive": [{"key": "arsiv", "label": "Arşiv", "icon": "archivebox", "count": 9},
                     {"key": "gunluk", "label": "Günlükler", "icon": "calendar", "count": 1321}],
         "mirror_exported": "2026-11-18T07:25:54+00:00"}
        """)
        XCTAssertEqual(h.today?.entryCount, 2)
        XCTAssertEqual(h.today?.hasJournal, true)
        XCTAssertNil(h.continue.first?.ref)
        XCTAssertEqual(h.continue.first?.collection, "kitaplar")
        XCTAssertEqual(h.collections.map(\.key), ["kisisel", "kitaplar"])
        XCTAssertEqual(h.links.first?.count, 0)
        XCTAssertEqual(h.archive.last?.count, 1321)
        XCTAssertEqual(h.mirrorExported, DefterJSON.parseDate("2026-11-18T07:25:54Z"))
    }

    func testHomeToleratesMissingParts() throws {
        // Ayna henüz yayımlanmamış: continue yok, mirror_exported null.
        let h = try decode(HomeResponse.self, #"{"today": null, "collections": [], "mirror_exported": null}"#)
        XCTAssertNil(h.today); XCTAssertTrue(h.continue.isEmpty); XCTAssertTrue(h.archive.isEmpty)
    }

    func testCollectionTable() throws {
        let c = try decode(CollectionResponse.self, """
        {"key": "kitaplar", "label": "Kitaplar", "kind": "table",
         "columns": ["Kitaplar", "Yazar", "Tür", "Durum", "Dil", "Sayfa Sayısı", "Tarihler"],
         "facets": {"Durum": ["Okunuyor", "Planlandı"]},
         "intro": null,
         "items": [{"ref": "kitaplar:0123456789ab", "title": "Ulysses",
                    "fields": {"Yazar": "James Joyce", "Durum": "Planlandı", "Sayfa Sayısı": 1064, "Tarihler": null, "Dil": ""},
                    "subtitle": "James Joyce · Planlandı", "snippet": null, "has_body": false}]}
        """)
        XCTAssertEqual(c.kind, .table)
        XCTAssertEqual(c.statusFacet, ["Okunuyor", "Planlandı"])
        let i = try XCTUnwrap(c.items.first)
        XCTAssertEqual(i.fields["Yazar"], "James Joyce")
        XCTAssertEqual(i.fields["Sayfa Sayısı"], "1064", "sayı metne çevrilir")
        XCTAssertNil(i.fields["Tarihler"], "null atılır")
        XCTAssertNil(i.fields["Dil"], "boş atılır")
        XCTAssertFalse(i.hasBody)
        // Sütun sırası korunur, başlık sütunu hariç.
        XCTAssertEqual(i.fields.ordered(by: c.columns, excluding: ["Kitaplar"]).map(\.key), ["Yazar", "Durum", "Sayfa Sayısı"])
    }

    func testCollectionPagesAndUnknownKind() throws {
        let c = try decode(CollectionResponse.self, """
        {"key": "ders", "label": "Ders Notları", "kind": "pages", "columns": [], "facets": {},
         "intro": "Üniversite ders ve çalışma notları.",
         "items": [{"ref": "ders:aaaaaaaaaaaa", "title": "MATLAB", "fields": {}, "subtitle": "Ders Notları › Dönem",
                    "snippet": "clc", "has_body": true}]}
        """)
        XCTAssertEqual(c.kind, .pages)
        XCTAssertEqual(c.intro, "Üniversite ders ve çalışma notları.")
        XCTAssertTrue(c.items[0].hasBody)
        XCTAssertTrue(c.statusFacet.isEmpty)
        let odd = try decode(CollectionResponse.self, #"{"key": "x", "label": "X", "kind": "board", "items": []}"#)
        XCTAssertEqual(odd.kind, .pages)
    }

    func testNote() throws {
        let n = try decode(Note.self, """
        {"ref": "ders:aaaaaaaaaaaa", "collection": "ders", "title": "MATLAB", "parent_path": ["Ders Notları"],
         "fields": {}, "body_md": "# Başlık\\n\\n- madde", "source": "notion-aynasi"}
        """)
        XCTAssertEqual(n.parentPath, ["Ders Notları"])
        XCTAssertEqual(n.source, "notion-aynasi")
        XCTAssertEqual(MarkdownBlocks.parse(n.bodyMd).count, 2)
    }

    func testJournalAndDayExtension() throws {
        let j = try decode(JournalResponse.self, """
        {"days": [{"day": "2026-11-16", "ozet": "…", "kisiler": [], "yerler": [], "etiketler": [], "sources": ["mesajlar"], "entry_count": 0},
                  {"day": "2026-11-15", "ozet": null, "sources": ["notion", "defter"], "entry_count": 3}]}
        """)
        XCTAssertEqual(j.days.count, 2)
        XCTAssertEqual(j.days[0].sources, ["mesajlar"])
        XCTAssertEqual(j.days[1].entryCount, 3)
        XCTAssertTrue(j.days[1].kisiler.isEmpty)

        let d = try decode(Day.self, """
        {"day": "2026-11-16", "entries": [], "timeline": [], "grid": [],
         "fields": {"ozet": "…", "kisiler": [], "yerler": [], "etiketler": []},
         "journal": [{"source": "notion", "body_md": "Metin", "ozet": "…", "kisiler": [], "yerler": [], "etiketler": []},
                     {"source": "mesajlar", "body_md": "**09:12** satır"}]}
        """)
        XCTAssertEqual(d.journal.map(\.sourceLabel), ["Notion", "Mesajlar"])
        // v1 cevabında journal yok → boş.
        let v1 = try decode(Day.self, #"{"day": "2026-11-16"}"#)
        XCTAssertTrue(v1.journal.isEmpty)
    }

    func testSearch() throws {
        let s = try decode(SearchResponse.self, """
        {"results": [{"kind": "note", "ref": "kitaplar:x", "title": "Ulysses", "snippet": "…", "collection": "kitaplar", "day": null},
                     {"kind": "day", "ref": "gun:2026-11-16", "title": "16 Kasım", "snippet": "…", "collection": null, "day": "2026-11-16"},
                     {"kind": "entry", "ref": "uuid", "title": "…", "snippet": "…", "collection": null, "day": "2026-11-19"}]}
        """)
        XCTAssertEqual(s.results.map(\.kind), [.note, .day, .entry])
        XCTAssertEqual(s.results[1].day, "2026-11-16")
    }

    func testHTTPPaths() throws {
        let api = HTTPAPI(base: URL(string: "https://x.test/defter")!, token: "t")
        XCTAssertEqual(api.url("notes/kitaplar:0123456789ab").absoluteString, "https://x.test/defter/v1/notes/kitaplar:0123456789ab")
        let r = api.request("GET", "collections/kitaplar", query: HTTPAPI.items([("q", "ulys"), ("status", "Planlandı"), ("x", nil), ("y", " ")]))
        let c = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!
        XCTAssertEqual(c.queryItems?.map(\.name), ["q", "status"])
        XCTAssertEqual(c.queryItems?.last?.value, "Planlandı")
    }

    func testTurkishFold() {
        XCTAssertTrue(TurkishText.contains("İnce Memed", "ince"))
        XCTAssertTrue(TurkishText.contains("ISPARTA", "ısparta"))
        XCTAssertFalse(TurkishText.contains("ISPARTA", "isparta"))
    }

    func testDemoNotes() async throws {
        let api = try DemoAPI(today: "2026-11-19")
        let home = try await api.home()
        XCTAssertEqual(home.collections.map(\.key), ["kisisel", "kitaplar", "filmler", "siirler", "ders", "arastirmalar"])
        XCTAssertEqual(home.links.map(\.key), ["yer-imleri"])
        XCTAssertEqual(home.archive.map(\.key), ["arsiv", "gunluk"])
        XCTAssertNotNil(home.continue.first?.ref, "Devam et kaydı koleksiyonda bulunur")

        let books = try await api.collection("kitaplar", q: nil, status: nil)
        XCTAssertEqual(home.collections.first { $0.key == "kitaplar" }?.count, books.items.count)
        XCTAssertEqual(books.statusFacet.first, "Planlandı", "en sık değer önce")
        XCTAssertEqual(books.items.first { $0.title == "Ulysses" }?.subtitle, "James Joyce · Roman")
        let planned = try await api.collection("kitaplar", q: nil, status: "Planlandı")
        XCTAssertTrue(planned.items.allSatisfy { $0.fields["Durum"] == "Planlandı" })
        let ince = try await api.collection("kitaplar", q: "İNCE", status: nil)
        XCTAssertEqual(ince.items.map(\.title), ["İnce Memed"])

        let ref = try XCTUnwrap(home.continue.first?.ref)
        XCTAssertEqual(ref, DemoNotes.ref("kitaplar", title: "Ulysses", path: []), "ref kararlı")
        let note = try await api.note(ref: ref)
        XCTAssertEqual(note.title, "Ulysses")

        let journal = try await api.journal(from: nil, to: nil, q: nil)
        XCTAssertEqual(journal.map(\.day), journal.map(\.day).sorted(by: >))
        XCTAssertGreaterThanOrEqual(journal.filter { $0.sources.contains("notion") || $0.sources.contains("mesajlar") }.count, 3)
        let d = try await api.day("2026-11-17")
        XCTAssertEqual(d.journal.first?.source, "mesajlar")
        XCTAssertEqual(d.fields.kisiler, ["Örnek kişi"])

        let hits = try await api.search("matlab")
        XCTAssertEqual(hits.first?.collection, "ders")
        let dayHits = try await api.search("örnek mesaj")
        XCTAssertTrue(dayHits.contains { $0.kind == .day })
    }
}

final class MarkdownBlocksTests: XCTestCase {
    func testHeadingsParagraphsLists() {
        let b = MarkdownBlocks.parse("""
        # Başlık
        Birinci satır
        ikinci satır

        ## Alt başlık ##
        - madde bir
          - iç madde
        * yıldız
        1. sıralı
        2) ikinci
        - [x] bitti
        - [ ] bekliyor
        #etiket değil başlık
        """)
        XCTAssertEqual(b, [
            .heading(level: 1, text: "Başlık"),
            .paragraph("Birinci satır\nikinci satır"),
            .heading(level: 2, text: "Alt başlık"),
            .listItem(indent: 0, marker: nil, text: "madde bir", checked: nil),
            .listItem(indent: 1, marker: nil, text: "iç madde", checked: nil),
            .listItem(indent: 0, marker: nil, text: "yıldız", checked: nil),
            .listItem(indent: 0, marker: "1.", text: "sıralı", checked: nil),
            .listItem(indent: 0, marker: "2.", text: "ikinci", checked: nil),
            .listItem(indent: 0, marker: nil, text: "bitti", checked: true),
            .listItem(indent: 0, marker: nil, text: "bekliyor", checked: false),
            .paragraph("#etiket değil başlık"),
        ])
    }

    func testQuoteRuleCodeAndLoneTags() {
        let b = MarkdownBlocks.parse("""
        > bir
        > iki
        <p />
        ---
        ```
        x = 1
        # yorum değil başlık
        ```
        **kalın** metin
        """)
        XCTAssertEqual(b, [.quote("bir\niki"), .rule, .code("x = 1\n# yorum değil başlık"), .paragraph("**kalın** metin")])
    }

    func testTableWithHeaderAndEscapedPipe() {
        let b = MarkdownBlocks.parse("""
        | Komut | Ne yapar |
        |---|:---:|
        | `clc` | temizler |
        | a \\| b | iki |
        sonra paragraf
        """)
        XCTAssertEqual(b, [
            .table(header: ["Komut", "Ne yapar"], rows: [["`clc`", "temizler"], ["a | b", "iki"]]),
            .paragraph("sonra paragraf"),
        ])
    }

    func testTableWithoutHeaderAndUnclosedCode() {
        XCTAssertEqual(MarkdownBlocks.parse("| a | b |\n| c | d |"), [.table(header: nil, rows: [["a", "b"], ["c", "d"]])])
        XCTAssertEqual(MarkdownBlocks.parse("```\nkod"), [.code("kod")])
        XCTAssertEqual(MarkdownBlocks.parse(""), [])
    }

    func testPlainPreview() {
        XCTAssertEqual(MarkdownBlocks.plain("# Başlık\n\n- **bir**\n- `iki`"), "Başlık bir iki")
        XCTAssertEqual(MarkdownBlocks.plain(String(repeating: "a", count: 200), limit: 10), "aaaaaaaaaa…")
    }
}

/// API.md v1.2 — Bağlamlı Sor.
final class AskContextTests: XCTestCase {
    func json(_ v: some Encodable) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: DefterJSON.encoder.encode(v)) as! [String: Any]
    }

    func testRequestEncodingMatchesContract() throws {
        let req = AskRequest(question: "Bu kitabı ne zaman okumaya başlamıştım?", day: "2026-11-19",
                             context: [.note("kitaplar:83e921bcafe4", title: "X"), .collection("kitaplar", title: "Kitaplar"),
                                       .day("2026-11-18", title: "18 Kasım"), .home],
                             model: "opus",
                             history: [AskHistoryItem(role: .user, text: "a"), AskHistoryItem(role: .assistant, text: "b")])
        let o = try json(req)
        let ctx = try XCTUnwrap(o["context"] as? [[String: Any]])
        XCTAssertEqual(ctx[0] as NSDictionary, ["kind": "note", "ref": "kitaplar:83e921bcafe4"])
        XCTAssertEqual(ctx[1] as NSDictionary, ["kind": "collection", "key": "kitaplar"])
        XCTAssertEqual(ctx[2] as NSDictionary, ["kind": "day", "day": "2026-11-18"])
        XCTAssertEqual(ctx[3] as NSDictionary, ["kind": "home"])
        XCTAssertEqual(o["model"] as? String, "opus")
        XCTAssertEqual((o["history"] as? [[String: String]])?.map { $0["role"]! }, ["user", "assistant"])

        // context nil → anahtar yok (eski davranış); [] → boş liste gider.
        let old = try json(AskRequest(question: "q", day: nil, context: nil, model: nil, history: []))
        XCTAssertEqual(Set(old.keys), ["question"])
        let empty = try json(AskRequest(question: "q", day: nil, context: [], model: nil, history: []))
        XCTAssertEqual((empty["context"] as? [Any])?.count, 0)
    }

    func testModelsAndResponse() throws {
        let m = try DefterJSON.decoder.decode(AskModelsResponse.self, from: Data("""
        {"models": [{"id": "opus", "label": "Opus 5.5"}, {"id": "sonnet", "label": "Sonnet 5.5"},
        {"id": "haiku", "label": "Haiku 5.5"}], "default": "opus"}
        """.utf8))
        XCTAssertEqual(m.models.map(\.id), ["opus", "sonnet", "haiku"])
        XCTAssertEqual(m.default, "opus")
        let r = try DefterJSON.decoder.decode(AskResponse.self, from: Data("""
        {"answer": "…", "sources": [{"kind": "collection", "ref": "kitaplar", "title": "Kitaplar", "collection": "kitaplar", "day": null},
        {"kind": "day", "ref": "gun:2026-11-18", "title": "18 Kasım", "collection": null, "day": "2026-11-18"},
        {"kind": "weird", "ref": "x", "title": "x"}], "engine": "claude", "model": "opus"}
        """.utf8))
        XCTAssertEqual(r.sources.map(\.kind), [.collection, .day, .note])
        XCTAssertEqual(r.sources[1].day, "2026-11-18")
        XCTAssertEqual(r.model, "opus")
    }

    @MainActor
    func testSessionHistoryAndContext() async throws {
        let s = AskSession(usesContext: true)
        s.context = [.home]
        for i in 0..<5 {
            s.messages.append(AskMessage(role: .osman, text: "s\(i)"))
            s.messages.append(AskMessage(role: .ikarus, text: "c\(i)"))
        }
        s.messages.append(AskMessage(role: .error, text: "hata"))
        let req = s.request("yeni", day: "2026-11-19", model: "opus")
        XCTAssertEqual(req.history.count, 6, "en çok son 6 mesaj")
        XCTAssertEqual(req.history.last?.text, "c4")
        XCTAssertEqual(req.context?.count, 1)
        XCTAssertEqual(AskSession(usesContext: false).request("q", day: "d", model: nil).context?.count, 0, "sekme: context []")

        let api = try DemoAPI(today: "2026-11-19")
        s.context = [.note(DemoNotes.ref("kitaplar", title: "Ulysses", path: []), title: "Ulysses")]
        s.messages = []
        s.send("Bu kitap nasıl?", api: api, model: "opus", day: "2026-11-19")
        XCTAssertTrue(s.asking)
        for _ in 0..<50 where s.asking { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertFalse(s.asking)
        let answer = try XCTUnwrap(s.messages.last)
        XCTAssertEqual(answer.role, .ikarus)
        XCTAssertEqual(answer.sources.first?.title, "Ulysses")

        s.send("ikinci", api: api, model: "opus", day: "2026-11-19")
        s.cancel()
        XCTAssertFalse(s.asking)
        XCTAssertEqual(s.messages.last?.text, "Durduruldu.")
    }
}

/// Tablo koleksiyonu düzeni: Notion'daki sütunlar satırda görünür (Osman, 19 Kas: "ne platformlar var ne puanlar").
final class CollectionLayoutTests: XCTestCase {
    let filmCols = ["Film", "Yıl", "Durum", "Puanım (10)", "Yönetmen", "Tür", "Platformlar"]

    func item(_ t: String, _ f: [String: String]) -> NoteItem {
        var n = NoteFields(); n.values = f
        return NoteItem(ref: "filmler:\(t)", title: t, fields: n)
    }

    func testFilmColumnsRoles() {
        let l = CollectionLayout(columns: filmCols)
        XCTAssertEqual(l.rating, "Puanım (10)")
        XCTAssertEqual(l.status, "Durum")
        XCTAssertEqual(l.tags, ["Tür", "Platformlar"])
        XCTAssertEqual(l.meta, ["Yıl", "Yönetmen"])
        let f = item("12 Angry Men", ["Yıl": "1957", "Yönetmen": "Sidney Lumet", "Platformlar": "MUBI, Netflix", "Puanım (10)": "10"]).fields
        XCTAssertEqual(l.metaLine(f), "1957 · Sidney Lumet")
        XCTAssertEqual(l.tagValues(f), ["MUBI", "Netflix"])
        XCTAssertEqual(l.ratingValue(f), 10)
    }

    func testBookAndPoemColumns() {
        let k = CollectionLayout(columns: ["Kitaplar", "Yazar", "Tür", "Durum", "Dil", "Sayfa Sayısı", "Tarihler"])
        XCTAssertNil(k.rating); XCTAssertEqual(k.status, "Durum")
        XCTAssertEqual(k.meta, ["Yazar", "Dil", "Sayfa Sayısı"])
        let s = CollectionLayout(columns: ["Şiir", "Yazar", "Yıl", "Tarih Türü", "Kaynak"])
        XCTAssertFalse(s.meta.contains("Kaynak"))
        XCTAssertEqual(s.yearColumn, "Yıl")
    }

    func testSortByRatingKeepsUnratedLastAndStable() {
        let l = CollectionLayout(columns: filmCols)
        let items = [item("A", [:]), item("B", ["Puanım (10)": "8"]), item("C", ["Puanım (10)": "10"]), item("D", ["Puanım (10)": "8"])]
        XCTAssertEqual(l.sorted(items, by: .rating).map(\.title), ["C", "B", "D", "A"])
        XCTAssertEqual(l.sorts, [.natural, .rating, .year, .title])
        let tr = [item("Zebra", [:]), item("İnce", [:]), item("Ilık", [:])]
        XCTAssertEqual(l.sorted(tr, by: .title).map(\.title), ["Ilık", "İnce", "Zebra"])
    }

    func testPlatformFilter() {
        let l = CollectionLayout(columns: filmCols)
        let items = [item("A", ["Platformlar": "MUBI, Netflix"]), item("B", ["Platformlar": "Netflix"]), item("C", [:])]
        XCTAssertEqual(l.values(of: "Platformlar", in: items), ["Netflix", "MUBI"])
        XCTAssertEqual(l.filter(items, column: "Platformlar", anyOf: ["MUBI"]).map(\.title), ["A"])
        XCTAssertEqual(l.filter(items, column: "Platformlar", anyOf: ["MUBI", "Netflix"]).map(\.title), ["A", "B"])
        XCTAssertEqual(l.filter(items, column: "Platformlar", anyOf: []).count, 3)
    }
}
