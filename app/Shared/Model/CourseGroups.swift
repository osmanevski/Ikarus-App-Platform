import Foundation

/// Ders Notları: ders sayfaları (sunucu PDF sayısını yalnız ders sayfasına koyar) ve her dersin
/// notları (notun alt satırı dersin adıdır). Hiçbir derse bağlı olmayanlar `rest`'te. Mac ve telefon ortak.
public struct CourseGroups: Sendable {
    public struct Course: Identifiable, Sendable {
        public var page: NoteItem
        public var notes: [NoteItem]
        public var id: String { page.ref }
    }

    public var courses: [Course]
    public var rest: [NoteItem]

    public init(_ items: [NoteItem]) {
        let pages = items.filter { $0.pdfCount != nil }
        var used = Set(pages.map(\.ref))
        courses = pages.map { p in
            let notes = items.filter { n in !used.contains(n.ref) && (n.subtitle == p.title || n.subtitle == p.displayTitle) }
            used.formUnion(notes.map(\.ref))
            return Course(page: p, notes: notes)
        }
        rest = items.filter { !used.contains($0.ref) }
    }

    /// "Kontrol Sistemleri — Ezber Notu" → "Ezber Notu": kartın içinde ders adı tekrar etmez.
    public static func shortTitle(_ note: NoteItem, course: NoteItem) -> String {
        let t = note.displayTitle
        for sep in [" — ", " – ", " - ", ": "] {
            let prefix = course.displayTitle + sep
            if t.hasPrefix(prefix) {
                let rest = String(t.dropFirst(prefix.count))
                return rest.prefix(1).uppercased() + rest.dropFirst()
            }
        }
        return t
    }

    /// "2 not · 1 PDF"
    public static func counts(_ c: Course) -> String {
        var parts: [String] = []
        if !c.notes.isEmpty { parts.append("\(c.notes.count) not") }
        if let p = c.page.pdfCount, p > 0 { parts.append("\(p) PDF") }
        return parts.joined(separator: " · ")
    }
}
