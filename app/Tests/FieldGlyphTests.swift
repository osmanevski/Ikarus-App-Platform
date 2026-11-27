import XCTest

/// Notion tablosu sütun başlığındaki tür simgesi.
final class FieldGlyphTests: XCTestCase {
    func testInferredFromLayoutWithoutSchema() {
        let l = CollectionLayout(columns: ["Film", "Yıl", "Durum", "Puanım (10)", "Yönetmen", "Tür", "Platformlar", "Tarihler", "Sayfa Sayısı"])
        XCTAssertEqual(FieldGlyph.symbol(column: "Film", layout: l), FieldGlyph.title)
        XCTAssertEqual(FieldGlyph.symbol(column: "Yıl", layout: l), FieldGlyph.number)
        XCTAssertEqual(FieldGlyph.symbol(column: "Durum", layout: l), FieldGlyph.select)
        XCTAssertEqual(FieldGlyph.symbol(column: "Puanım (10)", layout: l), FieldGlyph.number)
        XCTAssertEqual(FieldGlyph.symbol(column: "Yönetmen", layout: l), FieldGlyph.text)
        XCTAssertEqual(FieldGlyph.symbol(column: "Platformlar", layout: l), FieldGlyph.multi)
        XCTAssertEqual(FieldGlyph.symbol(column: "Tarihler", layout: l), FieldGlyph.date)
        XCTAssertEqual(FieldGlyph.symbol(column: "Sayfa Sayısı", layout: l), FieldGlyph.number)
    }

    func testSchemaWins() {
        let l = CollectionLayout(columns: ["Kitaplar", "Tür", "Dil"])
        let schema = [FieldSchema(key: "tur", label: "Tür", type: .select), FieldSchema(key: "dil", label: "Dil", type: .select)]
        XCTAssertEqual(FieldGlyph.symbol(column: "Tür", layout: l, schema: schema), FieldGlyph.select)
        XCTAssertEqual(FieldGlyph.symbol(column: "Dil", layout: l, schema: schema), FieldGlyph.select)
    }
}
