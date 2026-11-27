import Foundation

// v1.9 Yerler haritası: yer→gün bağı ve günlerin ilk satırları bir kez yüklenir.

extension AppModel {
    /// Önce bu Mac'teki son kopya gösterilir (harita hemen açılır), sonra sunucudan yenilenir.
    @MainActor func loadPlaceMap(force: Bool = false) async {
        guard let api, force || placeMap == nil, !placeMapLoading else { return }
        placeMapLoading = true
        defer { placeMapLoading = false }
        let cache = Self.placeMapCache(demo: demoMode)
        if placeMap == nil, let d = try? Data(contentsOf: cache),
           let saved = try? JSONDecoder().decode(PlaceMapCache.self, from: d) {
            placeMap = saved.places
            journalIndex = Dictionary(saved.journal.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        }
        async let index = try? api.journal(from: "2000-01-01", to: todayKey, q: nil)
        placeMapError = nil
        do {
            placeMap = try await Self.fetchPlaceDays(api, today: todayKey)
        } catch {
            if placeMap == nil { placeMapError = error.localizedDescription }
        }
        if let days = await index { journalIndex = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a }) }
        if let places = placeMap, placeMapError == nil,
           let d = try? JSONEncoder().encode(PlaceMapCache(places: places, journal: Array(journalIndex.values))) {
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: cache, options: .atomic)
        }
    }

    struct PlaceMapCache: Codable { var places: [PlaceDays]; var journal: [JournalDay] }

    static func placeMapCache(demo: Bool) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Defter", isDirectory: true)
        return dir.appendingPathComponent(demo ? "yerler-demo.json" : "yerler.json")
    }

    /// `GET /v1/places/days`; v1.9 öncesi sunucuda (404/405) yer listesi ve yıl yıl gün özetlerinden
    /// adla eşleyerek kurulur. Aynı adı taşıyan yerlerin hepsine o gün yazılır (yaklaşık).
    static func fetchPlaceDays(_ api: DefterAPI, today: String) async throws -> [PlaceDays] {
        do {
            return try await api.placeDays()
        } catch let e as APIError {
            switch e {
            case .notFound, .http(status: 404, _, _), .http(status: 405, _, _): break
            default: throw e
            }
        }
        let places = try await api.places()
        let year = Int(today.prefix(4)) ?? 2026
        // Sıralı: sunucu her gün için durak türetir, paralel istekler birbirini bekletir (9 yıl paralel
        // 80 sn, sıralı 12 sn ölçüldü).
        var summaries: [DaySummary] = []
        for y in 2018...year { summaries += try await api.days(from: "\(y)-01-01", to: "\(y)-12-31") }
        var daysByName: [String: Set<String>] = [:]
        for s in summaries { for n in s.places { daysByName[n, default: []].insert(s.day) } }
        return places.compactMap { p in
            guard let n = p.name, let d = daysByName[n], !d.isEmpty else { return nil }
            return PlaceDays(id: p.id, name: n, namedBy: p.namedBy, lat: p.lat, lon: p.lon, days: d.sorted(by: >))
        }
    }
}
