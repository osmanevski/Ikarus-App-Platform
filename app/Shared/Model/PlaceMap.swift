import Foundation

// v1.9 Yerler haritası (Apple Günlük kalıbı): bütün günlerin yerleri tek haritada. Uzakta yerler
// kümelenir (sayı = yer sayısı), yakında her yer türünün simgesiyle tek pin olur; haritanın o an
// gösterdiği alandaki günler listelenir. Burada yalnız saf mantık (harita çizimi Mac katmanında).

/// Yerin türü, adından. Sunucuda yer türü yok; adlar Apple Haritalar'dan ya da Osman'dan gelir.
public enum PlaceKind: String, CaseIterable, Sendable {
    case home, school, health, worship, transit, cafe, food, park, shop, hotel, work, street, other

    public var symbol: String {
        switch self {
        case .home: "house.fill"
        case .school: "graduationcap.fill"
        case .health: "cross.case.fill"
        case .worship: "building.columns.fill"
        case .transit: "tram.fill"
        case .cafe: "cup.and.saucer.fill"
        case .food: "fork.knife"
        case .park: "tree.fill"
        case .shop: "bag.fill"
        case .hotel: "bed.double.fill"
        case .work: "briefcase.fill"
        case .street: "signpost.right.fill"
        case .other: "mappin"
        }
    }

    static let words: [(PlaceKind, [String])] = [
        (.school, ["üniversite", "kampüs", "okul", "fakülte", "lise", "kolej", "enstitü", "kütüphane"]),
        (.health, ["hastane", "klinik", "eczane", "sağlık", "tıp merkezi", "diş"]),
        (.worship, ["cami", "mescit", "türbe", "külliye", "kilise"]),
        (.transit, ["istasyon", "terminal", "otogar", "havalimanı", "havaalanı", "gar ", "iskele", "metro", "tramvay"]),
        (.cafe, ["kafe", "cafe", "café", "kahve", "coffee", "pastane", "fırın", "çay bahçe"]),
        (.food, ["restoran", "lokanta", "köfte", "döner", "kebap", "pide", "burger", "pizza", "dondurma", "etli ekmek", "mantı"]),
        (.park, ["park", "bahçe", "sahil", "orman", "göl", "mesire", "plaj"]),
        (.shop, ["avm", "alışveriş", "çarşı", "market", "mağaza", "pazar", "bazaar", "outlet"]),
        (.hotel, ["otel", "hotel", "pansiyon", "apart"]),
        (.work, ["ofis", "sanayi", "plaza", "fabrika"]),
        (.street, [" sk.", " cd.", " sok.", " cad.", "bulvar", "sokak", "cadde", " mh.", "mahalle", " yolu"]),
    ]

    public static func of(_ name: String?) -> PlaceKind {
        guard let name, !name.isEmpty else { return .other }
        let n = " " + name.lowercased(with: Locale(identifier: "tr_TR")) + " "
        if n.trimmingCharacters(in: .whitespaces) == "ev" || n.hasPrefix(" ev ") || n.hasPrefix(" ev,") { return .home }
        for (kind, keys) in words where keys.contains(where: { n.contains($0) }) { return kind }
        // "Moda, Kadıköy" gibi yalnız semt adı: sokak gibi genel.
        return n.contains(",") ? .street : .other
    }
}

/// Haritanın gösterdiği alan (derece).
public struct GeoBox: Equatable, Sendable {
    public var minLat: Double, maxLat: Double, minLon: Double, maxLon: Double
    public init(minLat: Double, maxLat: Double, minLon: Double, maxLon: Double) {
        self.minLat = minLat; self.maxLat = maxLat; self.minLon = minLon; self.maxLon = maxLon
    }
    public init(centerLat: Double, centerLon: Double, latSpan: Double, lonSpan: Double) {
        self.init(minLat: centerLat - latSpan / 2, maxLat: centerLat + latSpan / 2,
                  minLon: centerLon - lonSpan / 2, maxLon: centerLon + lonSpan / 2)
    }
    public var latSpan: Double { maxLat - minLat }
    public var lonSpan: Double { maxLon - minLon }
    public var centerLat: Double { (minLat + maxLat) / 2 }
    public var centerLon: Double { (minLon + maxLon) / 2 }
    public func contains(lat: Double, lon: Double) -> Bool {
        lat >= minLat && lat <= maxLat && lon >= minLon && lon <= maxLon
    }
    /// Noktaları kapsayan alan, kenarlarda pay ve en az `minSpan` derece.
    public static func around(_ pts: [(lat: Double, lon: Double)], pad: Double = 0.2, minSpan: Double = 0.02) -> GeoBox? {
        guard let f = pts.first else { return nil }
        var b = GeoBox(minLat: f.lat, maxLat: f.lat, minLon: f.lon, maxLon: f.lon)
        for p in pts.dropFirst() {
            b.minLat = min(b.minLat, p.lat); b.maxLat = max(b.maxLat, p.lat)
            b.minLon = min(b.minLon, p.lon); b.maxLon = max(b.maxLon, p.lon)
        }
        let la = max(b.latSpan * (1 + 2 * pad), minSpan), lo = max(b.lonSpan * (1 + 2 * pad), minSpan)
        return GeoBox(centerLat: b.centerLat, centerLon: b.centerLon, latSpan: la, lonSpan: lo)
    }
}

