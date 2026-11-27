import SwiftUI

/// İkarus bölmesi: bir bölüm değil, her çalışma alanının yanında açılan inspector sohbeti (⌥⌘I).
/// Üstte zamanı gelen öneri kartı (sabah / akşam), cevaplarda önerilen işlerin onay kartları.
/// Açık ekran (gün, koleksiyon, not) bağlam çipi olur; kaynak çipleri çalışma alanını oraya götürür,
/// sohbet açık kalır.
struct MacAskPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let session = model.barAsk
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Space.s) {
                Image("IkarusTab").renderingMode(.template).resizable().scaledToFit().frame(width: 20, height: 20).foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text("İkarus").font(Theme.sectionTitle).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { model.newConversation(session) } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.plain).foregroundStyle(Theme.free)
                    .disabled(session.messages.isEmpty)
                    .help("Yeni sohbet").accessibilityLabel("Yeni sohbet")
            }
            .font(Theme.f(.body).weight(.medium))
            .frame(height: 44)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.l) {
                        MacNudgeCard()
                        if session.messages.isEmpty { empty(session) }
                        ForEach(session.messages) { m in MacMessageView(message: m).id(m.id) }
                        if session.asking {
                            HStack(spacing: Theme.Space.s) {
                                ProgressView().controlSize(.small)
                                Text(session.progressText).font(Theme.meta).foregroundStyle(Theme.free)
                                Button("Durdur") { session.cancel() }.buttonStyle(.inlineLink)
                            }
                            .id("thinking")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)
                    .padding(.vertical, Theme.Space.s)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: session.liveLength / 80) {
                    if session.asking { proxy.scrollTo("thinking", anchor: .bottom) }
                }
                .onChange(of: session.messages.count) {
                    withAnimation(reduceMotion ? nil : .default) {
                        if session.asking { proxy.scrollTo("thinking", anchor: .bottom) }
                        else if let id = session.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
            }

            AskComposer(session: session, showContext: true, onSend: { send(session.draft) })
                .padding(.bottom, Theme.Space.l)
        }
        .padding(.horizontal, Theme.Space.l)
        .task {
            if let q = AppModel.arg("-macAskSend"), !Self.sentLaunchQuestion {
                Self.sentLaunchQuestion = true
                send(q)
            }
        }
    }

    /// Ekran görüntüsü ve deneme: `-macAskSend "<soru>"` bölme açılınca bir kez sorar.
    static var sentLaunchQuestion = false

    func send(_ text: String) {
        model.barAsk.send(text, api: model.api, model: model.askModel, day: model.todayKey)
    }

    /// Boş sohbet: açık ekrana göre birkaç hazır soru.
    @ViewBuilder func empty(_ session: AskSession) -> some View {
        Text("Açık ekran bağlam olur; günlüğüne, kayıtlarına ve notlarına bakarak cevaplar.")
            .font(Theme.ui).foregroundStyle(Theme.free)
            .fixedSize(horizontal: false, vertical: true)
        ForEach(suggestions, id: \.self) { s in
            Button { send(s) } label: {
                Text(s).font(Theme.ui).foregroundStyle(Theme.ink)
                    .padding(.horizontal, Theme.Space.m)
                    .frame(height: 32)
                    .cardSurface(Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    var suggestions: [String] {
        switch nav.context?.kind {
        case .day: ["Bu günü özetle", "Bu gün kimlerle görüştüm?", "Geçen hafta bugün ne yapmıştım?"]
        case .collection: ["Bu listeden sıradaki ne olsun?", "Bu listede en çok neyi sevmişim?"]
        case .note: ["Bu notu özetle", "Bu notla ilgili başka ne yazmışım?"]
        default: ["Bu hafta neler yaptım?", "En son hangi kitabı bitirdim?"]
        }
    }
}

/// Bölmedeki mesaj: soru sağda vurgunun yumuşak tonunda, cevap solda kartta; kaynaklar çip.
struct MacMessageView: View {
    @Environment(MacNav.self) private var nav
    var message: AskMessage

    var body: some View {
        switch message.role {
        case .osman:
            Text(message.text)
                .journalText()
                .textSelection(.enabled)
                .padding(.horizontal, Theme.cardPad)
                .padding(.vertical, Theme.Space.s + 2)
                .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.accentSoft))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, Theme.Space.xxl)
        case .ikarus:
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                MarkdownView(source: message.text, machine: true)
                if !message.sources.isEmpty {
                    FlowLayout {
                        ForEach(message.sources, id: \.self) { s in
                            Button { Task { await nav.open(s) } } label: {
                                Chip(text: s.title, accent: true, symbol: symbol(s.kind))
                            }
                            .buttonStyle(.plain)
                            .help("Kaynağı aç")
                        }
                    }
                }
                ForEach(message.actions) { MacActionCard(proposed: $0) }
            }
            .cardPadded()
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

// MARK: - Her yerde arama

/// Arama sonuçları üç sütunda yan yana: notlar, günlük, kayıtlar. Yazdıkça yenilenir.
struct MacSearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(MacNav.self) private var nav
    var query: String
    @State private var results: [SearchResult]?
    @State private var error: String?

    var body: some View {
        Group {
            if let error {
                NoticeView(title: "Arama yapılamadı", message: error, isError: true)
            } else if let results {
                HStack(alignment: .top, spacing: Theme.Space.xl - 4) {
                    column("Notlar", results.filter { $0.kind == .note })
                    column("Günlük", results.filter { $0.kind == .day })
                    column("Kayıtlar", results.filter { $0.kind == .entry })
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, Theme.edge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: query) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            guard let api = model.api else { error = APIError.notConfigured.localizedDescription; return }
            do {
                let r = try await api.search(query.trimmingCharacters(in: .whitespaces))
                guard !Task.isCancelled else { return }
                results = r; error = nil
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    func column(_ title: String, _ list: [SearchResult]) -> some View {
        MacColumn(title: title, trailing: { Text("\(list.count)").font(Theme.meta).foregroundStyle(Theme.free) }) {
            if list.isEmpty {
                Text("Sonuç yok").font(Theme.ui).foregroundStyle(Theme.free)
            }
            ForEach(list) { r in
                Button { nav.open(r) } label: {
                    SearchRow(result: r, collectionLabel: label(r)).card()
                }
                .buttonStyle(.plain)
            }
        }
    }

    func label(_ r: SearchResult) -> String? {
        switch r.kind {
        case .note: r.collection.flatMap { nav.label(for: $0) }
        case .day, .entry: r.day.map { DefterFormat.dayTitle($0) }
        }
    }
}
