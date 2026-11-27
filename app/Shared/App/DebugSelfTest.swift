#if DEBUG
import Foundation
import AVFoundation

/// Yalnız geliştirme (`-selftest`): gerçek kipte kuyruğu yerel sunucuya karşı
/// uçtan uca dener — bir konum noktası, bir yazılı not, bir sesli kayıt (1 sn
/// sessiz AAC). Sonucu konsola `DEFTER-SELFTEST` önekiyle yazar.
@MainActor
enum DebugSelfTest {
    static func log(_ s: String) { print("DEFTER-SELFTEST \(s)") }

    static func run(_ m: AppModel) async {
        guard !m.demoMode else { log("demo kipte atlandı"); return }
        let now = Date()
        await m.queue.enqueue(points: [LocationPoint(ts: now, lat: 40.9862, lon: 29.0275, acc: 15, source: .manual)])
        try? await m.queue.enqueueEntry(meta: EntryMeta(createdAt: now, kind: .text, text: "Öz-test: yazılı not",
                                                        lat: 40.9862, lon: 29.0275, acc: 15), audioAt: nil)
        let voiceId = UUID().uuidString.lowercased()
        if let url = silentM4A(id: voiceId) {
            try? await m.queue.enqueueEntry(meta: EntryMeta(id: voiceId, createdAt: now, kind: .voice,
                                                            lat: 40.9862, lon: 29.0275, acc: 15, durationS: 1.0),
                                            audioAt: url)
        }
        let r1 = await m.queue.flush()
        log("flush1 points=\(r1.sentPoints) entries=\(r1.sentEntries) deleted=\(r1.deletedAudio) error=\(r1.error ?? "-")")
        for i in 0..<10 {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let r = await m.queue.flush()
            let s = await m.queue.snapshot()
            log("flush\(i + 2) deleted=\(r.deletedAudio) waiting=\(s.entries) awaitingAudio=\(s.awaitingAudio) error=\(r.error ?? "-")")
            if s.entries == 0 && s.awaitingAudio == 0 { break }
        }
        if let e = try? await m.api?.entry(id: voiceId) {
            log("voice status=\(e.status.rawValue) audio=\(e.audio?.state.rawValue ?? "nil") transcript=\(e.transcript ?? "nil")")
        }
        await m.refreshAll()
        let d = m.days[m.todayKey]
        log("today entries=\(d?.entries.count ?? -1) timeline=\(d?.timeline.count ?? -1) grid=\(d?.grid.count ?? -1) err=\(m.dayErrors[m.todayKey] ?? "-")")
        log("summaries=\(m.summaries.count) err=\(m.summariesError ?? "-")")
        await m.loadPlaces()
        log("places=\(m.places.count)")
        if let a = try? await m.api?.ask(question: "Bugün nerelerdeydim?", day: m.todayKey) {
            log("ask engine=\(a.engine ?? "?") sources=\(a.sources.count)")
        }
        log("bitti")
    }

    static func silentM4A(id: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(id).m4a")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1]
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
              let file = try? AVAudioFile(forWriting: url, settings: settings),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44_100) else { return nil }
        buf.frameLength = 44_100
        do { try file.write(from: buf) } catch { return nil }
        return url
    }
}
#endif
