import SwiftUI

/// Ders Notları: her ders bir kart; kartta dersin notları ve PDF sayısı. Başlığa tıklamak ders
/// sayfasını, nota tıklamak notu açar. Hiçbir derse bağlı olmayan sayfalar altta liste olarak.
struct MacCourseGrid: View {
    @Environment(MacNav.self) private var nav
    var key: String
    var items: [NoteItem]
    var actions: (NoteItem) -> AnyView

    typealias Course = CourseGroups.Course
    var grouped: CourseGroups { CourseGroups(items) }

    var body: some View {
        let g = grouped
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                if !g.courses.isEmpty {
                    let slots = max(1, g.courses.map(\.notes.count).max() ?? 1)
                    EqualRowsGrid(items: g.courses, minWidth: 280) { MacCourseCard(key: key, course: $0, slots: slots, actions: actions) }
                }
                if !g.rest.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        if !g.courses.isEmpty {
                            Text("Diğer").font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                        }
                        NotionPageList(key: key, items: g.rest, onNew: nil, actions: actions, scrolls: false)
                    }
                }
            }
            .padding(2)
            .padding(.top, Theme.Space.s)
            .padding(.bottom, Theme.Space.xl)
        }
    }
}

struct MacCourseCard: View {
    @Environment(MacNav.self) private var nav
    var key: String
    var course: MacCourseGrid.Course
    /// Bütün kartlar en çok notu olan ders kadar satır yeri ayırır (kartlar eş boyda).
    var slots = 1
    var actions: (NoteItem) -> AnyView

    var page: NoteItem { course.page }

    func shortTitle(_ n: NoteItem) -> String { CourseGroups.shortTitle(n, course: page) }
    var counts: String { CourseGroups.counts(course) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Button { nav.openNote(page.ref, collection: key) } label: {
                HStack(alignment: .top, spacing: Theme.Space.s) {
                    PageIcon(emoji: page.emoji, symbol: "graduationcap")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(page.displayTitle).font(Theme.ui.weight(.semibold)).foregroundStyle(Theme.ink)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        Text([page.subtitle, counts.isEmpty ? nil : counts].compactMap { $0 }.joined(separator: " · "))
                            .font(Theme.meta).foregroundStyle(Theme.inkFaint).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { actions(page) }

            Rectangle().fill(Theme.rule).frame(height: Theme.hairline)
            if course.notes.isEmpty {
                Text("Henüz not yok").font(Theme.ui).foregroundStyle(Theme.inkFaint)
                    .padding(.vertical, 5).padding(.horizontal, Theme.Space.xs)
                ForEach(0..<max(0, slots - 1), id: \.self) { _ in
                    Text(" ").font(Theme.ui).padding(.vertical, 5).hidden()
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(course.notes) { n in
                        Button { nav.openNote(n.ref, collection: key) } label: {
                            HStack(spacing: Theme.Space.s) {
                                Image(systemName: "doc.text").font(Theme.meta).foregroundStyle(Theme.inkFaint)
                                Text(shortTitle(n)).font(Theme.ui).foregroundStyle(Theme.ink2).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 5)
                            .padding(.horizontal, Theme.Space.xs)
                            .background(nav.noteRef == n.ref ? Theme.accentSoft.opacity(0.6) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(NotionRowStyle())
                        .contextMenu { actions(n) }
                    }
                    ForEach(0..<max(0, slots - course.notes.count), id: \.self) { _ in
                        Text(" ").font(Theme.ui).padding(.vertical, 5).hidden()
                    }
                }
            }
        }
        .padding(Theme.cardPad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .strokeBorder(nav.noteRef == page.ref ? Theme.accent : Color.clear, lineWidth: 1.5)
        }
    }
}
