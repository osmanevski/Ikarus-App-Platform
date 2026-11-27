import SwiftUI

// v1.8 fotoğraf görünümleri: Mac ve telefon ortak (önbellek, karo, görüntüleyici, şerit).

/// Küçük görsel önbelleği: tam boy bir kez iner, ızgara için küçültülür.
@MainActor final class PhotoThumbCache {
    static let shared = PhotoThumbCache()
    private var thumbs: [String: Image] = [:]
    private var full: [String: Data] = [:]

    func cached(_ id: String) -> Image? { thumbs[id] }

    func data(_ id: String, api: DefterAPI) async -> Data? {
        if let d = full[id] { return d }
        guard let d = try? await api.photoData(id: id) else { return nil }
        full[id] = d
        return d
    }

    func thumb(_ id: String, api: DefterAPI) async -> Image? {
        if let t = thumbs[id] { return t }
        // Önizleme sunucudan gelir (Drive'a gidilmez); eski fotoğrafta önizleme yoksa tam boy döner.
        guard let d = try? await api.photoData(id: id, small: true),
              let cg = await Task.detached(priority: .utility, operation: { PhotoPrep.thumbnail(d, maxPixel: 720) }).value
        else { return nil }
        let img = Image(decorative: cg, scale: 2)
        thumbs[id] = img
        return img
    }
}

/// Tek fotoğraf karosu: yüklenene kadar sakin bir zemin; sağ tık Aç / Sil.
struct PhotoTile: View {
    @Environment(AppModel.self) private var model
    var photo: Photo
    var height: CGFloat
    var onOpen: () -> Void
    @State private var image: Image?
    @State private var hover = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
        Button(action: onOpen) {
            Color.clear
                .frame(width: height * min(1.6, max(0.6, photo.aspect)), height: height)
                .background(Theme.sunk)
                .overlay { if let image { image.resizable().scaledToFill() } else { ProgressView().controlSize(.small) } }
                .clipShape(shape)
                .overlay(shape.strokeBorder(Theme.inkFaint.opacity(hover ? 0.6 : 0.25), lineWidth: 0.5))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .contextMenu {
            Button("Aç", systemImage: "arrow.up.left.and.arrow.down.right", action: onOpen)
            Divider()
            Button("Fotoğrafı Sil", systemImage: "trash", role: .destructive) { Task { await model.deletePhoto(photo) } }
        }
        .help(photo.takenAt.map { "Çekilme: " + DefterFormat.clock($0) } ?? "Fotoğraf")
        .accessibilityLabel("Fotoğraf" + (photo.takenAt.map { ", " + DefterFormat.clock($0) } ?? ""))
        .task(id: photo.id) {
            guard image == nil, let api = model.api else { return }
            if let hit = PhotoThumbCache.shared.cached(photo.id) { image = hit; return }
            image = await PhotoThumbCache.shared.thumb(photo.id, api: api)
        }
    }
}

/// Tam boy görüntüleyici: ok tuşlarıyla günün fotoğrafları arasında gezilir, Esc kapatır.
struct PhotoViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var photos: [Photo]
    @State var index: Int
    @State private var image: Image?

    var body: some View {
        let p = photos[min(index, photos.count - 1)]
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let image { image.resizable().scaledToFit() } else { ProgressView().tint(.white) }
            }
            #if os(macOS)
            .frame(minWidth: 720, minHeight: 520)
            #else
            .gesture(DragGesture(minimumDistance: 30).onEnded { v in
                if v.translation.width < -40 { _ = step(1) } else if v.translation.width > 40 { _ = step(-1) }
                else if v.translation.height > 80 { dismiss() }
            })
            #endif
            HStack(spacing: Theme.Space.m) {
                Text([DefterFormat.dayTitle(p.day), p.takenAt.map(DefterFormat.clock)].compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                if photos.count > 1 {
                    Text("\(index + 1) / \(photos.count)").font(Theme.meta.monospacedDigit()).foregroundStyle(Theme.free)
                }
                Spacer()
                Button("Sil", systemImage: "trash", role: .destructive) {
                    Task { await model.deletePhoto(p) }
                    dismiss()
                }
                Button("Kapat") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(Theme.Space.m)
        }
        .background(.background)
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .task(id: p.id) {
            // Önce elde olan önizleme (anında); tam boy Drive'dan gelince yerini alır.
            image = PhotoThumbCache.shared.cached(p.id)
            guard let api = model.api, let d = await PhotoThumbCache.shared.data(p.id, api: api),
                  let cg = PhotoPrep.thumbnail(d, maxPixel: 2560) else { return }
            image = Image(decorative: cg, scale: 2)
        }
    }

    func step(_ by: Int) -> KeyPress.Result {
        let n = index + by
        guard photos.indices.contains(n) else { return .ignored }
        index = n
        return .handled
    }
}

/// Bir dizi fotoğrafı satır satır dizer; tıklanan görüntüleyicide açılır.
struct PhotoStrip: View {
    var photos: [Photo]
    var height: CGFloat = 96
    @State private var open: Int?

    var body: some View {
        FlowLayout(spacing: Theme.Space.s) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { i, p in
                PhotoTile(photo: p, height: height) { open = i }
            }
        }
        .sheet(item: Binding(get: { open.map { OpenIndex(i: $0) } }, set: { open = $0?.i })) { o in
            PhotoViewer(photos: photos, index: o.i)
        }
    }

    struct OpenIndex: Identifiable { var i: Int; var id: Int { i } }
}

