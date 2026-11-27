import Foundation

#if os(iOS)
import CoreMotion

/// iPhone hareket işlemcisinin kendi tuttuğu geçmişten (en çok 7 gün) son
/// gönderimden bu yana segmentler. Pil maliyeti yok; sensör zaten kayıt tutuyor.
@MainActor
public final class MotionService {
    private let manager = CMMotionActivityManager()
    private let defaultsKey = "motion.lastStart"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var isAvailable: Bool { CMMotionActivityManager.isActivityAvailable() }

    /// İzin istemini açar (CoreMotion ayrı bir istek API'si sunmaz; kısa bir sorgu açar).
    public func requestAccess() {
        guard isAvailable, CMMotionActivityManager.authorizationStatus() == .notDetermined else { return }
        let now = Date()
        manager.queryActivityStarting(from: now.addingTimeInterval(-60), to: now, to: .main) { _, _ in }
    }

    public var permissionTitle: String {
        guard isAvailable else { return "Bu cihazda yok" }
        switch CMMotionActivityManager.authorizationStatus() {
        case .authorized: return "Açık"
        case .denied: return "Kapalı"
        case .restricted: return "Kısıtlı"
        case .notDetermined: return "Sorulmadı"
        @unknown default: return "Bilinmiyor"
        }
    }

    /// Son gönderilen segmentin başından (yoksa 24 saat öncesinden) bugüne.
    /// Son, süren segment de gider; sunucu aynı start+type'ı sonra üzerine yazar.
    public func collect(now: Date = Date()) async -> [ActivitySegment] {
        // İzin sorulmadıysa sorgu sistem istemini açar; açılışta istem çıkmasın (HIG privacy).
        // İzin, konum izniyle birlikte bağlamında `requestAccess()` ile istenir.
        guard isAvailable, CMMotionActivityManager.authorizationStatus() != .notDetermined else { return [] }
        let weekAgo = now.addingTimeInterval(-7 * 24 * 3600)
        var from = (defaults.object(forKey: defaultsKey) as? Date) ?? now.addingTimeInterval(-24 * 3600)
        if from < weekAgo { from = weekAgo }
        let activities: [CMMotionActivity] = await withCheckedContinuation { c in
            manager.queryActivityStarting(from: from, to: now, to: .main) { acts, _ in
                c.resume(returning: acts ?? [])
            }
        }
        let samples = activities.map { a in
            MotionSegments.Sample(
                start: a.startDate,
                type: MotionSegments.pickType(stationary: a.stationary, walking: a.walking, running: a.running,
                                              cycling: a.cycling, automotive: a.automotive),
                confidence: a.confidence == .high ? .high : a.confidence == .medium ? .medium : .low)
        }
        let segments = MotionSegments.build(samples, until: now)
        return segments
    }

    /// Kuyruğa alındıktan sonra çağrılır: bir sonraki sorgu son segmentin başından başlar.
    public func markCollected(_ segments: [ActivitySegment]) {
        if let last = segments.last { defaults.set(last.start, forKey: defaultsKey) }
    }
}
#endif
