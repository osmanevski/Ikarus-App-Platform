import SwiftUI
import Photos
#if os(iOS)
import UIKit
typealias LibraryImage = UIImage
extension Image { init(library i: UIImage) { self.init(uiImage: i) } }
#else
import AppKit
typealias LibraryImage = NSImage
extension Image { init(library i: NSImage) { self.init(nsImage: i) } }
#endif

/// Durakta çekilen fotoğraflar, doğrudan cihazın (telefon ya da Mac) Fotoğraflar kitaplığından (Osman, 23 Kas 2026:
/// "fotoğraf taşımaya gerek yok"). Hiçbir şey kopyalanmaz ya da sunucuya gitmez: durağın saat
/// aralığında ve yerine yakın çekilmiş kareler kitaplıkta sorgulanır, küçük önizlemesi ve tam boyu
/// buradan (gerekirse iCloud'dan) gelir. Fotoğraf izni yoksa görünüm hiçbir şey çizmez.
enum LibraryPhotos {
    /// Kare durağın yerine bu kadar yakınsa o durağın sayılır (sunucudaki sayımla aynı ölçek).
    static let radius: CLLocationDistance = 200

    /// Mac'te izin, durak fotoğrafının gerektiği yerde bir kez sorulur (telefonda Ayarlar'daki
    /// "Fotoğraf konumları" düğmesi sorar).
    static func askIfNeeded() async {
        #if os(macOS)
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined {
            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        #endif
    }

    static var allowed: Bool {
        let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return s == .authorized || s == .limited
    }

    /// Durağın [başlangıç, bitiş] aralığında ve yerinin 200 m yakınında çekilmiş kareler, saat sırasıyla.
    /// Konumsuz kare ve ekran görüntüsü alınmaz: durakta çekildiği bilinmez.
    static func assets(for stay: Stay) -> [PHAsset] {
        guard allowed else { return [] }
        let end = stay.end ?? Date()
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@",
                                     stay.start as NSDate, end as NSDate)
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let center = CLLocation(latitude: stay.place.lat, longitude: stay.place.lon)
        var out: [PHAsset] = []
        PHAsset.fetchAssets(with: opts).enumerateObjects { a, _, _ in
            guard !a.mediaSubtypes.contains(.photoScreenshot), let loc = a.location,
                  loc.distance(from: center) <= radius else { return }
            out.append(a)
        }
        return out
    }
}

/// Durağın altında kitaplıktan küçük kare şeridi; dokununca tam ekran.
struct StayLibraryPhotos: View {
    var stay: Stay
    var height: CGFloat = 72
    /// Şeritte en çok bu kadar kare; fazlası "+N" ile tam ekranda.
    var limit = 8
    @State private var assets: [PHAsset] = []
    @State private var open: Int?

    var body: some View {
        Group {
            if assets.isEmpty {
                // Boş Group çizilmez ve .task hiç çalışmaz: sorgu başlasın diye görünmez yer tutucu.
                Color.clear.frame(height: 0)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.xs) {
                        ForEach(Array(assets.prefix(limit).enumerated()), id: \.element.localIdentifier) { i, a in
                            Button { open = i } label: {
                                AssetThumb(asset: a, side: height)
                                    .overlay(alignment: .bottomTrailing) {
                                        if i == limit - 1, assets.count > limit {
                                            Text("+\(assets.count - limit)")
                                                .font(Theme.caption.weight(.semibold)).foregroundStyle(.white)
                                                .padding(4).background(.black.opacity(0.45), in: Capsule()).padding(4)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Fotoğraf \(i + 1) / \(assets.count)")
                        }
                    }
                }
                .holdsDaySwipe()
                .sheet(item: Binding(get: { open.map { PhotoStrip.OpenIndex(i: $0) } }, set: { open = $0?.i })) { o in
                    AssetViewer(assets: assets, index: o.i)
                }
            }
        }
        .task(id: stay.id + "\(stay.end?.timeIntervalSince1970 ?? 0)") {
            await LibraryPhotos.askIfNeeded()
            let s = stay
            assets = await Task.detached(priority: .utility) { LibraryPhotos.assets(for: s) }.value
        }
    }
}

/// Kitaplıktaki tek karenin küçük önizlemesi (kare kırpılmış).
struct AssetThumb: View {
    var asset: PHAsset
    var side: CGFloat
    @State private var image: LibraryImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            Theme.inkSecondary.opacity(0.12)
            if let image {
                Image(library: image).resizable().scaledToFill()
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: asset.localIdentifier) {
            let o = PHImageRequestOptions()
            o.deliveryMode = .opportunistic
            o.resizeMode = .fast
            o.isNetworkAccessAllowed = true
            let size = CGSize(width: side * scale, height: side * scale)
            for await img in AssetThumb.images(asset, size: size, mode: .aspectFill, options: o) {
                image = img
            }
        }
    }

