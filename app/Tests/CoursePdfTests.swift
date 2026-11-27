import XCTest
import CoreGraphics

/// API.md v1.5: ders sayfasının PDF'leri, önbellek ve demo PDF.
final class CoursePdfTests: XCTestCase {
    func decode<T: Decodable>(_ t: T.Type, _ json: String) throws -> T {
        try DefterJSON.decoder.decode(t, from: Data(json.utf8))
    }

    func testNoteWithPdfs() throws {
        let n = try decode(Note.self, """
        {"ref": "ders:0123456789ab", "collection": "ders", "title": "Kontrol Sistemleri",
         "parent_path": ["2026-27 Güz"], "fields": {}, "body_md": "x", "source": "notion-aynasi",
         "pdfs": [{"id": "3f2a0000000000aa", "title": "Kontrol Ezber Notu",
                   "file": "Kontrol-Ezber-Notu-Telefon.pdf", "size": 412345,
                   "modified": "2026-11-07T06:15:00+00:00"}]}
        """)
        let p = try XCTUnwrap(n.pdfs.first)
        XCTAssertEqual(p.id, "3f2a0000000000aa")
        XCTAssertEqual(p.file, "Kontrol-Ezber-Notu-Telefon.pdf")
        XCTAssertEqual(p.modified, DefterJSON.parseDate("2026-11-07T06:15:00Z"))
        // Eski sunucu: alan yok → boş.
        let old = try decode(Note.self, #"{"ref": "ders:0123456789ab", "title": "A"}"#)
        XCTAssertTrue(old.pdfs.isEmpty)
    }

    func testCollectionItemPdfCount() throws {
        let c = try decode(CollectionResponse.self, """
        {"key": "ders", "label": "Ders Notları", "kind": "pages", "items": [
          {"ref": "ders:000000000001", "title": "Kontrol Sistemleri", "pdf_count": 2},
          {"ref": "ders:000000000002", "title": "Kontrol ezber notu"}]}
        """)
        XCTAssertEqual(c.items.map(\.pdfCount), [2, nil])
    }

    func testRequestPath() {
        let api = HTTPAPI(base: URL(string: "https://ornek.test/defter/")!, token: "t")
        let r = api.request("GET", "ders-pdf/3f2a0000000000aa")
        XCTAssertEqual(r.url?.absoluteString, "https://ornek.test/defter/v1/ders-pdf/3f2a0000000000aa")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer t")
    }

    func testCacheKeepsNameAndDropsOldVersions() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pdf-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = CoursePdfCache(root: root)
        var pdf = CoursePdf(id: "3f2a0000000000aa", title: "Ezber", file: "Kontrol-Ezber-Notu-Telefon.pdf",
                            size: 10, modified: Date(timeIntervalSince1970: 1_000))
        XCTAssertNil(cache.cached(pdf))
        let api = try DemoAPI(today: "2026-11-20")
        let first = try await cache.file(for: pdf, api: api)
        XCTAssertEqual(first.lastPathComponent, "Kontrol-Ezber-Notu-Telefon.pdf")
        XCTAssertEqual(cache.cached(pdf), first)
        // İkinci açılış indirmez: aynı dosya döner.
        let again = try await cache.file(for: pdf, api: api)
        XCTAssertEqual(again, first)
        // Sunucuda dosya değişti: yeni sürüm iner, eskisi silinir.
        pdf.size = 11; pdf.modified = Date(timeIntervalSince1970: 2_000)
        let second = try await cache.file(for: pdf, api: api)
        XCTAssertNotEqual(second.deletingLastPathComponent(), first.deletingLastPathComponent())
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        let dirs = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(dirs.count, 1)
    }

    func testUnsafeNamesStayInsideCache() {
        let p = CoursePdf(id: "../../x", title: "x", file: "../../etc/passwd", size: 1)
        XCTAssertEqual(CoursePdfCache.safe(p.id), "x")
        XCTAssertEqual(CoursePdfCache.fileName(p), "passwd.pdf")
        let hidden = CoursePdf(id: "ab", title: "x", file: ".gizli", size: 1)
        XCTAssertEqual(CoursePdfCache.fileName(hidden), "ab.pdf")
    }

    func testDemoPdfRenders() async throws {
        let api = try DemoAPI(today: "2026-11-20")
        let c = try await api.collection("ders", q: nil, status: nil)
        let item = try XCTUnwrap(c.items.first { ($0.pdfCount ?? 0) > 0 })
        let note = try await api.note(ref: item.ref)
        XCTAssertEqual(note.pdfs.count, item.pdfCount)
        let url = try await api.downloadCoursePdf(try XCTUnwrap(note.pdfs.first))
        defer { try? FileManager.default.removeItem(at: url) }
        let doc = try XCTUnwrap(CGPDFDocument(url as CFURL))
        XCTAssertEqual(doc.numberOfPages, 3)
    }
}
