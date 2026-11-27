// Adsız yerlere Apple Haritalar ile ad verir (ters coğrafi kodlama, Mac'te çalışır).
// Girdi: satır başına "id<TAB>enlem<TAB>boylam" (stdin). Çıktı: "id<TAB>ad" (stdout).
// Önceki çıktı --onceki ile verilirse orada adı olanlar atlanır (yarıda kesilirse devam eder).
// Apple'ın hız sınırı yüzünden istekler arasında bekler; sınır hatasında geri çekilir.
//
// Kullanım: swift yer-adlandir.swift [--onceki adlar.tsv] < yerler.tsv >> adlar.tsv
import CoreLocation
import Foundation

func ad(_ p: CLPlacemark) -> String? {
    // Tercih: bilinen yer adı (işletme, park…), sonra sokak + semt, sonra semt + ilçe.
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

var skip = Set<String>()
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--onceki"), i + 1 < args.count,
   let text = try? String(contentsOfFile: args[i + 1], encoding: .utf8) {
    for line in text.split(separator: "\n") { skip.insert(String(line.split(separator: "\t").first ?? "")) }
}

let geocoder = CLGeocoder()
let tr = Locale(identifier: "tr_TR")
var done = 0, failed = 0
while let line = readLine() {
    let f = line.split(separator: "\t").map(String.init)
    guard f.count == 3, let lat = Double(f[1]), let lon = Double(f[2]), !skip.contains(f[0]) else { continue }
    var attempt = 0
    while attempt < 5 {
        attempt += 1
        var finished = false
        var result: String?
        var limited = false
        geocoder.reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon), preferredLocale: tr) { pm, err in
            if let err = err as? CLError, err.code == .network { limited = true }
            result = pm?.first.flatMap(ad)
            finished = true
        }
        // Tamamlama ana döngüye gelir: semafor ana iş parçacığını kilitlerdi.
        while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        if limited { Thread.sleep(forTimeInterval: 30 * Double(attempt)); continue }
        if let result { print("\(f[0])\t\(result)"); fflush(stdout); done += 1 } else { failed += 1 }
        break
    }
    Thread.sleep(forTimeInterval: 1.3)
}
FileHandle.standardError.write("adlandı \(done), bulunamadı \(failed)\n".data(using: .utf8)!)
