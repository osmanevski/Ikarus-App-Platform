import WidgetKit
import SwiftUI

/// Hızlı not (Osman, 25 Kas 2026: "Notion widget'ı yerine hızlı not alma olsun"): Bugün sekmesindeki
/// Konuş, Yaz ve İkarus düğmeleri ana ekranda. Veri çekmez; her düğme uygulamayı o işle açar.
struct IkarusHizliNot: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "IkarusHizliNot", provider: SabitProvider()) { _ in
            HizliNotView()
                .containerBackground(for: .widget) { WidgetZemin() }
        }
        .configurationDisplayName("Hızlı not")
        .description("Konuş, yaz ya da İkarus'a sor.")
        .supportedFamilies([.systemSmall])
    }
}

struct SabitEntry: TimelineEntry { var date = Date() }

struct SabitProvider: TimelineProvider {
    func placeholder(in context: Context) -> SabitEntry { SabitEntry() }
    func getSnapshot(in context: Context, completion: @escaping (SabitEntry) -> Void) { completion(SabitEntry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SabitEntry>) -> Void) {
        completion(Timeline(entries: [SabitEntry()], policy: .never))
    }
}

struct HizliNotView: View {
    @Environment(\.colorScheme) private var scheme
    static let kayit = URL(string: "ikarus://kayit")!
    static let yaz = URL(string: "ikarus://yaz")!
    static let sor = URL(string: "ikarus://sor")!

    var body: some View {
        VStack(spacing: 7) {
            // Birincil: Konuş (uygulamadaki gibi mürekkep dolgulu).
            // Uygulamayı açmadan kayıt (kilit ekranı kartı + Bitir); 26 Kas.
            Button(intent: KayitDugmeIntent()) {
                Label("Konuş", systemImage: "mic.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            HStack(spacing: 7) {
                Link(destination: Self.yaz) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("Yaz")
                Link(destination: Self.sor) {
                    Image("IkarusKanat").resizable().scaledToFit().frame(width: 22, height: 22)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("İkarus'a sor")
            }
        }
        .widgetURL(Self.yaz)
    }
}

#Preview(as: .systemSmall) { IkarusHizliNot() } timeline: { SabitEntry() }
