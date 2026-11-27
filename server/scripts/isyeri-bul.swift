// İşyerlerini Apple Haritalar'da arar (Mac'te çalışır; 22 Kas harcamalar).
// Girdi (stdin): "ad<TAB>enlem<TAB>boylam<TAB>ham" — enlem/boylam o işyerinde harcama yapılan günlerin
// durak merkezi; arama oraya yakın yapılır. Çıktı (stdout): "ad<TAB>enlem<TAB>boylam<TAB>bulunan<TAB>durum".
// Zincir (aynı adla bölgede 3+ şube: A101, BİM…) konum almaz: hangi şube olduğu bilinemez.
import Foundation
import MapKit

func ara(_ q: String, _ c: CLLocationCoordinate2D) async -> [MKMapItem] {
    let r = MKLocalSearch.Request()
    r.naturalLanguageQuery = q
    r.region = MKCoordinateRegion(center: c, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
    r.resultTypes = .pointOfInterest
    return (try? await MKLocalSearch(request: r).start().mapItems) ?? []
}

func katla(_ s: String) -> String {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "tr_TR"))
        .filter { $0.isLetter || $0.isNumber }
}

Task { @MainActor in
    while let line = readLine() {
        let p = line.components(separatedBy: "\t")
        guard p.count >= 3, let lat = Double(p[1]), let lon = Double(p[2]) else { continue }
        let ad = p[0], merkez = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        let sorgu = ad.replacingOccurrences(of: #"\s*\(.*\)"#, with: "", options: .regularExpression)
        let items = await ara(sorgu, merkez)
        let m = CLLocation(latitude: lat, longitude: lon)
        let k = String(katla(sorgu).prefix(6))
        let yakin = items.filter { i in
            let l = i.placemark.location ?? m
            return l.distance(from: m) < 25_000 && katla(i.name ?? "").contains(k)
        }
        if yakin.count >= 3 {
            print([ad, "", "", yakin[0].name ?? "", "zincir"].joined(separator: "\t"))
        } else if let i = yakin.first, let l = i.placemark.location {
            print([ad, String(format: "%.6f", l.coordinate.latitude), String(format: "%.6f", l.coordinate.longitude),
                   i.name ?? "", "bulundu"].joined(separator: "\t"))
        } else {
            print([ad, "", "", "", "yok"].joined(separator: "\t"))
        }
        fflush(stdout)
        try? await Task.sleep(nanoseconds: 1_300_000_000)   // Apple'ın hız sınırı
    }
    exit(0)
}
RunLoop.main.run()   // MapKit sonuçları ana döngüde döner; beklerken kilitlenmesin
