import SwiftUI
#if os(iOS)
import PhotosUI

// Telefonda fotoğraflar (21 Kas): günün fotoğrafları gün sayfasında ve Bugün'de kendi bölümünde,
// kayda bağlı olanlar kaydın altında. Ekleme Fotoğraflar arşivinden; görsel cihazda 2560 px JPEG'e
// indirilip gönderilir (Mac ile aynı yol: `AppModel.addPhotos`), aslı sunucudan Drive'a gider.

/// "Fotoğraflar" bölümü: günün (kayda bağlı olmayan) fotoğrafları + ekle düğmesi.
struct DayPhotosSection: View {
    @Environment(AppModel.self) private var model
    var key: String

    var body: some View {
        let own = model.days[key]?.photos.filter { $0.entryId == nil } ?? []
        let uploading = model.photoUploads[key] ?? 0
        PageSection(title: "Fotoğraflar") {
            if !own.isEmpty || uploading > 0 { AddPhotosButton(day: key) }
        } content: {
            if own.isEmpty && uploading == 0 {
                AddPhotosButton(day: key, wide: true)
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    if !own.isEmpty { PhotoStrip(photos: own, height: 104) }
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
}

/// Fotoğraflar arşivinden seçip güne (ya da bir kayda) ekler.
struct AddPhotosButton: View {
    @Environment(AppModel.self) private var model
    var day: String
    var entryId: String? = nil
    var wide = false
    /// Kısa düğmenin yazısı ("Ekle"); Yaz sayfasında "Fotoğraf ekle".
    var label = "Ekle"
    /// Seçim yapılınca (Yaz sayfası kapanır, yükleme sürer).
    var onPicked: (() -> Void)? = nil
    @State private var picked: [PhotosPickerItem] = []

    var body: some View {
        PhotosPicker(selection: $picked, maxSelectionCount: 20, matching: .images) {
            if wide {
                Label("Fotoğraf ekle", systemImage: "photo.badge.plus")
                    .font(Theme.ui).foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .card()
            } else {
                Label(label, systemImage: label == "Ekle" ? "plus" : "photo.badge.plus").font(Theme.ui)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
        .accessibilityLabel(entryId == nil ? "Güne fotoğraf ekle" : "Kayda fotoğraf ekle")
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            onPicked?()
            Task {
                var urls: [URL] = []
                for item in items {
                    guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("foto-\(UUID().uuidString).jpg")
                    if (try? data.write(to: url)) != nil { urls.append(url) }
                }
                guard !urls.isEmpty else { model.banner = "Fotoğraf okunamadı"; return }
                await model.addPhotos(urls, day: day, entryId: entryId)
                for u in urls { try? FileManager.default.removeItem(at: u) }
            }
        }
    }
}
#endif

/// Kaydın altında ona bağlı fotoğraflar (Akış ve gün sayfası).
struct EntryWithPhotos: View {
    var entry: Entry
    var photos: [Photo]
    var placeLabel: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            EntryRow(entry: entry, placeLabel: placeLabel)
            let shots = photos.filter { $0.entryId == entry.id }
            if !shots.isEmpty { PhotoStrip(photos: shots, height: 84).padding(.bottom, Theme.Space.xs) }
        }
    }
}
