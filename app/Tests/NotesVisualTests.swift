import XCTest

/// API.md v1.6: Notion simgesi, kutucuk rengi ve kapak; eski sunucu cevabı da çözülür.
final class NotesVisualTests: XCTestCase {
    func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try DefterJSON.decoder.decode(t, from: Data(json.utf8))
    }

    func testHomeV16Fields() throws {
        let h = try decode(HomeResponse.self, """
        {"continue": [{"title": "🗺️ Moda", "collection": "arastirmalar", "ref": "arastirmalar:0123456789ab", "emoji": "🗺️"}],
         "collections": [{"key": "kitaplar", "label": "Kitaplar", "icon": "books.vertical", "count": 3,
                          "emoji": "📚", "color": "blue", "cover": "0123456789abcdef"}],
         "links": [], "archive": [], "cover": "fedcba9876543210"}
        """)
        XCTAssertEqual(h.cover, "fedcba9876543210")
        XCTAssertEqual(h.collections.first?.emoji, "📚")
        XCTAssertEqual(h.collections.first?.color, "blue")
        XCTAssertEqual(h.collections.first?.cover, "0123456789abcdef")
        XCTAssertEqual(h.continue.first?.emoji, "🗺️")
        // v1.5 sunucusu: alanlar yok → nil.
        let old = try decode(CollectionCard.self, #"{"key": "k", "label": "K", "icon": "film", "count": 1}"#)
        XCTAssertNil(old.emoji); XCTAssertNil(old.color); XCTAssertNil(old.cover)
    }

    func testItemAndNoteDisplayTitle() throws {
        let i = try decode(NoteItem.self, #"{"ref": "a:0123456789ab", "title": "🗺️ Moda 1951", "emoji": "🗺️"}"#)
        XCTAssertEqual(i.displayTitle, "Moda 1951")
        let course = try decode(NoteItem.self, #"{"ref": "ders:0123456789ab", "title": "Kontrol Sistemleri", "emoji": "🎛️"}"#)
        XCTAssertEqual(course.displayTitle, "Kontrol Sistemleri", "simge başlıkta yoksa başlık aynen kalır")
        let n = try decode(Note.self, #"{"ref": "a:0123456789ab", "title": "📓 Kişisel", "emoji": "📓", "cover": "0123456789abcdef"}"#)
        XCTAssertEqual(n.displayTitle, "Kişisel")
        XCTAssertEqual(n.cover, "0123456789abcdef")
        XCTAssertEqual(NoteIcon.strip("🎓", "🎓"), "🎓", "yalnız simgeden oluşan başlık boşalmaz")
    }

    func testLeadingEmoji() {
        XCTAssertEqual(NoteIcon.leading("🗺️ Moda"), "🗺️")
        XCTAssertEqual(NoteIcon.leading("📓 Kişisel"), "📓")
        XCTAssertNil(NoteIcon.leading("1984"))
        XCTAssertNil(NoteIcon.leading("Kişisel"))
        XCTAssertNil(NoteIcon.leading("🎓Ders"))
    }

    func testDemoVisuals() async throws {
        let api = try DemoAPI(today: "2026-11-19")
        let home = try await api.home()
        XCTAssertNotNil(home.cover)
        XCTAssertTrue(home.collections.allSatisfy { $0.emoji != nil && $0.color != nil })
        XCTAssertEqual(Set(home.collections.map(\.color)).count, 6, "altı kutucuk altı ayrı renk")
        let data = try await api.coverImage(id: home.cover!)
        XCTAssertNotNil(CoverCacheProbe.decodes(data))
        let ders = try await api.collection("ders", q: nil, status: nil)
        XCTAssertEqual(ders.items.first { $0.title == "Kontrol Sistemleri" }?.emoji, "🎛️")
    }
}

/// Test hedefi UI katmanını derlemez; görselin çözülebildiğini ImageIO ile denetler.
import ImageIO
enum CoverCacheProbe {
    static func decodes(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}
