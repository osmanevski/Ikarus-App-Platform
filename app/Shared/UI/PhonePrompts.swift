#if os(iOS)
import SwiftUI

// Bugün'de İkarus'un soruları (21 Kas, Apple Günlük'ün önerileri): günün izlerinden en çok iki
// soru. Mikrofona basılı tutup sesle cevaplanır (soru günlüğe alıntı olarak girer, ses kaydı
// Akış'ta o anın durağının altına düşer) ya da kalemle günlüğe yazılır. Cevaplanan soru o gün
// bir daha çıkmaz.

struct PhonePrompts: View {
    @Environment(AppModel.self) private var model
    var day: Day
    @Binding var writing: Bool
    /// Kaç soru (Bugün'de Akış'ın sonunda tek soru; 22 Kas).
    var limit = 2
    @State private var answered: Set<String> = []

    var storeKey: String { "defter.sorular." + day.day }

    var prompts: [WritingPrompt] {
        WritingPrompts.build(day: day, today: model.todayKey, limit: 4).filter { !answered.contains($0.id) }.prefix(limit).map { $0 }
    }

    var body: some View {
        let list = prompts
        Group { if !list.isEmpty {
            PageSection("İkarus soruyor") {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, p in
                        if i > 0 { RowDivider() }
                        row(p)
                    }
                }
                .card()
            }
        } }
        .onAppear { answered = Set(UserDefaults.standard.stringArray(forKey: storeKey) ?? []) }
    }

    func row(_ p: WritingPrompt) -> some View {
        let rec = model.recorder
        return HStack(alignment: .center, spacing: Theme.Space.m) {
            Image(systemName: p.symbol).font(Theme.f(.callout)).foregroundStyle(Theme.accent)
                .frame(width: 22)
            Text(p.text).font(Theme.ui).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { write(p) } label: {
                Image(systemName: "square.and.pencil").font(Theme.f(.callout))
                    .foregroundStyle(Theme.ink2)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Theme.sunk))
            }
            .buttonStyle(.plain)
            .disabled(rec.isRecording)
            .accessibilityLabel("Günlüğe yazarak cevapla")
            HoldToRecord(label: { pressed in
                let live = pressed || rec.isRecording
                Image(systemName: rec.isRecording ? "waveform" : "mic.fill").font(Theme.f(.callout))
                    .foregroundStyle(live ? Theme.onRecord : Theme.onInk)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(live ? Theme.record : Theme.ink))
            }, onStart: { quote(p) })
        }
        .padding(.horizontal, Theme.cardPad)
        .padding(.vertical, Theme.Space.m)
    }

    /// Soru günlüğe alıntı olarak girer (Mac'teki öneriyle aynı biçim).
    func quote(_ p: WritingPrompt) {
        let ed = model.docEditor(day.day)
        ed.edit(WritingPrompts.insertion(p, into: ed.text))
        answered.insert(p.id)
        UserDefaults.standard.set(Array(answered), forKey: storeKey)
    }

    func write(_ p: WritingPrompt) {
        quote(p)
        writing = true
    }
}
#endif
