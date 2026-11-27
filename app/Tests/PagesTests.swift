import XCTest

/// Notion katmanının saf mantığı: [[bağlantı]] çözümü, geri bağlantılar, çakışma özeti, pano.
final class PagesTests: XCTestCase {
    let hedef = NoteLink(ref: "kisisel:aaaaaaaaaaaa", title: "Hedefler", collection: "kisisel")
    let plan = NoteLink(ref: "kisisel:bbbbbbbbbbbb", title: "🗓️ Haftalık plan", collection: "kisisel")

    func testLinksResolveAndFallBackToText() {
        let idx = PageLinks.Index([(hedef, ""), (plan, "")])
        let out = idx.linked("Bkz. [[Hedefler]], [[Kişisel/haftalık plan|plan]] ve [[Olmayan]].")
        XCTAssertEqual(out, "Bkz. [Hedefler](ikarus://not/kisisel:aaaaaaaaaaaa?k=kisisel), "
                       + "[plan](ikarus://not/kisisel:bbbbbbbbbbbb?k=kisisel) ve Olmayan.")
    }

    func testBacklinksOncePerSourceAndNotSelf() {
        let page = NoteLink(ref: "sayfalar:cccccccccccc", title: "Okuma", collection: "kisisel")
        let idx = PageLinks.Index([(hedef, "[[Hedefler]] kendine"), (page, "[[Hedefler]] iki kez [[hedefler]]")])
        XCTAssertEqual(idx.backlinks[hedef.ref], [page])
    }

    func testTargetFromURL() throws {
        let t = try XCTUnwrap(PageLinks.target(from: XCTUnwrap(URL(string: "ikarus://not/sayfalar:0123456789ab?k=arsiv"))))
        XCTAssertEqual(t.ref, "sayfalar:0123456789ab")
        XCTAssertEqual(t.collection, "arsiv")
        XCTAssertNil(PageLinks.target(from: try XCTUnwrap(URL(string: "https://example.com/x"))))
    }

    func testBodyHashMatchesServer() {
        // server/defter/sayfalar.py: sha1(body.strip("\n"))[:16]
        XCTAssertEqual(PageLinks.bodyHash("\nİlk satır.\n"), PageLinks.bodyHash("İlk satır."))
        XCTAssertEqual(PageLinks.bodyHash("İlk satır.").count, 16)
        XCTAssertNotEqual(PageLinks.bodyHash("a"), PageLinks.bodyHash("b"))
    }

    func testBoardLanesFollowOptionsThenSeenThenEmpty() {
        func item(_ t: String, _ d: String?) -> NoteItem {
            let f = NoteFields(d.map { ["Durum": $0] } ?? [:])
            return NoteItem(ref: "kitaplar:\(t)", title: t, fields: f)
        }
        let lanes = CollectionBoard.lanes([item("a", "Okundu"), item("b", nil), item("c", "Yarım"), item("d", "Okundu")],
                                          column: "Durum", options: ["Planlandı", "Okunuyor", "Okundu"])
        XCTAssertEqual(lanes.map(\.title), ["Planlandı", "Okunuyor", "Okundu", "Yarım", CollectionBoard.emptyTitle])
        XCTAssertEqual(lanes[2].items.map(\.title), ["a", "d"])
        XCTAssertNil(lanes.last?.value)
    }

    func testDemoPagesCreateEditConflict() async throws {
        let api = try DemoAPI(today: "2026-11-20")
        let col = try await api.collection("kisisel", q: nil, status: nil)
        XCTAssertTrue(col.pages)
        let n = try await api.createItem(PageLinks.pagesKey, CollectionItemEdit(
            title: "Deneme", data: ["koleksiyon": .text("kisisel")], bodyMd: "Bağ [[Ulysses]]"))
        XCTAssertTrue(n.isPage)
        XCTAssertTrue(n.bodyMd.contains("ikarus://not/kitaplar:"))
        let base = try XCTUnwrap(n.bodyHash)
        _ = try await api.patchItem(PageLinks.pagesKey, ref: n.ref, CollectionItemEdit(bodyMd: "İkinci", baseHash: base))
        do {
            _ = try await api.patchItem(PageLinks.pagesKey, ref: n.ref, CollectionItemEdit(bodyMd: "Eski", baseHash: base))
            XCTFail("çakışma beklenirdi")
        } catch let e as APIError { XCTAssertTrue(e.isConflict) }
    }
}
