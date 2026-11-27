import SwiftUI
#if os(iOS)
import LocalAuthentication

/// Face ID kilidi (26 Kas, Osman): açılışta ve uygulama bir dakikadan uzun arka planda kaldıysa
/// içerik Face ID (olmazsa telefon şifresi) ile açılır. Uygulama değiştiricide içerik görünmez.
/// Siri, widget ve Denetim Merkezi kaydı uygulamayı arka planda çalıştırır; kilit onları durdurmaz.
@MainActor @Observable
final class Kilit {
    static let shared = Kilit()
    static let key = "kilit.faceID"
    /// Kısa uygulama geçişlerinde (Fotoğraflar'a bakıp dönmek) yeniden sorulmaz.
    static let grace: TimeInterval = 60

    var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.key)
            if !enabled { locked = false }
        }
    }
    /// İçerik kapalı, kilit açılmayı bekliyor.
    private(set) var locked: Bool
    /// Uygulama değiştirici görüntüsü için geçici örtü (etkin değilken).
    private(set) var covered = false
    private(set) var hata: String?
    private var backgroundedAt: Date?
    private var asking = false

    init() {
        let on = UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true
        enabled = on
        locked = on
    }

    /// Cihazda Face ID / Touch ID / şifre var mı; yoksa kilit açılamaz, ayar gösterilmez.
    var available: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    var biometryName: String {
        let c = LAContext(); _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch c.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Şifre"
        }
    }

    func phase(_ p: ScenePhase) {
        guard enabled else { covered = false; return }
        switch p {
        case .background:
            if backgroundedAt == nil { backgroundedAt = Date() }
            covered = true
        case .inactive:
            // Face ID penceresi de uygulamayı .inactive yapar; o sırada örtü zaten kilit ekranı.
            if !asking { covered = true }
        case .active:
            covered = false
            if let t = backgroundedAt, Date().timeIntervalSince(t) > Self.grace { locked = true }
            backgroundedAt = nil
            if locked { Task { await unlock() } }
        @unknown default: break
        }
    }

    func unlock() async {
        guard locked, !asking, available else {
            if !available { locked = false }   // şifresi olmayan cihazda kilitli kalmasın
            return
        }
        asking = true; hata = nil
        defer { asking = false }
        let c = LAContext()
        c.localizedCancelTitle = "Vazgeç"
        do {
            if try await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "İkarus'u açmak için") {
                locked = false
            }
        } catch let e as LAError where e.code == .userCancel || e.code == .appCancel || e.code == .systemCancel {
            hata = nil
        } catch {
            hata = error.localizedDescription
        }
    }
}

/// Kilitliyken içeriğin üstündeki ekran; uygulama değiştiricide de bu görünür.
struct KilitEkrani: View {
    let kilit: Kilit
    var body: some View {
        ZStack {
            Theme.ground.ignoresSafeArea()
            VStack(spacing: Theme.Space.l) {
                Image("IkarusKanat").renderingMode(.template)
                    .resizable().scaledToFit().frame(width: 72, height: 72)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text("İkarus kilitli").font(.title2.weight(.semibold)).foregroundStyle(Theme.ink)
                if kilit.locked {
                    Button {
                        Task { await kilit.unlock() }
                    } label: {
                        Label("\(kilit.biometryName) ile aç", systemImage: kilit.biometryName == "Touch ID" ? "touchid" : "faceid")
                            .padding(.horizontal, Theme.Space.l).frame(minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    if let h = kilit.hata { Text(h).metaText().multilineTextAlignment(.center) }
                }
            }
            .padding(Theme.edge)
        }
        .accessibilityIdentifier("kilit-ekrani")
    }
}
#endif
