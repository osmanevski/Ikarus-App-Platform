import SwiftUI

// v1.8 Günlük katmanı (Apple Günlük kalıpları): boş günde İkarus'un yazma önerileri,
// Günlük'ün kenar sütununda renkli özet kartları (v1.9).

/// Boş gün belgesinin altında: İkarus günün izlerinden üç soru sorar. Birine tıklayınca soru
/// belgeye alıntı olarak girer ve yazmaya başlanır.
struct MacWritingPrompts: View {
    @Environment(AppModel.self) private var model
    var day: Day
    var onPick: (WritingPrompt) -> Void

    var body: some View {
        let prompts = WritingPrompts.build(day: day, today: model.todayKey)
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.xs) {
                Image("IkarusTab").renderingMode(.template).resizable().scaledToFit()
                    .frame(width: 13, height: 13).foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text("İkarus soruyor").font(Theme.caption).foregroundStyle(Theme.inkSecondary)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.bottom, 2)
            ForEach(prompts) { p in PromptRow(prompt: p) { onPick(p) } }
        }
    }

    struct PromptRow: View {
        var prompt: WritingPrompt
        var action: () -> Void
        @State private var hover = false

        var body: some View {
            Button(action: action) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                    Image(systemName: prompt.symbol)
                        .font(Theme.f(.callout)).foregroundStyle(Theme.accent)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    Text(prompt.text)
                        .font(Theme.ui).foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Theme.Space.s)
                    Image(systemName: "arrow.turn.down.right")
                        .font(Theme.f(.caption)).foregroundStyle(Theme.free)
                        .opacity(hover ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, Theme.Space.s)
                .padding(.vertical, Theme.Space.s - 1)
                .background(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                    .fill(hover ? Theme.sunk.opacity(0.8) : Theme.sunk.opacity(0.35)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help("Bu soruyla yazmaya başla")
            .accessibilityHint("Soruyu günlüğe ekler ve yazmaya başlar")
        }
    }
}

/// Günlük'ün kenar sütununda özet sayılar (Apple Günlük'ün İstatistikler kartı gibi): her sayı
/// kendi rengi ve simgesiyle küçük bir gradyan kart. Sayılar bütün depodan gelir (`GET /v1/insights`).
struct MacJournalStats: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // VStack: veri gelmeden de görünüm var olsun; boş Group'ta `.task` hiç çalışmaz.
        VStack(alignment: .leading, spacing: 0) {
            if let i = model.insights {
                let cols = [GridItem(.flexible(), spacing: Theme.Space.s), GridItem(.flexible(), spacing: Theme.Space.s)]
                LazyVGrid(columns: cols, spacing: Theme.Space.s) {
                    MacStatTile(title: "Yazılan gün", value: Self.number(i.daysWritten),
                                sub: i.firstDay.map { "\(String($0.prefix(4)))'den beri" } ?? "",
                                symbol: "book.closed.fill", tint: .rose)
                    MacStatTile(title: "Seri", value: i.streakCurrent == 0 ? "—" : "\(i.streakCurrent) gün",
                                sub: i.streakCurrent > 0 && !i.todayWritten ? "Bugün yazınca sürer" : "En uzun \(i.streakLongest) gün",
                                symbol: "flame.fill", tint: .ember)
                    MacStatTile(title: "Bu yıl", value: Self.number(i.daysThisYear),
                                sub: "gün yazıldı", symbol: "calendar", tint: .leaf)
                    MacStatTile(title: "Sözcük", value: Self.compact(i.words),
                                sub: i.daysWritten > 0 ? "Gün başına \(i.words / i.daysWritten)" : "",
                                symbol: "text.quote", tint: .iris)
                }
                .accessibilityElement(children: .contain)
            }
        }
        .task { await model.loadInsights() }
    }

    static func number(_ n: Int) -> String {
        n.formatted(.number.locale(Locale(identifier: "tr_TR")))
    }

    /// 512.000 → "512 bin", 1.240.000 → "1,2 milyon".
    static func compact(_ n: Int) -> String {
        if n >= 1_000_000 {
            return (Double(n) / 1_000_000).formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "tr_TR"))) + " milyon"
        }
        if n >= 10_000 { return "\(n / 1000) bin" }
        return number(n)
    }
}

/// Kenar sütunu kartlarının renk kimliği: üstten alta koyulaşan gradyan, üstünde beyaz yazı.
enum MacCardTint {
    case rose, ember, leaf, iris, sea

    var colors: [Color] {
        switch self {
        case .rose: [Color(red: 0.94, green: 0.38, blue: 0.50), Color(red: 0.72, green: 0.20, blue: 0.38)]
        case .ember: [Color(red: 0.99, green: 0.64, blue: 0.27), Color(red: 0.89, green: 0.37, blue: 0.16)]
        case .leaf: [Color(red: 0.33, green: 0.78, blue: 0.55), Color(red: 0.11, green: 0.55, blue: 0.45)]
        case .iris: [Color(red: 0.52, green: 0.50, blue: 0.97), Color(red: 0.34, green: 0.27, blue: 0.80)]
        case .sea: [Color(red: 0.30, green: 0.64, blue: 0.95), Color(red: 0.17, green: 0.40, blue: 0.82)]
        }
    }
    var gradient: LinearGradient { LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing) }
}

/// Tek özet kartı: küçük başlık, sağ üstte simgesi, büyük sayı, kısa alt yazı.
struct MacStatTile: View {
    var title: String
    var value: String
    var sub: String
    var symbol: String
    var tint: MacCardTint

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                Text(title)
                    .font(Theme.f(.caption).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: symbol)
                    .font(Theme.f(.callout).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .accessibilityHidden(true)
            }
            Spacer(minLength: Theme.Space.xs)
            Text(value)
                .font(Theme.f(.title2, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(sub)
                .font(Theme.f(.caption2).weight(.medium))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, Theme.Space.m - 2)
        .padding(.vertical, Theme.Space.s + 1)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .background(tint.gradient)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: tint.colors[1].opacity(0.25), radius: 6, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value). \(sub)")
    }
}