/// Haritadaki tek işaret: bir yer ya da yakın yerlerin kümesi.
public struct PlaceCluster: Identifiable, Hashable, Sendable {
    public var id: String
    public var lat: Double
    public var lon: Double
    public var places: [PlaceDays]
    public var single: PlaceDays? { places.count == 1 ? places[0] : nil }
}

/// Alttaki kartın satırı: bir gün ve o gün alandaki yerler.
public struct PlaceDayRow: Identifiable, Hashable, Sendable {
    public var day: String
    public var places: [String]
    public var id: String { day }
}

public enum PlaceMapLogic {
    /// Bu kadar yakında (enlem farkı, derece ≈ 3 km) her yer kendi pini olur.
    public static let singlesBelow = 0.03

    /// Alanı `cells` × `cells` ızgaraya böler; aynı gözdeki yerler bir küme olur. Izgara mutlak
    /// koordinata bağlıdır: haritayı kaydırmak kümeleri değiştirmez, yalnız yakınlaşmak böler.
    public static func clusters(_ places: [PlaceDays], in box: GeoBox, cells: Double = 7) -> [PlaceCluster] {
        if box.latSpan < singlesBelow {
            // Yalnız görünen alan ve çevresi: şehre yaklaşınca Türkiye'deki bütün yerler pin olunca
            // harita donuyordu (23 Kas, 728 yer). Kaydırmada kenardaki pinler hazır olsun diye bir
            // ekran pay bırakılır.
            let near = GeoBox(centerLat: box.centerLat, centerLon: box.centerLon,
                              latSpan: box.latSpan * 3, lonSpan: box.lonSpan * 3)
            return places.filter { near.contains(lat: $0.lat, lon: $0.lon) }
                .map { PlaceCluster(id: $0.id, lat: $0.lat, lon: $0.lon, places: [$0]) }
        }
        let cl = box.latSpan / cells, co = box.lonSpan / cells
        var groups: [String: [PlaceDays]] = [:]
        var order: [String] = []
        for p in places {
            let k = "\(Int((p.lat / cl).rounded(.down))):\(Int((p.lon / co).rounded(.down)))"
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(p)
        }
        // Komşu gözlerin kümeleri sınırda yan yana düşer, yuvarlakları üst üste biner: merkezleri
        // bir gözden yakın olanlar birleşir (büyük küme küçüğü yutar).
        var merged: [[PlaceDays]] = order.map { groups[$0]! }.sorted { $0.count > $1.count }
        func center(_ g: [PlaceDays]) -> (Double, Double) {
            (g.map(\.lat).reduce(0, +) / Double(g.count), g.map(\.lon).reduce(0, +) / Double(g.count))
        }
        var changed = true
        while changed {
            changed = false
            outer: for i in merged.indices {
                for j in merged.indices where j > i {
                    let a = center(merged[i]), b = center(merged[j])
                    if hypot((a.0 - b.0) / cl, (a.1 - b.1) / co) < 0.8 {
                        merged[i] += merged[j]
                        merged.remove(at: j)
                        changed = true
                        break outer
                    }
                }
            }
        }
        return merged.map { g in
            if g.count == 1 { return PlaceCluster(id: g[0].id, lat: g[0].lat, lon: g[0].lon, places: g) }
            let c = center(g)
            let key = g.map(\.id).min() ?? ""
            return PlaceCluster(id: "k" + key + "·\(g.count)", lat: c.0, lon: c.1, places: g)
        }
    }

    /// Verilen yerlerin günleri, yeniden eskiye; her günde o yerlerin adları (en sık gelinen önce).
    public static func days(of places: [PlaceDays]) -> [PlaceDayRow] {
        let ranked = places.sorted { $0.days.count > $1.days.count }
        var byDay: [String: [String]] = [:]
        for p in ranked {
            let name = p.name ?? "Adsız yer"
            for d in p.days where !(byDay[d]?.contains(name) ?? false) { byDay[d, default: []].append(name) }
        }
        return byDay.map { PlaceDayRow(day: $0.key, places: $0.value) }.sorted { $0.day > $1.day }
    }

    /// Haritada görünen alandaki günler.
    public static func visibleDays(_ places: [PlaceDays], in box: GeoBox) -> [PlaceDayRow] {
        days(of: places.filter { box.contains(lat: $0.lat, lon: $0.lon) })
    }
}
