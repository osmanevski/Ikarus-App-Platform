import AppIntents
import SwiftUI
import WidgetKit

/// Denetim Merkezi ve kilit ekranı düğmesi: İkarus'la sesli not (Siri'siz, anında).
struct KayitKontrol: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "IkarusKayitKontrol") {
            ControlWidgetButton(action: KayitDugmeIntent()) {
                // İkarus kanadı, özel sembol (26 Kas). İlk deneme yalnız Regular-M içeriyordu ve Denetim
                // Merkezi'nde görünmedi; bu şablon v3 (Ultralight/Regular/Black-S → tüm boyut ve ağırlıklar).
                Label("İkarus kayıt", image: "ikarus.kanat")
            }
        }
        .displayName("İkarus kayıt")
        .description("Uygulamayı açmadan sesli not; kayıt sürerken basınca biter.")
    }
}
