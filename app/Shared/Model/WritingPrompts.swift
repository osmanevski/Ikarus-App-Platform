import Foundation

/// Yazma önerileri (Apple Günlük'ün "öneriler" kalıbı): İkarus günün izlerine bakıp soru sorar.
/// Önce günün anları (en uzun durak, son durak, kişiler, yürüyüş, kayıtlar, fotoğraflar),
/// yetmezse günden güne değişen genel sorular. Model çağrısı yok: anında ve cihazda.
///
/// Türkçe yer adına "-de/-da" eki kurala bağlanamıyor ("Moda Sahili'nde" tamlama eki ister),
/// bu yüzden cümleler eksiz kurulur: "…durağı Ofis oldu. Orada nasıl geçti?"
public struct WritingPrompt: Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case stay, lastStay, person, walk, entries, photos, reflect }
    public var kind: Kind
    public var text: String
    public var symbol: String
    public var id: String { kind.rawValue + ":" + text }
}

public enum WritingPrompts {
    /// Ev sayılan yer adları: "en uzun durak" sorusunda atlanır (evde geçen saat soru değildir).
    static let homeNames: Set<String> = ["ev", "evim", "home"]

    public static func build(day: Day, today: String, now: Date = Date(), limit: Int = 3) -> [WritingPrompt] {
        let isToday = day.day == today
        let gun = isToday ? "Bugün" : "O gün"
        let gunun = isToday ? "Bugünün" : "O günün"
        var out: [WritingPrompt] = []

        func name(_ s: Stay) -> String? {
            let n = s.place.name?.trimmingCharacters(in: .whitespaces) ?? ""
            return n.isEmpty ? nil : n
        }
        func seconds(_ s: Stay) -> TimeInterval { (s.end ?? (isToday ? now : s.start)).timeIntervalSince(s.start) }
        func isHome(_ s: Stay) -> Bool { homeNames.contains((name(s) ?? "").lowercased(with: Locale(identifier: "tr_TR"))) }

        let named = day.stays.filter { name($0) != nil }
        let away = named.filter { !isHome($0) && seconds($0) >= 15 * 60 }
        if let longest = away.max(by: { seconds($0) < seconds($1) }), let n = name(longest) {
            out.append(WritingPrompt(kind: .stay, text: "\(gunun) en uzun durağı \(n) oldu (\(DefterFormat.duration(seconds(longest)))). Orada nasıl geçti?",
                                     symbol: "mappin.and.ellipse"))
        }
        if let last = named.last, !isHome(last), let n = name(last), last.id != away.max(by: { seconds($0) < seconds($1) })?.id {
            out.append(WritingPrompt(kind: .lastStay, text: "\(gunun) son durağı \(n). Oradan aklında ne kaldı?", symbol: "moon.stars"))
        }
        if let kisi = day.fields.kisiler.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            out.append(WritingPrompt(kind: .person, text: "\(kisi) ile neler konuştunuz?", symbol: "person.2"))
        }
        let walked = day.moves.filter { $0.mode == .walking || $0.mode == .running }.compactMap(\.distanceM).reduce(0, +)
        if walked >= 1000, let km = DefterFormat.distance(walked) {
            out.append(WritingPrompt(kind: .walk, text: "\(gun) \(km) yürüdün. Yürürken ne düşündün?", symbol: "figure.walk"))
        }
        let voice = day.entries.filter { $0.kind == .voice }.count
        if day.entries.count >= 2 {
            let what = voice == day.entries.count ? "\(voice) sesli kayıt" : "\(day.entries.count) kayıt"
            out.append(WritingPrompt(kind: .entries, text: "\(gun) \(what) bıraktın. Hangisi günün özü?", symbol: "waveform"))
        }
        if !day.photos.isEmpty {
            let n = day.photos.count
            out.append(WritingPrompt(kind: .photos, text: n == 1 ? "Bu fotoğrafın hikâyesi ne?" : "\(n) fotoğraftan hangisinin hikâyesini yazarsın?",
                                     symbol: "photo.on.rectangle"))
        }

        // Anlar yetmezse genel sorular: güne bağlı sabit sıra (aynı gün aynı soru, yarın başka).
        let reflect = isToday ? reflectToday : reflectPast
        var i = abs(day.day.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) }) % reflect.count
        while out.count < limit {
            out.append(WritingPrompt(kind: .reflect, text: reflect[i], symbol: "text.quote"))
            i = (i + 1) % reflect.count
            if out.filter({ $0.kind == .reflect }).count >= reflect.count { break }
        }
        return Array(out.prefix(limit))
    }

    static let reflectToday = [
        "Bugün seni ne şaşırttı?",
        "Bugün neye minnettarsın?",
        "Bugünü tek bir cümleyle anlatsan?",
        "Bugün neyi farklı yapardın?",
        "Yarın için tek bir niyet?",
        "Bugün en çok ne zaman kendin gibiydin?",
    ]
    static let reflectPast = [
        "O günden aklında en çok ne kaldı?",
        "O gün neye minnettardın?",
        "O günü tek bir cümleyle anlatsan?",
    ]

    /// Öneriye dokununca belgeye eklenen başlangıç: soru alıntı olur, altına yazılır.
    public static func insertion(_ p: WritingPrompt, into body: String) -> String {
        let quote = "> \(p.text)\n\n"
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? quote : body + (body.hasSuffix("\n\n") ? "" : body.hasSuffix("\n") ? "\n" : "\n\n") + quote
    }
}
