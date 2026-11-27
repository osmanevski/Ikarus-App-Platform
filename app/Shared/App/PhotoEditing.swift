import Foundation

// v1.8: fotoğraf ekleme / silme ve günlüğün özet sayıları (AppModel'in parçası).

public extension AppModel {
    /// Dosyalardan fotoğraf ekler (güne ya da `entryId` verilirse o karta). Görseller cihazda
    /// 2560 px JPEG'e indirilir; sırayla gönderilir, sonunda gün yeniden yüklenir.
    @MainActor func addPhotos(_ urls: [URL], day: String, entryId: String? = nil) async {
        guard let api else { banner = APIError.notConfigured.localizedDescription; return }
        let images = urls.filter { PhotoPrep.isImage($0) }
        guard !images.isEmpty else { banner = "Yalnız fotoğraf eklenebilir"; return }
        photoUploads[day, default: 0] += images.count
        var added = 0, failed: String?
        for url in images {
            defer { photoUploads[day, default: 1] -= 1 }
            let secured = url.startAccessingSecurityScopedResource()
            let prepared = await Task.detached(priority: .userInitiated) { PhotoPrep.prepare(url: url) }.value
            if secured { url.stopAccessingSecurityScopedResource() }
            guard let p = prepared else { failed = "\(url.lastPathComponent) okunamadı"; continue }
            let meta = PhotoMeta(day: day, entryId: entryId, width: p.width, height: p.height, takenAt: p.takenAt)
            do { _ = try await api.uploadPhoto(meta: meta, data: p.data, thumb: p.thumb); added += 1 }
            catch { failed = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        }
        if photoUploads[day] == 0 { photoUploads[day] = nil }
        await load(day)
        if let failed { banner = added > 0 ? "\(added) fotoğraf eklendi; biri eklenemedi: \(failed)" : "Fotoğraf eklenemedi: \(failed)" }
        else { banner = added == 1 ? "Fotoğraf eklendi" : "\(added) fotoğraf eklendi" }
        Task { await loadInsights() }
    }

    /// Fotoğraf silme: hemen gider, bant "Geri al" sunar (dosya sunucuda kalır).
    @MainActor func deletePhoto(_ p: Photo) async {
        guard let api else { return }
        do {
            try await api.deletePhoto(id: p.id)
            await load(p.day)
            banner = "Fotoğraf silindi"
            bannerUndo = { [weak self] in
                try? await api.restorePhoto(id: p.id)
                await self?.load(p.day)
            }
        } catch {
            banner = "Silinemedi: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }

    @MainActor func loadInsights() async {
        guard let api else { return }
        if let i = try? await api.insights() { insights = i }
    }
}

public extension PhotoPrep {
    static func isImage(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "gif"].contains(ext)
    }
}
