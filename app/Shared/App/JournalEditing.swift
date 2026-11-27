import Foundation
import Observation

/// Bir günün belgesini düzenler: yazdıkça kendiliğinden kaydeder (1,2 sn sessizlikten sonra),
/// sürüm çakışmasını yakalar. Yerel metin hiçbir durumda atılmaz.
@MainActor @Observable
public final class DocEditor {
    public enum State: Equatable { case clean, dirty, saving, saved, conflict(String), failed(String) }

    public let day: String
    public private(set) var text: String = ""
    public private(set) var state: State = .clean
    var baseVersion: Int?            // nil: sunucuda belge yok (ilk yazım 0 ile)
    private var serverText: String = ""
    private var saveTask: Task<Void, Never>?
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored let drafts: DraftStore

    init(day: String, model: AppModel, drafts: DraftStore) {
        self.day = day; self.model = model; self.drafts = drafts
        // Önceki oturumdan kalan, sunucuya ulaşmamış taslak varsa o kazanır.
        if let d = drafts.load(day) {
            text = d.text; baseVersion = d.baseVersion; state = .dirty
        }
    }

    public var isDirty: Bool {
        switch state { case .dirty, .saving, .failed: true; default: false }
    }

    /// Sunucudan gelen belgeyi alır; kullanıcı yazıyorsa onun metnine dokunmaz.
    func adopt(_ doc: DayDoc?) {
        let body = doc?.bodyMd ?? ""
        switch state {
        case .dirty, .saving, .conflict: return
        default:
            text = body; serverText = body
            baseVersion = doc?.version
        }
    }

    public func edit(_ new: String) {
        guard new != text else { return }
        text = new
        // Her değişiklik önce diske: bekleme içinde uygulama kapanırsa kaybolmasın.
        drafts.save(DocDraft(day: day, text: new, baseVersion: baseVersion, savedAt: Date()))
        if case .conflict = state { return }   // çakışmada otomatik yazma yok
        state = .dirty
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            await self?.save()
        }
    }

    /// Ekrandan çıkarken / "Bitti"de bekletmeden kaydeder.
    public func flush() async {
        saveTask?.cancel()
        switch state {
        case .dirty, .failed: await save()   // başarısız kayıt da yeniden denenir
        default: break
        }
    }

    func save() async {
        guard let api = model?.api else { state = .failed(APIError.notConfigured.localizedDescription); return }
        guard text != serverText else { state = .saved; drafts.remove(day); return }
        let sending = text
        state = .saving
        do {
            let doc = try await api.putDoc(day: day, body: sending, baseVersion: baseVersion ?? 0)
            serverText = doc.bodyMd; baseVersion = doc.version
            // Sunucu bu metni kabul etti: taslak yalnız metin değişmediyse silinir.
            if text == sending { drafts.remove(day) }
            state = (text == sending) ? .saved : .dirty
            if text != sending { await save() }
            model?.docSaved(doc)
        } catch let e as APIError where e.isConflict {
            state = .conflict("Bu gün başka yerde değişti. Senin metnin burada duruyor; sunucudakini yükleyip üstüne yazabilirsin.")
        } catch {
            state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// Çakışmada: sunucudaki son sürümü taban al, kendi metnini onun üstüne kaydet.
    public func overwriteServer() async {
        guard let api = model?.api else { return }
        if let d = try? await api.day(day) { baseVersion = d.doc?.version; serverText = d.doc?.bodyMd ?? "" }
        state = .dirty
        await save()
    }

    /// Çakışmada: kendi metnini bırak, sunucudakini al.
    public func discardLocal() async {
        drafts.remove(day)
        state = .clean
        await model?.load(day)
        adopt(model?.days[day]?.doc)
    }
}

public extension AppModel {
    @MainActor func docEditor(_ day: String) -> DocEditor {
        if let e = docEditors[day] { return e }
        let e = DocEditor(day: day, model: self, drafts: draftStore)
        e.adopt(days[day]?.doc)
        docEditors[day] = e
        return e
    }

    /// Açılışta: önceki oturumdan kalan taslakları editöre alıp sunucuya göndermeyi dener.
    @MainActor func restoreDrafts() async {
        for d in draftStore.all() { await docEditor(d.day).flush() }
    }

    /// Arka plana geçerken: bekleyen bütün günlük yazıları beklemeden gönderilir.
    @MainActor func flushDocEditors() async {
        for e in docEditors.values where e.isDirty { await e.flush() }
    }

    @MainActor internal func docSaved(_ doc: DayDoc) {
        if var d = days[doc.day] { d.doc = doc; setDay(d) }
    }

    /// Kart silme: hemen gider, bant "Geri al" sunar.
    @MainActor func deleteEntry(_ e: Entry) async {
        // Sunucuya hiç ulaşmamış kayıt: kuyruktan ve telefondaki sesiyle birlikte gider.
        if localEntries.contains(where: { $0.id == e.id }), await queue.discardUnsent(id: e.id) {
            await refreshLocal()
            banner = "Kayıt silindi"
            return
        }
        guard let api else { return }
        do {
            try await api.deleteEntry(id: e.id)
            await load(e.day)
            banner = "Kayıt silindi"
            bannerUndo = { [weak self] in
                try? await api.restoreEntry(id: e.id)
                await self?.load(e.day)
            }
        } catch {
            banner = "Silinemedi: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }

    /// Kart düzeltme: yazılı notta metin, seste döküm değişir (asıl ses aynı kalır).
    @MainActor func editEntry(_ e: Entry, to newBody: String) async -> Bool {
        guard let api else { banner = APIError.notConfigured.localizedDescription; return false }
        do {
            _ = try await api.patchEntry(id: e.id,
                                         text: e.kind == .text ? newBody : nil,
                                         transcript: e.kind == .voice ? newBody : nil)
            await load(e.day)
            banner = "Kayıt güncellendi"
            return true
        } catch {
            banner = "Kaydedilemedi: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            return false
        }
    }

    /// Gün silme: belge + kartlar. Bant "Geri al" sunar; sonrası sürümlerden ve yedekten döner.
    @MainActor func deleteDay(_ key: String) async {
        guard let api else { return }
        do {
            try await api.deleteDay(key)
            docEditors[key] = nil
            await load(key)
            await refreshJournalHead()
            banner = "\(DefterFormat.dayTitle(key)) silindi"
            bannerUndo = { [weak self] in
                _ = try? await api.restoreDay(key, version: nil)
                self?.docEditors[key] = nil
                await self?.load(key)
                await self?.refreshJournalHead()
            }
        } catch {
            banner = "Silinemedi: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }

    @MainActor func restoreVersion(_ key: String, _ version: Int) async {
        guard let api else { return }
        do {
            _ = try await api.restoreDay(key, version: version)
            docEditors[key] = nil
            await load(key)
            banner = "Önceki sürüme dönüldü"
        } catch {
            banner = "Dönülemedi: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }
}
