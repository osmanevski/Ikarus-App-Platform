#if os(iOS)
import Foundation
import WidgetKit

/// Uygulamadan widget'a: yeni konum ya da kayıt sunucuya ulaşınca bugünü yeniden çeksin.
enum WidgetLink {
    static func reload() { WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.kind) }
}
#endif
