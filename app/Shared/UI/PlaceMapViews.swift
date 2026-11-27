import SwiftUI
import MapKit

// Yerler haritasının parçaları: Mac ve telefon ortak (pin, küme, tür renkleri).

extension GeoBox {
    init(_ r: MKCoordinateRegion) {
        self.init(centerLat: r.center.latitude, centerLon: r.center.longitude,
                  latSpan: r.span.latitudeDelta, lonSpan: r.span.longitudeDelta)
    }
    var region: MKCoordinateRegion {
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: centerLat, longitude: centerLon),
                           span: MKCoordinateSpan(latitudeDelta: latSpan, longitudeDelta: lonSpan))
    }
    /// Bütün yerleri kapsayan alan.
    static func all(_ places: [PlaceDays]) -> GeoBox? { around(places.map { ($0.lat, $0.lon) }, pad: 0.12) }
}

extension PlaceKind {
    /// Pinin rengi (Haritalar'daki tür renkleri gibi).
    var tint: Color {
        switch self {
        case .home: Color(red: 0.95, green: 0.55, blue: 0.20)
        case .school: Color(red: 0.36, green: 0.52, blue: 0.95)
        case .health: Color(red: 0.93, green: 0.30, blue: 0.33)
        case .worship: Color(red: 0.20, green: 0.66, blue: 0.66)
        case .transit: Color(red: 0.42, green: 0.42, blue: 0.85)
        case .cafe: Color(red: 0.72, green: 0.48, blue: 0.30)
        case .food: Color(red: 0.97, green: 0.56, blue: 0.22)
        case .park: Color(red: 0.25, green: 0.70, blue: 0.40)
        case .shop: Color(red: 0.92, green: 0.38, blue: 0.62)
        case .hotel: Color(red: 0.60, green: 0.42, blue: 0.88)
        case .work: Color(red: 0.45, green: 0.52, blue: 0.62)
        case .street, .other: Color(red: 0.52, green: 0.52, blue: 0.56)
        }
    }
}

enum MacPlacesStyle {
    static let cluster = Color(red: 0.38, green: 0.42, blue: 0.96)
}

/// Kümenin yuvarlağı: içindeki yer sayısı; çoğaldıkça biraz büyür.
struct MacPlaceClusterBubble: View {
    var count: Int
    var small = false
    var body: some View {
        let d = (small ? 20 : 30) + min(CGFloat(log2(Double(max(count, 1)))) * (small ? 2 : 3.5), small ? 12 : 22)
        Text("\(count)")
            .font(.system(size: small ? 10 : 13, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
            .minimumScaleFactor(0.6)
            .frame(width: d, height: d)
            .background(Circle().fill(MacPlacesStyle.cluster))
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: small ? 1.5 : 2.5))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
    }
}

/// Tek yerin pini: türünün renginde yuvarlak, içinde simgesi. Seçiliyken büyür, adı altında yazar.
struct MacPlacePin: View {
    var place: PlaceDays
    var selected = false
    var body: some View {
        let kind = PlaceKind.of(place.name)
        let d: CGFloat = selected ? 34 : 26
        VStack(spacing: 3) {
            Image(systemName: kind.symbol)
                .font(.system(size: selected ? 15 : 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: d, height: d)
                .background(Circle().fill(kind.tint))
                .overlay(Circle().strokeBorder(.white, lineWidth: selected ? 3 : 2))
                .shadow(color: .black.opacity(0.3), radius: selected ? 5 : 2.5, y: 1)
            if selected, let n = place.name {
                Text(n)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(.regularMaterial))
                    .fixedSize()
            }
        }
        .animation(.snappy(duration: 0.2), value: selected)
    }
}

