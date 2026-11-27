import Foundation
import CryptoKit

/// CLVisit'ten konum noktası üretimi (H3, Gemini incelemesi 19 Kas 2026).
///
/// iOS aynı ziyareti iki kez bildirir: varışta (ayrılış = distantFuture) ve ayrılışta
/// (varış + ayrılış birlikte). Her bildirimde yeni UUID üretilince varış sunucuya iki kez
/// yazılıyordu. Kimlik artık olayın kendisinden türetilir (tür + zaman + koordinat):
/// aynı varış her bildirimde aynı kimliği taşır, sunucu `INSERT OR IGNORE` ile tekilleştirir.
/// Varış hiç bildirilmemişse ayrılış bildirimindeki varış onu yine yazar; bu yüzden
/// "ayrılış varsa yalnız ayrılışı yaz" yolu seçilmedi.
public enum VisitPoints {
    /// Koordinat ve doğruluk gerçek bir konum mu? (CLLocationCoordinate2DIsValid + acc ≥ 0)
    public static func isValid(lat: Double, lon: Double, acc: Double) -> Bool {
        lat.isFinite && lon.isFinite && acc.isFinite
            && (-90...90).contains(lat) && (-180...180).contains(lon) && acc >= 0
    }

    public static func points(arrival: Date?, departure: Date?, lat: Double, lon: Double,
                              acc: Double) -> [LocationPoint] {
        guard isValid(lat: lat, lon: lon, acc: acc) else { return [] }
        var out: [LocationPoint] = []
        if let a = arrival {
            out.append(LocationPoint(id: stableId(.visitArrival, a, lat, lon), ts: a,
                                     lat: lat, lon: lon, acc: acc, source: .visitArrival))
        }
        if let d = departure {
            out.append(LocationPoint(id: stableId(.visitDeparture, d, lat, lon), ts: d,
                                     lat: lat, lon: lon, acc: acc, source: .visitDeparture))
        }
        return out
    }

    /// Ad tabanlı UUID (sürüm 5 biçimi): aynı olay → aynı kimlik. Sunucu UUID ister.
    static func stableId(_ source: PointSource, _ ts: Date, _ lat: Double, _ lon: Double) -> String {
        let key = String(format: "defter-visit|%@|%.0f|%.5f|%.5f",
                         source.rawValue, (ts.timeIntervalSince1970 * 1000).rounded(), lat, lon)
        return uuid(from: key)
    }

    /// Anahtardan ad tabanlı UUID (sürüm 5 biçimi), küçük harf.
    static func uuid(from key: String) -> String {
        var b = Array(Insecure.SHA1.hash(data: Data(key.utf8)).prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50
        b[8] = (b[8] & 0x3F) | 0x80
        let u = UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                            b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
        return u.uuidString.lowercased()
    }
}
