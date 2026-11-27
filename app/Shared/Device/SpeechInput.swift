#if os(iOS)
import Foundation
import Speech
import AVFoundation
import Observation

/// Kısa sesli soru: konuşmayı metne çevirip alana yazar; gönderimi Osman yapar.
/// tr-TR; cihaz içi tanıma varsa ses cihazdan çıkmaz.
@MainActor
@Observable
final class SpeechInput {
    private(set) var listening = false
    var error: String?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "tr-TR"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func toggle(onText: @escaping (String) -> Void) async {
        if listening { stop(); return }
        guard await authorize() else { error = "Konuşma tanıma ya da mikrofon izni yok."; return }
        guard let recognizer, recognizer.isAvailable else { error = "Türkçe konuşma tanıma şu an kullanılamıyor."; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
            let input = engine.inputNode
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buf, _ in
                req.append(buf)
            }
            engine.prepare()
            try engine.start()
            request = req
            listening = true
            task = recognizer.recognitionTask(with: req) { [weak self] result, err in
                let text = result?.bestTranscription.formattedString
                let done = err != nil || (result?.isFinal ?? false)
                Task { @MainActor in
                    if let text { onText(text) }
                    if done { self?.stop() }
                }
            }
        } catch {
            self.error = "Dinleme başlatılamadı: \(error.localizedDescription)"
            stop()
        }
    }

    func stop() {
        guard listening || request != nil else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        request = nil; task = nil
        listening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func authorize() async -> Bool {
        let speech: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }
}
#endif
