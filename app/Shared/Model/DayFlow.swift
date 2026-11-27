import Foundation

/// Bugün ekranının akışı: zaman çizelgesi satırları ve her satıra bağlı kayıtlar.
public struct FlowRow: Identifiable, Hashable, Sendable {
    public var item: TimelineItem
    public var entries: [Entry]
    public var id: String { item.id }
}

public struct DayFlow: Sendable {
    public var rows: [FlowRow]
    /// Hiçbir satıra bağlanamayan kayıtlar (ör. çizelge henüz türetilmemiş).
    public var loose: [Entry]

    /// Bağlama sırası: sunucunun `entry_ids`'i → `stay_id` → zaman aralığı (yerel,
    /// henüz sunucuya gitmemiş kayıtlar için). `extra` aynı kimlikli sunucu kaydını ezmez.
    public static func build(day: Day, extra: [Entry] = []) -> DayFlow {
        var all = day.entries
        let known = Set(all.map(\.id))
        all += extra.filter { !known.contains($0.id) }

        let items = day.timeline.sorted { $0.start < $1.start }
        var byItem: [String: [Entry]] = [:]
        var loose: [Entry] = []

        for e in all {
            if let it = items.first(where: { $0.entryIds.contains(e.id) }) {
                byItem[it.id, default: []].append(e)
            } else if let sid = e.stayId, items.contains(where: { $0.id == sid }) {
                byItem[sid, default: []].append(e)
            } else if let it = items.last(where: { $0.start <= e.createdAt && ($0.end.map { e.createdAt < $0 } ?? true) }) {
                byItem[it.id, default: []].append(e)
            } else {
                loose.append(e)
            }
        }
        let rows = items.map { FlowRow(item: $0, entries: (byItem[$0.id] ?? []).sorted { $0.createdAt < $1.createdAt }) }
        return DayFlow(rows: rows, loose: loose.sorted { $0.createdAt < $1.createdAt })
    }
}

/// CoreMotion etkinlik değişimlerinden API `activities` segmentleri.
/// CoreMotion her değişimde bir kayıt verir; segment, o kaydın başından bir
/// sonrakinin başına kadardır. Ardışık aynı türler birleşir. Son (süren) segment
/// `until`'e kadar uzar; sunucu aynı `start`+`type`'ı üzerine yazdığı için bir
/// sonraki gönderimde doğru bitişle tekrar gider.
public enum MotionSegments {
    public struct Sample: Sendable {
        public var start: Date
        public var type: ActivityType
        public var confidence: ActivityConfidence
        public init(start: Date, type: ActivityType, confidence: ActivityConfidence) {
            self.start = start; self.type = type; self.confidence = confidence
        }
    }

    public static func build(_ samples: [Sample], until: Date) -> [ActivitySegment] {
        let sorted = samples.sorted { $0.start < $1.start }
        var out: [ActivitySegment] = []
        for (i, s) in sorted.enumerated() {
            let end = i + 1 < sorted.count ? sorted[i + 1].start : until
            guard end > s.start else { continue }
            if var last = out.last, last.type == s.type, last.end == s.start {
                last.end = end
                last.confidence = rank(s.confidence) > rank(last.confidence) ? s.confidence : last.confidence
                out[out.count - 1] = last
            } else {
                out.append(ActivitySegment(start: s.start, end: end, type: s.type, confidence: s.confidence))
            }
        }
        return out
    }

    private static func rank(_ c: ActivityConfidence) -> Int { c == .high ? 2 : c == .medium ? 1 : 0 }

    /// CoreMotion birden çok bayrak açabilir; anlamlı olanı seç.
    public static func pickType(stationary: Bool, walking: Bool, running: Bool,
                                cycling: Bool, automotive: Bool) -> ActivityType {
        if automotive { return .automotive }
        if cycling { return .cycling }
        if running { return .running }
        if walking { return .walking }
        if stationary { return .stationary }
        return .unknown
    }
}
