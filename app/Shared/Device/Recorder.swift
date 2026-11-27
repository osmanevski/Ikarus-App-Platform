import Foundation
import AVFoundation
import Observation

public struct Recording: Sendable {
    public var id: String
    public var url: URL
    public var startedAt: Date
    public var duration: TimeInterval
}

/// Sesli kayıt: AAC m4a, mono 44.1 kHz. Kayıt süresi ve seviye göstergesi yayınlar.
@MainActor
@Observable
public final class Recorder: NSObject {
    public private(set) var isRecording = false
    public private(set) var elapsed: TimeInterval = 0
    /// 0…1, ses seviyesi (dB'den doğrusala yaklaştırılmış).
    public private(set) var level: Double = 0
    public private(set) var lastError: String?

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var current: (id: String, url: URL, start: Date)?
    #if os(iOS)
    private var interruptionObserver: NSObjectProtocol?
    #endif

    /// Kayıt dışarıdan kesildiğinde (arama, başka uygulamanın sesi, Siri) o ana kadarki
    /// kayıtla çağrılır; kayıt kaybolmaz, normal kayıt gibi işlenir.
    public var onInterrupted: ((Recording?) -> Void)?

    let directory: URL

    public init(directory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("Kayit", isDirectory: true)) {
        self.directory = directory
        super.init()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard let raw, AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor in self?.interrupted() }
        }
        #endif
    }

    /// Kesinti başladı: sistem kaydı zaten duraklattı. Bekletmek yerine o ana kadarkini
    /// kapatıp teslim ederiz; kayıt "sürüyor" görünüp sessizce boş kalmaz.
    func interrupted() {
        guard isRecording else { return }
        let rec = stop()
        onInterrupted?(rec)
    }

    public func requestPermission() async -> Bool {
        #if os(iOS)
        return await AVAudioApplication.requestRecordPermission()
        #else
        return await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }

    /// `mixable`: arka plandan başlayan kayıt (Siri, Denetim Merkezi). iOS arka planda başka sesleri
    /// susturan oturumu açtırmıyor (26 Kas: her denemede "Session activation failed"); karışabilir
    /// oturuma izin veriyor.
    public func start(mixable: Bool = false) async -> Bool {
        guard !isRecording else { return true }
        lastError = nil
        guard await requestPermission() else {
            lastError = "Mikrofon izni yok. Ayarlar'dan İkarus'a mikrofon izni ver."
            return false
        }
        #if os(iOS)
        do {
            let s = AVAudioSession.sharedInstance()
            var opts: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothHFP]
            if mixable { opts.insert(.mixWithOthers) }
            try s.setCategory(.playAndRecord, mode: .default, options: opts)
            // Gelen arama bildirimi kaydı kesmesin; kesinti yalnız arama kabul edilirse olur.
            try? s.setPrefersNoInterruptionsFromSystemAlerts(true)
            try s.setActive(true)
        } catch {
            let ns = error as NSError
            lastError = "Ses oturumu açılamadı: \(error.localizedDescription) [\(ns.domain) \(ns.code)]"
            return false
        }
        #endif
        let id = UUID().uuidString.lowercased()
        let url = directory.appendingPathComponent("\(id).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        do {
            let r = try AVAudioRecorder(url: url, settings: settings)
            r.isMeteringEnabled = true
            guard r.record() else { lastError = "Kayıt başlatılamadı."; return false }
            recorder = r
        } catch {
            lastError = "Kayıt başlatılamadı: \(error.localizedDescription)"
            return false
        }
        current = (id, url, Date())
        isRecording = true
        elapsed = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        return true
    }

    private func tick() {
        guard let r = recorder, current != nil else { return }
        r.updateMeters()
        let db = Double(r.averagePower(forChannel: 0))          // -160…0
        let lin = pow(10, max(-60, db) / 20)                      // 0.001…1
        level = level * 0.6 + min(1, lin * 3) * 0.4
        // Duvar saati değil, gerçekten kaydedilen süre: kayıt durursa sayaç da durur.
        elapsed = r.currentTime
    }

    /// Kaydı bitirir. Çok kısa (< 0,7 sn) kayıtlar kaza sayılıp atılır.
    public func stop() -> Recording? {
        guard isRecording, let r = recorder, let c = current else { return nil }
        let duration = r.currentTime
        r.stop()
        timer?.invalidate(); timer = nil
        recorder = nil; current = nil
        isRecording = false; level = 0
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
        guard duration >= 0.7 else {
            try? FileManager.default.removeItem(at: c.url)
            return nil
        }
        return Recording(id: c.id, url: c.url, startedAt: c.start, duration: duration)
    }

    public func cancel() {
        guard let c = current else { return }
        _ = stop()
        try? FileManager.default.removeItem(at: c.url)
    }
}

/// Asıl sesi çalar: önce telefondaki kopya, yoksa sunucudan (Drive) indirilen.
@MainActor
@Observable
public final class AudioPlayer: NSObject, AVAudioPlayerDelegate {
    public private(set) var playingId: String?
    public private(set) var loadingId: String?
    public var message: String?
    private var player: AVAudioPlayer?

    public func toggle(id: String, local: URL?, api: DefterAPI) async {
        if playingId == id { stop(); return }
        stop()
        loadingId = id
        defer { loadingId = nil }
        do {
            let url: URL
            if let local { url = local } else { url = try await api.downloadAudio(id: id) }
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            #endif
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.play()
            player = p
            playingId = id
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func stop() {
        let wasPlaying = player != nil
        player?.stop(); player = nil; playingId = nil
        if wasPlaying { releaseSession() }
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.playingId = nil; self.player = nil; self.releaseSession() }
    }

    /// Çalma bitince ses oturumunu bırak: duraklattığımız müzik kaldığı yerden sürsün.
    private func releaseSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
