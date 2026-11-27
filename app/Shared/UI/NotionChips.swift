import SwiftUI

// Notion seçenek renkleri: Mac ve telefon ortak.

// MARK: - Seçenek renkleri (Notion'un çip paleti)

extension NotionColorName {
    /// Çip zemini (Notion açık/koyu temasıyla aynı tonlar).
    var fill: Color {
        switch self {
        case .default: Color(light: 0xE9E8E6, dark: 0x3A3A3A)
        case .gray: Color(light: 0xE3E2E0, dark: 0x5A5A5A)
        case .brown: Color(light: 0xEEE0DA, dark: 0x603B2C)
        case .orange: Color(light: 0xFADEC9, dark: 0x854C1D)
        case .yellow: Color(light: 0xFDECC8, dark: 0x89632A)
        case .green: Color(light: 0xDBEDDB, dark: 0x2B593F)
        case .blue: Color(light: 0xD3E5EF, dark: 0x28456C)
        case .purple: Color(light: 0xE8DEEE, dark: 0x492F64)
        case .pink: Color(light: 0xF5E0E9, dark: 0x69314C)
        case .red: Color(light: 0xFFE2DD, dark: 0x6E3630)
        }
    }
    /// Çip yazısı: zeminin koyu tonu (açık), neredeyse beyaz (koyu).
    var text: Color {
        switch self {
        case .default, .gray: Color(light: 0x32302C, dark: 0xF0EFED)
        case .brown: Color(light: 0x442A1E, dark: 0xF4EDE9)
        case .orange: Color(light: 0x49290E, dark: 0xFBEEE3)
        case .yellow: Color(light: 0x402C1B, dark: 0xFCF4E4)
        case .green: Color(light: 0x1C3829, dark: 0xE8F3EC)
        case .blue: Color(light: 0x183347, dark: 0xE6F0F7)
        case .purple: Color(light: 0x412454, dark: 0xF1EAF5)
        case .pink: Color(light: 0x4C2337, dark: 0xF8EAF0)
        case .red: Color(light: 0x5D1715, dark: 0xFCEBE8)
        }
    }
}

/// Tek seçenek değeri: kendi renginde küçük köşeli çip (Notion'un select/multi-select hapı).
struct OptionChip: View {
    var text: String
    var color: NotionColorName
    var body: some View {
        Text(text).font(Theme.caption).foregroundStyle(color.text).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color.fill))
    }
}

/// Renk tablosu olan bir sütun, değer olarak: tablo satırları şemayı taşımasın, her hücrede
/// arama yapılmasın diye tabloda bir kez kurulur (Filmler 700+ satır).
struct NotionChipColumn: Equatable {
    var multi: Bool
    var colors: [String: NotionColorName]

    func values(_ v: String) -> [String] {
        multi ? v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : [v]
    }
    func color(_ v: String) -> NotionColorName { colors[v] ?? .default }

    static func table(_ schema: [FieldSchema]) -> [String: NotionChipColumn] {
        var out: [String: NotionChipColumn] = [:]
        for f in schema where !f.colors.isEmpty {
            out[f.label] = NotionChipColumn(multi: f.type == .multi, colors: f.colors.mapValues { NotionColorName($0) })
        }
        return out
    }
}

/// Bir hücrenin renkli çipleri.
struct NotionChips: View {
    var values: [String]
    var column: NotionChipColumn
    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(values, id: \.self) { x in OptionChip(text: x, color: column.color(x)) }
        }
    }
}
