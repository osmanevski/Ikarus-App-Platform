import SwiftUI
import AppKit

/// Takvim görünümlerinin süzgeci: araç çubuğunda tek simge, açılınca Takvim uygulamasındaki
/// takvim listesi gibi onay kutuları (konum kayıtları, kayıtlar, kaynağa göre takvimler).
/// Yer kaplamaz; bir şey gizliyken simge dolu çizilir. Seçim bu Mac'te hatırlanır.
struct MacCalendarFilterMenu: View {
    @Environment(MacNav.self) private var nav

    var body: some View {
        let c = nav.calendar
        Menu {
            Toggle(isOn: Binding(get: { c.showStays }, set: { c.showStays = $0 })) {
                Label("Konum kayıtları", systemImage: "mappin.and.ellipse")
            }
            Toggle(isOn: Binding(get: { c.showEntries }, set: { c.showEntries = $0 })) {
                Label("Kayıtlar", systemImage: "waveform")
            }
            let sources = Dictionary(grouping: c.calendars, by: \.source)
            ForEach(sources.keys.sorted(), id: \.self) { src in
                Section(src) {
                    ForEach(sources[src] ?? []) { cal in
                        Toggle(isOn: Binding(get: { !c.hiddenCalendars.contains(cal.id) },
                                             set: { c.setCalendar(cal.id, shown: $0) })) {
                            Label { Text(cal.title) } icon: { Image(nsImage: Self.dot(cal.color)) }
                        }
                    }
                }
            }
            if c.isFiltering {
                Divider()
                Button("Hepsini göster") {
                    c.showStays = true; c.showEntries = true; c.hiddenCalendars = []
                }
            }
        } label: {
            Label("Göster", systemImage: c.isFiltering
                  ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .menuIndicator(.hidden)
        .help("Neler görünsün: konum kayıtları, kayıtlar, takvimler")
    }

    /// Menüde takvim rengini taşıyan küçük daire (menü simgeleri şablon çizilir; renkli görüntü gerekir).
    static func dot(_ rgb: [Double]?) -> NSImage {
        let color = rgb.map { NSColor(srgbRed: $0[0], green: $0[1], blue: $0[2], alpha: 1) } ?? .systemGray
        let img = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { r in
            color.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)).fill(); return true
        }
        img.isTemplate = false
        return img
    }
}

/// İzleme dörtgeninde iki parmakla yatay kaydırma, Takvim'in hafta görünümü gibi: içerik parmağı
/// izler (`onMove`), bırakınca `onEnd` en yakın güne oturtur. Hareketin yönü ilk birkaç noktada
/// kilitlenir: dikey başlayan kaydırma saat ızgarasına aynen gider.
struct MacHorizontalSwipe: NSViewRepresentable {
    var onMove: (CGFloat) -> Void
    var onEnd: (CGFloat) -> Void   // son hız (pt/olay)

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        let c = context.coordinator
        c.view = v; c.onMove = onMove; c.onEnd = onEnd
        c.start()
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {
        context.coordinator.onMove = onMove
        context.coordinator.onEnd = onEnd
    }

    static func dismantleNSView(_ v: NSView, coordinator: Coordinator) { coordinator.stop() }

    @MainActor final class Coordinator {
        weak var view: NSView?
        var onMove: (CGFloat) -> Void = { _ in }
        var onEnd: (CGFloat) -> Void = { _ in }
        private var monitor: Any?
        private enum Lock { case none, horizontal, vertical }
        private var lock = Lock.none
        private var sumX: CGFloat = 0
        private var sumY: CGFloat = 0
        private var lastDX: CGFloat = 0

        func start() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                guard let self else { return e }
                return self.handle(e) ? nil : e
            }
        }

        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }

        /// true: olay yutuldu (yatay kaydırma bizim).
        private func handle(_ e: NSEvent) -> Bool {
            guard let v = view, let w = v.window, e.window == w, e.hasPreciseScrollingDeltas else { return false }
            // Parmak kalkınca süren ivme: yatay kilitliyse yutulur (oturma zaten başladı).
            if !e.momentumPhase.isEmpty { return lock == .horizontal }
            if e.phase == .began {
                guard v.bounds.contains(v.convert(e.locationInWindow, from: nil)) else { lock = .vertical; return false }
                lock = .none; sumX = 0; sumY = 0; lastDX = 0
            }
            if e.phase == .ended || e.phase == .cancelled {
                let was = lock
                if was == .horizontal { onEnd(lastDX) }
                lock = .none
                return was == .horizontal
            }
            switch lock {
            case .vertical: return false
            case .horizontal:
                lastDX = e.scrollingDeltaX
                onMove(e.scrollingDeltaX)
                return true
            case .none:
                sumX += e.scrollingDeltaX; sumY += e.scrollingDeltaY
                guard abs(sumX) + abs(sumY) > 6 else { return false }
                if abs(sumX) > abs(sumY) * 1.2 {
                    lock = .horizontal
                    lastDX = e.scrollingDeltaX
                    onMove(sumX)
                    return true
                }
                lock = .vertical
                return false
            }
        }
    }
}
