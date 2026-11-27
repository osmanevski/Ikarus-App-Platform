import Foundation
import Observation
#if os(iOS)
import Photos
#endif

/// Fotoğraflar kitaplığındaki çekimlerin yalnız saati ve konumu (Osman, 23 Kas 2026:
/// "fotoğraf taşımaya gerek yok"). Görüntü okunmaz, sunucuya gitmez; her çekim bir
/// `photo` konum noktası olur ve günün durak çizelgesine katılır.
///
/// İlk açılışta bütün kitaplık taranır (eski günlerin rotası da dolsun), sonra her
/// açılışta son 3 günle birlikte yalnız yeni çekimler. Kimlik çekimin yerel kimliğinden
/// türetilir; aynı çekim iki kez gönderilse de sunucu tek kayıt tutar.
@MainActor
@Observable
public final class PhotoLocations {
    public enum Access: Sendable {
        case off, notAsked, full, limited, denied, unavailable

        public var title: String {
            switch self {
            case .off: "Kapalı"
            case .notAsked: "Sorulmadı"
            case .full: "Bütün fotoğraflar"
            case .limited: "Seçili fotoğraflar"
            case .denied: "İzin yok"
            case .unavailable: "Bu cihazda yok"
            }
        }
    }

    private static let enabledKey = "photoLocations.enabled"
    private static let cursorKey = "photoLocations.cursor"
    private static let rescan: TimeInterval = 3 * 86_400

    private let sink: LocationSink
    public private(set) var access: Access = .off
    public private(set) var scanning = false
    public private(set) var lastScan: (date: Date, found: Int)?
    public var onNewPoints: (() -> Void)?

    public var enabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    public init(sink: LocationSink) {
        self.sink = sink
        refreshAccess()
    }

    func refreshAccess() {
        #if os(iOS)
        guard enabled else { access = .off; return }
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: access = .full
        case .limited: access = .limited
        case .denied, .restricted: access = .denied
        case .notDetermined: access = .notAsked
        @unknown default: access = .denied
        }
        #else
        access = .unavailable
        #endif
    }

    /// Ayarlar'daki düğme: izni ister, açar ve ilk taramayı başlatır.
    public func enable() async {
        #if os(iOS)
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        refreshAccess()
        await scan()
        #endif
    }

    public func disable() {
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        refreshAccess()
    }

    /// Yeni çekimleri kuyruğa koyar. İzin yoksa ya da kapalıysa hiçbir şey yapmaz.
    public func scan() async {
        #if os(iOS)
        refreshAccess()
        guard access == .full || access == .limited, !scanning else { return }
        scanning = true
        defer { scanning = false }
        let stored = UserDefaults.standard.object(forKey: Self.cursorKey) as? Date
        let since = stored.map { $0.addingTimeInterval(-Self.rescan) }
        let (points, newest) = await Task.detached(priority: .utility) { Self.collect(since: since) }.value
        if !points.isEmpty {
            // Kuyruk tek dosyada tutulur: büyük ilk taramayı parça parça yaz.
            var i = 0
            while i < points.count {
                await sink.store(Array(points[i..<min(i + 2000, points.count)]))
                i += 2000
            }
            onNewPoints?()
        }
        if let newest, newest > (stored ?? .distantPast) {
            UserDefaults.standard.set(newest, forKey: Self.cursorKey)
        }
        lastScan = (Date(), points.count)
        #endif
    }

    #if os(iOS)
    nonisolated static func collect(since: Date?) -> ([LocationPoint], Date?) {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        if let since { opts.predicate = NSPredicate(format: "creationDate > %@", since as NSDate) }
        let assets = PHAsset.fetchAssets(with: opts)
        var out: [LocationPoint] = []
        var newest: Date?
        assets.enumerateObjects { a, _, _ in
            guard let ts = a.creationDate else { return }
            newest = max(newest ?? ts, ts)
            // Ekran görüntüsünün konumu çekim yeri değildir.
            if a.mediaSubtypes.contains(.photoScreenshot) { return }
            guard let loc = a.location else { return }
            let lat = loc.coordinate.latitude, lon = loc.coordinate.longitude
            let acc = loc.horizontalAccuracy > 0 ? loc.horizontalAccuracy : 50
            guard VisitPoints.isValid(lat: lat, lon: lon, acc: acc), lat != 0 || lon != 0 else { return }
            out.append(LocationPoint(id: stableId(a.localIdentifier), ts: ts, lat: lat, lon: lon,
                                     acc: acc, source: .photo))
        }
        return (out, newest)
    }
    #endif

    /// Çekimin yerel kimliğinden ad tabanlı UUID: aynı fotoğraf → aynı nokta.
    nonisolated static func stableId(_ localIdentifier: String) -> String {
        VisitPoints.uuid(from: "defter-photo|" + localIdentifier)
    }
}
