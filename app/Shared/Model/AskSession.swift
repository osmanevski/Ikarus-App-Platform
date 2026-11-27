import Foundation
import Observation

public struct AskMessage: Identifiable, Hashable, Sendable {
    public enum Role: Sendable { case osman, ikarus, error }
    public var id = UUID()
    public var role: Role
    public var text: String
    public var sources: [AskSource] = []
    /// İkarus'un önerdiği işler; her biri kartta Osman'ın onayını bekler.
    public var actions: [ProposedAction] = []
}

/// Sohbetteki bir eylem kartı: öneri + durumu. Onaydan önce düzenlenen alanlar burada tutulur.
public struct ProposedAction: Identifiable, Hashable, Sendable {
    public enum State: Hashable, Sendable { case pending, working, done(String), dismissed, failed(String) }
    public var action: IkarusAction
    public var state: State = .pending
    public var id: UUID { action.id }
    public init(_ action: IkarusAction, state: State = .pending) { self.action = action; self.state = state }
}

/// Bir "Sor" sohbeti (API.md v1.2). İkarus sekmesi ve her ekrandaki çubuk ayrı
/// oturum tutar; görünüm (sohbet + kompozitör) ikisinde aynıdır.
@MainActor
@Observable
public final class AskSession {
    public var messages: [AskMessage] = []
    public private(set) var asking = false
    /// Gönderilecek bağlam çipleri.
    public var context: [AskContextItem] = []
    /// false: bağlam çipi yok, `context: []` gider (İkarus sekmesi: tüm vault).
    public let usesContext: Bool
    public var draft = ""
    private var task: Task<Void, Never>?
    /// Sunucudaki açık süreç bu kimliğe bağlı; yeni sohbette yenilenir.
    public private(set) var conversationID = UUID().uuidString

    public init(usesContext: Bool) { self.usesContext = usesContext }

    /// Ara durum (araç çağrısı); cevap akmaya başlayınca silinir.
    public private(set) var status: String?
    /// Göstergedeki yazı.
    public var progressText: String { status ?? (thinking ? "Düşünüyor…" : "Yazıyor…") }
    /// Cevap henüz başlamadı (ilk kelime gelmedi).
    public var thinking: Bool { asking && messages.last?.role != .ikarus }
    /// Akan cevabın uzunluğu: görünüm aşağı kaysın diye izlenir.
    public var liveLength: Int { asking ? (messages.last?.text.count ?? 0) : 0 }

    /// Son 6 mesaj (hatalar hariç), sohbet sürekliliği için.
    func history() -> [AskHistoryItem] {
        let items = messages.compactMap { m -> AskHistoryItem? in
            switch m.role {
            case .osman: AskHistoryItem(role: .user, text: m.text)
            case .ikarus: AskHistoryItem(role: .assistant, text: m.text + Self.cardLines(m.actions))
            case .error: nil
            }
        }
        return Array(items.suffix(6))
    }

    /// Kartların gerçek sonucu İkarus'a geri döner (22 Kas, Osman "neden eklenmedi" dediğinde İkarus
    /// "göremiyorum" demişti): her kart bir "[Kart: …]" satırı olur.
    static func cardLines(_ actions: [ProposedAction]) -> String {
        guard !actions.isEmpty else { return "" }
        let lines = actions.map { p -> String in
            let what = "\(p.action.kind.rawValue) · \(p.action.title)"
            let result: String
            switch p.state {
            case .pending: result = "Osman henüz onaylamadı"
            case .working: result = "yazılıyor"
            case .done(let m): result = "tamam: \(m)"
            case .dismissed: result = "Osman vazgeçti"
            case .failed(let m): result = "HATA: \(m)"
            }
            return "[Kart: \(what) — \(result)]"
        }
        return "\n" + lines.joined(separator: "\n")
    }

    func request(_ q: String, day: String, model: String?) -> AskRequest {
        var r = AskRequest(question: q, day: day, context: usesContext ? context : [], model: model, history: history())
        r.conversation = conversationID
        return r
    }

    public func send(_ text: String, api: DefterAPI?, model: String?, day: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !asking else { return }
        let req = request(q, day: day, model: model)
        messages.append(AskMessage(role: .osman, text: q))
        draft = ""
        guard let api else {
            messages.append(AskMessage(role: .error, text: APIError.notConfigured.localizedDescription)); return
        }
        asking = true
        task = Task { [weak self] in
            // Ö5: cevap yazıldıkça aynı mesajın metni büyür; sonda temiz cevap, kaynaklar ve kartlar gelir.
            var live: UUID?
            do {
                for try await ev in api.askStream(req) {
                    guard let self, !Task.isCancelled else { return }
                    switch ev {
                    case .status(let t):
                        self.status = t
                    case .delta(let t):
                        self.status = nil
                        if let id = live, let i = self.messages.firstIndex(where: { $0.id == id }) {
                            self.messages[i].text += t
                        } else {
                            let m = AskMessage(role: .ikarus, text: t)
                            live = m.id
                            self.messages.append(m)
                        }
                    case .done(let r):
                        // Eylemler `actions` alanından; yoksa (eski sunucu) metindeki ikarus-eylem bloğundan.
                        let block = IkarusActionBlock.extract(r.answer)
                        let found = (r.actions?.isEmpty == false) ? (r.actions ?? []) : block.actions
                        let final = AskMessage(role: .ikarus, text: block.text, sources: r.sources,
                                               actions: found.map { ProposedAction($0) })
                        if let id = live, let i = self.messages.firstIndex(where: { $0.id == id }) {
                            self.messages[i].text = final.text
                            self.messages[i].sources = final.sources
                            self.messages[i].actions = final.actions
                        } else {
                            self.messages.append(final)
                        }
                    }
                }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self?.messages.append(AskMessage(role: .error, text: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
            }
            self?.status = nil
            self?.asking = false
        }
    }

    public func cancel() {
        task?.cancel(); task = nil
        if asking { asking = false; messages.append(AskMessage(role: .error, text: "Durduruldu.")) }
    }

    public func reset() { cancel(); messages = []; draft = ""; conversationID = UUID().uuidString }

    /// Komut paletinden ya da yerel öneriden doğrudan kart: sunucuya gitmeden İkarus sorar.
    public func propose(_ text: String, _ actions: [IkarusAction]) {
        messages.append(AskMessage(role: .ikarus, text: text, actions: actions.map { ProposedAction($0) }))
    }

    /// Kartın durumunu ve (onaydan önce) düzenlenen alanlarını günceller.
    public func update(_ id: UUID, _ change: (inout ProposedAction) -> Void) {
        for i in messages.indices {
            if let j = messages[i].actions.firstIndex(where: { $0.id == id }) {
                change(&messages[i].actions[j]); return
            }
        }
    }
}
