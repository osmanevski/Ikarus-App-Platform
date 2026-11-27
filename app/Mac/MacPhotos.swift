import SwiftUI
import UniformTypeIdentifiers

// v1.8: fotoğraflar (Apple Günlük kalıbı). Güne ya da bir kayıt kartına eklenir: sürükle-bırak
// (Finder, Fotoğraflar) ya da `+` ile dosya seçici. Gün fotoğrafları Günlük sütununda belgenin
// altında ızgara; kart fotoğrafları kartın altında şerit. Tıklayınca tam boy açılır.

/// Günün fotoğrafları (bir karta bağlı olmayanlar): Günlük sütununda belgenin altında.
/// Yükleme sürerken sayısı görünür.
struct MacDayPhotos: View {
    @Environment(AppModel.self) private var model
    var day: Day

    var body: some View {
        let own = day.photos.filter { $0.entryId == nil }
        let uploading = model.photoUploads[day.day] ?? 0
        if !own.isEmpty || uploading > 0 {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                if !own.isEmpty { PhotoStrip(photos: own, height: 132) }
                if uploading > 0 {
                    HStack(spacing: Theme.Space.s) {
                        ProgressView().controlSize(.small)
                        Text(uploading == 1 ? "Fotoğraf ekleniyor…" : "\(uploading) fotoğraf ekleniyor…")
                            .font(Theme.meta).foregroundStyle(Theme.free)
                    }
                }
            }
            .cardPadded()
        }
    }
}

/// Sütun başlığındaki `+`: dosya seçiciyle güne fotoğraf ekler.
struct MacAddPhotoButton: View {
    @Environment(AppModel.self) private var model
    var day: String
    var entryId: String? = nil
    @State private var picking = false

    var body: some View {
        Button { picking = true } label: { Image(systemName: "photo.badge.plus") }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .help(entryId == nil ? "Güne fotoğraf ekle (ya da sürükle bırak)" : "Karta fotoğraf ekle")
            .accessibilityLabel("Fotoğraf ekle")
            .fileImporter(isPresented: $picking, allowedContentTypes: [.image], allowsMultipleSelection: true) { r in
                if case .success(let urls) = r, !urls.isEmpty {
                    Task { await model.addPhotos(urls, day: day, entryId: entryId) }
                }
            }
    }
}

/// Sürükle-bırak hedefi: Finder'dan dosya, Fotoğraflar'dan görsel. Üzerine gelince ince vurgu.
struct PhotoDropTarget: ViewModifier {
    @Environment(AppModel.self) private var model
    var day: String
    var entryId: String? = nil
    var radius: CGFloat = Theme.radius
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                        .overlay(alignment: .top) {
                            Label(entryId == nil ? "Güne ekle" : "Bu karta ekle", systemImage: "photo.badge.plus")
                                .font(Theme.meta.weight(.semibold)).foregroundStyle(Theme.accent)
                                .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.xs)
                                .background(.regularMaterial, in: Capsule())
                                .padding(.top, Theme.Space.s)
                        }
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL, .image], isTargeted: $targeted) { providers in
                Task {
                    let urls = await PhotoDrop.urls(from: providers)
                    if !urls.isEmpty { await model.addPhotos(urls, day: day, entryId: entryId) }
                }
                return true
            }
    }
}

extension View {
    func photoDrop(day: String, entryId: String? = nil, radius: CGFloat = Theme.radius) -> some View {
        modifier(PhotoDropTarget(day: day, entryId: entryId, radius: radius))
    }
}

/// Bırakılan öğelerden dosya yolları: dosya ise kendisi, görsel verisi ise geçici dosya.
enum PhotoDrop {
    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        var out: [URL] = []
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = await fileURL(p), PhotoPrep.isImage(url) {
                out.append(url)
            } else if p.hasItemConformingToTypeIdentifier(UTType.image.identifier), let url = await imageFile(p) {
                out.append(url)
            }
        }
        return out
    }

    static func fileURL(_ p: NSItemProvider) async -> URL? {
        await withCheckedContinuation { c in
            _ = p.loadObject(ofClass: URL.self) { url, _ in c.resume(returning: url) }
        }
    }

    static func imageFile(_ p: NSItemProvider) async -> URL? {
        await withCheckedContinuation { c in
            p.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { src, _ in
                guard let src else { c.resume(returning: nil); return }
                // Sağlayıcının dosyası geri dönünce silinir: kopyası alınır.
                let ext = src.pathExtension.isEmpty ? "jpg" : src.pathExtension
                let dst = FileManager.default.temporaryDirectory.appendingPathComponent("birakilan-\(UUID().uuidString).\(ext)")
                try? FileManager.default.copyItem(at: src, to: dst)
                c.resume(returning: FileManager.default.fileExists(atPath: dst.path) ? dst : nil)
            }
        }
    }
}
