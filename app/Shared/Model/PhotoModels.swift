import Foundation

// v1.8: fotoğraflar (gün / kayıt kartı) ve günlüğün özet sayıları. Sözleşme: docs/API.md § v1.8.

/// Güne ya da bir kayıt kartına eklenmiş fotoğraf.
public struct Photo: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var day: String
    public var entryId: String?
    public var mediaType: String
    public var width: Int?
    public var height: Int?
    public var takenAt: Date?
    public var createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, day, width, height
        case entryId = "entry_id"
        case mediaType = "media_type"
        case takenAt = "taken_at"
        case createdAt = "created_at"
    }

    public init(id: String, day: String, entryId: String? = nil, mediaType: String = "image/jpeg",
                width: Int? = nil, height: Int? = nil, takenAt: Date? = nil, createdAt: Date) {
        self.id = id; self.day = day; self.entryId = entryId; self.mediaType = mediaType
        self.width = width; self.height = height; self.takenAt = takenAt; self.createdAt = createdAt
    }

    /// En/boy oranı (bilinmiyorsa 4:3).
    public var aspect: Double {
        guard let w = width, let h = height, w > 0, h > 0 else { return 4.0 / 3.0 }
        return Double(w) / Double(h)
    }
}

/// `POST /v1/photos` meta alanı. `id` istemcinindir: tekrar gönderim idempotent.
public struct PhotoMeta: Codable, Hashable, Sendable {
    public var id: String
    public var day: String
    public var entryId: String?
    public var width: Int?
    public var height: Int?
    public var takenAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, day, width, height
        case entryId = "entry_id"
        case takenAt = "taken_at"
    }

    public init(id: String = UUID().uuidString.lowercased(), day: String, entryId: String? = nil,
                width: Int? = nil, height: Int? = nil, takenAt: Date? = nil) {
        self.id = id; self.day = day; self.entryId = entryId
        self.width = width; self.height = height; self.takenAt = takenAt
    }
}

/// `GET /v1/insights`: bütün depodan sayılar (uygulama günlüğü sayfa sayfa yükler).
public struct JournalInsights: Codable, Hashable, Sendable {
    public var daysWritten: Int
    public var daysThisYear: Int
    public var streakCurrent: Int
    public var streakLongest: Int
    public var words: Int
    public var places: Int
    public var entries: Int
    public var photos: Int
    public var firstDay: String?
    public var todayWritten: Bool

    enum CodingKeys: String, CodingKey {
        case words, places, entries, photos
        case daysWritten = "days_written"
        case daysThisYear = "days_this_year"
        case streakCurrent = "streak_current"
        case streakLongest = "streak_longest"
        case firstDay = "first_day"
        case todayWritten = "today_written"
    }

    public init(daysWritten: Int, daysThisYear: Int, streakCurrent: Int, streakLongest: Int, words: Int,
                places: Int, entries: Int, photos: Int, firstDay: String?, todayWritten: Bool) {
        self.daysWritten = daysWritten; self.daysThisYear = daysThisYear
        self.streakCurrent = streakCurrent; self.streakLongest = streakLongest; self.words = words
        self.places = places; self.entries = entries; self.photos = photos
        self.firstDay = firstDay; self.todayWritten = todayWritten
    }
}

/// Özet sayıların yerel hesabı (demo kip ve testler); sunucudaki `insights.py` ile aynı kurallar.
public enum InsightsLogic {
    /// Sözcük: harf/rakam dizisi, kesme işaretiyle birleşen ek ("Moda'da" tek sözcük).
    public static func words(_ text: String) -> Int {
        var n = 0, inWord = false, prevApostrophe = false
        for ch in text {
            if ch.isLetter || ch.isNumber {
                if !inWord { n += 1; inWord = true }
                prevApostrophe = false
            } else if (ch == "'" || ch == "’") && inWord && !prevApostrophe {
                prevApostrophe = true
            } else {
                inWord = false; prevApostrophe = false
            }
        }
        return n
    }

    /// (şu anki seri, en uzun seri). Bugün yazılmadıysa seri dünden geriye sayılır.
    public static func streaks(_ days: Set<String>, today: String) -> (current: Int, longest: Int) {
        var longest = 0, run = 0
        var prev: String?
        for d in days.sorted() {
            run = (prev.map { DayLogic.shift($0, by: 1) == d } ?? false) ? run + 1 : 1
            longest = max(longest, run)
            prev = d
        }
        var cursor = days.contains(today) ? today : DayLogic.shift(today, by: -1)
        var current = 0
        while days.contains(cursor) { current += 1; cursor = DayLogic.shift(cursor, by: -1) }
        return (current, longest)
    }
}
