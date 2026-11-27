import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Arka plan kaydının kilit ekranı kartı (ve Dynamic Island'lı telefonda ada görünümü).
/// iPhone 13'te ada yok: kart kilit ekranında ve bildirim merkezinde durur.
struct KayitCanliWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: KayitAttributes.self) { ctx in
            HStack(spacing: 12) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.red))
                VStack(alignment: .leading, spacing: 2) {
                    Text("İkarus dinliyor").font(.headline).foregroundStyle(.white)
                    Text(timerInterval: ctx.state.baslangic...Date.distantFuture, countsDown: false)
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Button(intent: KayitBitirIntent()) {
                    Label("Bitir", systemImage: "stop.fill").font(.subheadline.weight(.semibold))
                }
                .tint(.red)
                .buttonStyle(.borderedProminent)
            }
            .padding(16)
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Dinliyorum", systemImage: "mic.fill").foregroundStyle(.red)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: ctx.state.baslangic...Date.distantFuture, countsDown: false)
                        .monospacedDigit().frame(maxWidth: 60)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Button(intent: KayitBitirIntent()) { Label("Bitir", systemImage: "stop.fill") }
                        .tint(.red).buttonStyle(.borderedProminent)
                }
            } compactLeading: {
                Image(systemName: "mic.fill").foregroundStyle(.red)
            } compactTrailing: {
                Text(timerInterval: ctx.state.baslangic...Date.distantFuture, countsDown: false)
                    .monospacedDigit().frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "mic.fill").foregroundStyle(.red)
            }
        }
    }
}
