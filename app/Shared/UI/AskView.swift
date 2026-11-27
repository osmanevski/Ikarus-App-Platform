import SwiftUI

/// İkarus sekmesi: bağlamsız (tüm vault) sohbet. Çubuktaki ile aynı bileşenler.
struct AskView: View {
    @Environment(AppModel.self) private var model

    private let suggestions = ["Bugün nerelerdeydim?", "Bu hafta neler okudum?", "Geçen ay en çok nerede vakit geçirdim?"]

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.askPath) {
            VStack(spacing: 0) {
                PageHeader(eyebrow: model.askModelLabel, title: "İkarus")
                    .padding(.horizontal, Theme.edge)
                    .readableWidth()
                AskConversationView(session: model.tabAsk, fromTab: true, suggestions: suggestions)
                    .overlay {
                        // Boş sohbet: sakin bir karşılama; öneriler kompozitörün üstünde.
                        if model.tabAsk.messages.isEmpty {
                            VStack(spacing: Theme.Space.m) {
                                IkarusWing(size: 36).foregroundStyle(Theme.freeFaint)
                                Text("Ne sormak istersin?").font(Theme.f(.title3).weight(.semibold)).foregroundStyle(Theme.ink)
                            }
                            .padding(.bottom, 120)
                            .allowsHitTesting(false)
                        }
                    }
            }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    AskComposer(session: model.tabAsk, showContext: false,
                                onSend: { model.sendTab(model.tabAsk.draft) })
                        .padding(.horizontal, Theme.Space.m)
                        .padding(.bottom, Theme.Space.s)
                        .readableWidth()
                }
                .screenBackground()
                .pageBar("İkarus")
                .toolbar {
                    if !model.tabAsk.messages.isEmpty {
                        ToolbarItem(placement: .primaryAction) {
                            Button { model.newConversation(model.tabAsk) } label: { Image(systemName: "square.and.pencil") }
                                .accessibilityLabel("Yeni sohbet")
                        }
                    }
                }
                .navigationDestination(for: NotesRoute.self) { NotesRouteView(route: $0) }
        }
    }
}

struct MessageView: View {
    @Environment(AppModel.self) private var model
    var message: AskMessage
    var fromTab: Bool
    /// İş kartlarının durumu bu sohbette tutulur.
    var session: AskSession? = nil

    var body: some View {
        switch message.role {
        case .osman:
            // Mesajlaşma alışkanlığı: soru sağda, vurgunun yumuşak tonunda; cevap solda kartta.
            Text(message.text)
                .journalText()
                .padding(.horizontal, Theme.cardPad)
                .padding(.vertical, Theme.Space.s + 2)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.sunk))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, Theme.Space.xxl)
        case .ikarus:
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                MarkdownView(source: message.text, machine: true)
                #if os(iOS)
                // İkarus'un hazırladığı işler (21 Kas): onay kartı, "Ekle" deyince cihazda yazılır.
                if let session {
                    ForEach(message.actions.filter { $0.state != .dismissed }) { PhoneActionCard(proposed: $0, session: session) }
                }
                #endif
                if !message.sources.isEmpty {
                    FlowLayout {
                        ForEach(message.sources, id: \.self) { s in
                            Button { Task { await model.open(s, fromTab: fromTab) } } label: {
                                Chip(text: s.title, accent: true, symbol: symbol(s.kind))
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Kaynağa git")
                        }
                    }
                }
            }
            // Notion gibi: cevap kutusuz, sayfanın üstünde serbest metin (21 Kas).
            .padding(.top, Theme.Space.xs)
        case .error:
            Label(message.text, systemImage: "exclamationmark.triangle")
                .font(Theme.ui).foregroundStyle(Theme.ink)
                .cardPadded()
        }
    }

    func symbol(_ k: AskSource.Kind) -> String {
        switch k {
        case .entry: "waveform"
        case .day: "calendar"
        case .note: "doc.text"
        case .collection: "square.grid.2x2"
        }
    }
}
