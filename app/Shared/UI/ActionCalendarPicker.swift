import SwiftUI

/// Olayın yazılacağı takvim: varsayılan Google "Kişisel"; liste ilk açılışta yüklenir (izin o an sorulur).
struct ActionCalendarPicker: View {
    @Binding var selection: String?
    @State private var calendars: [IkarusActions.CalendarChoice] = []

    var body: some View {
        Picker("Takvim", selection: Binding(get: { selection ?? calendars.first?.id ?? "" }, set: { selection = $0 })) {
            if calendars.isEmpty { Text("Kişisel (varsayılan)").tag("") }
            ForEach(calendars) { c in
                Text(c.title + " · " + c.source).tag(c.id)
            }
        }
        .task { if calendars.isEmpty { calendars = await IkarusActions.writableCalendars() } }
    }
}
