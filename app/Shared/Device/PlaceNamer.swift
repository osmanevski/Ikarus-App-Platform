import CoreLocation
import Foundation

/// Adsız yerlere Apple Haritalar'dan ad bulur (ters coğrafi kodlama).
/// Ad sunucuya `named_by: "map"` ile gider; sunucu onu yalnız hâlâ adsız yere yazar,
/// Osman'ın verdiği adı hiçbir zaman ezmez. Bir oturumda her yer en çok bir kez denenir.
@MainActor
final class PlaceNamer {
    private let geocoder = CLGeocoder()
    private var tried: Set<String> = []
    private var running = false
    /// Apple'ın hız sınırına takılmamak için tek seferde en çok bu kadar yer.
    static let batch = 8

    /// Günün adsız duraklarının yerlerini adlandırır. Bir ad yazıldıysa true.
    func nameUnnamed(in day: Day, api: DefterAPI) async -> Bool {
        guard !running else { return false }
        running = true
        defer { running = false }
        var seen = Set<String>()
        let todo = day.timeline.compactMap { item -> Place? in
            guard case .stay(let s) = item, s.place.name == nil,
                  !tried.contains(s.place.id), seen.insert(s.place.id).inserted else { return nil }
            return s.place
        }.prefix(Self.batch)
        var wrote = false
        for p in todo {
            tried.insert(p.id)
            guard let name = await lookup(lat: p.lat, lon: p.lon) else { continue }
            if (try? await api.autoNamePlace(id: p.id, name: name)) != nil { wrote = true }
        }
        return wrote
    }

    private func lookup(lat: Double, lon: Double) async -> String? {
        let loc = CLLocation(latitude: lat, longitude: lon)
        let marks = try? await geocoder.reverseGeocodeLocation(loc, preferredLocale: Locale(identifier: "tr_TR"))
        return marks?.first.flatMap(Self.name)
    }

    /// Önce bilinen yer (işletme, park, kampüs), sonra sokak; yanına semt ya da ilçe.
    /// Mac'teki `server/scripts/yer-adlandir.swift` ile aynı kural.
    nonisolated static func name(_ p: CLPlacemark) -> String? {
        let poi = p.areasOfInterest?.first ?? p.name
        let semt = p.subLocality
        let ilce = p.locality ?? p.subAdministrativeArea
        if let poi, let sokak = p.thoroughfare, poi != sokak, !poi.contains(sokak),
           !(p.subThoroughfare.map { poi.hasPrefix($0) } ?? false) {
            return [poi, semt ?? ilce].compactMap { $0 }.joined(separator: ", ")
        }
        if let sokak = p.thoroughfare {
            return [sokak, semt ?? ilce].compactMap { $0 }.joined(separator: ", ")
        }
        let parts = [semt, ilce, semt == nil && ilce == nil ? p.administrativeArea : nil].compactMap { $0 }
        return parts.isEmpty ? p.country : parts.joined(separator: ", ")
    }
}