    /// PHImageManager önce bulanık, sonra net kare verebilir: ikisini de akıtır.
    static func images(_ a: PHAsset, size: CGSize, mode: PHImageContentMode,
                       options: PHImageRequestOptions) -> AsyncStream<LibraryImage> {
        AsyncStream { cont in
            let id = PHImageManager.default().requestImage(for: a, targetSize: size, contentMode: mode,
                                                          options: options) { img, info in
                if let img { cont.yield(img) }
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !degraded || info?[PHImageErrorKey] != nil || (info?[PHImageCancelledKey] as? Bool) == true {
                    cont.finish()
                }
            }
            cont.onTermination = { _ in PHImageManager.default().cancelImageRequest(id) }
        }
    }
}

#if os(iOS)
/// Tam ekran: kaydırılarak gezilir; büyük kare gerekirse iCloud'dan iner.
struct AssetViewer: View {
    var assets: [PHAsset]
    @State var index: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(Array(assets.enumerated()), id: \.element.localIdentifier) { i, a in
                    AssetFull(asset: a).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Color.black.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Kapat") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    if assets.indices.contains(index), let d = assets[index].creationDate {
                        Text(d.formatted(.dateTime.hour().minute())).foregroundStyle(.white)
                    }
                }
            }
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }
}

#else
/// Mac: büyük pencere; ok tuşları ya da düğmelerle gezilir.
struct AssetViewer: View {
    var assets: [PHAsset]
    @State var index: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Kapat") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if assets.indices.contains(index), let d = assets[index].creationDate {
                    Text(d.formatted(.dateTime.hour().minute())).foregroundStyle(.secondary)
                }
                Text("\(index + 1) / \(assets.count)").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button { index = max(0, index - 1) } label: { Image(systemName: "chevron.left") }
                    .keyboardShortcut(.leftArrow, modifiers: []).disabled(index == 0)
                Button { index = min(assets.count - 1, index + 1) } label: { Image(systemName: "chevron.right") }
                    .keyboardShortcut(.rightArrow, modifiers: []).disabled(index >= assets.count - 1)
            }
            .padding(Theme.Space.m)
            if assets.indices.contains(index) {
                AssetFull(asset: assets[index]).id(assets[index].localIdentifier)
            }
        }
        .frame(minWidth: 720, minHeight: 540)
        .background(Color.black)
    }
}

#endif

struct AssetFull: View {
    var asset: PHAsset
    @State private var image: LibraryImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { g in
            ZStack {
                if let image {
                    Image(library: image).resizable().scaledToFit()
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .task(id: asset.localIdentifier) {
                let o = PHImageRequestOptions()
                o.deliveryMode = .opportunistic
                o.isNetworkAccessAllowed = true
                let px = max(g.size.width, g.size.height) * scale
                for await img in AssetThumb.images(asset, size: CGSize(width: px, height: px), mode: .aspectFit, options: o) {
                    image = img
                }
            }
        }
    }
}
