import Foundation
import CoreLocation
import Observation

/// Konum noktalarının gittiği yer (gerçekte `UploadQueue`; testte sahte).
public protocol LocationSink: Sendable {
    func store(_ points: [LocationPoint]) async
}

extension UploadQueue: LocationSink {
    public func store(_ points: [LocationPoint]) async { enqueue(points: points) }
}

/// Konum izni için sıradaki adım (düğmenin ne yapacağı).
public enum LocationPermissionAction: Sendable {
    case ask, askAlways, openSettings
    public var title: String {
        switch self {
        case .ask: "Konumu aç"
        case .askAlways: "\"Her zaman\" iznini ver"
        case .openSettings: "Ayarlar'da aç"
        }
    }
}

public enum LocationPermission: String, Sendable {
    case notDetermined, denied, restricted, whenInUse, always, unavailable

    public var title: String {
        switch self {
        case .notDetermined: "Sorulmadı"
        case .denied: "Kapalı"
        case .restricted: "Kısıtlı"
        case .whenInUse: "Yalnız kullanırken"
        case .always: "Her zaman"
        case .unavailable: "Bu cihazda yok"
        }
    }
}

#if os(iOS)
import UIKit

/// Pil dostu konum: CLVisit (varış/ayrılış) + önemli yer değişikliği (~500 m).
/// Her olayda bir kez hassas konum ister (`requestLocation`), sürekli GPS açmaz.
/// Noktalar API `points` biçiminde diske (kuyruğa) yazılır.
@MainActor
@Observable
public final class LocationService: NSObject, CLLocationManagerDelegate {
    public private(set) var permission: LocationPermission = .notDetermined
    public private(set) var isMonitoring = false
    public private(set) var lastFix: CLLocation?
    public private(set) var lastEvent: Date?

    private let manager = CLLocationManager()
    private let sink: LocationSink
    /// Olaydan sonra istenen tek hassas konumun kaynağı.
    private var pendingRefine = false
    private var fixWaiters: [CheckedContinuation<CLLocation?, Never>] = []
    public var onNewPoints: (() -> Void)?

    public init(sink: LocationSink) {
        self.sink = sink
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.pausesLocationUpdatesAutomatically = true
        manager.activityType = .other
        permission = Self.map(manager.authorizationStatus)
    }

    static func map(_ s: CLAuthorizationStatus) -> LocationPermission {
        switch s {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        case .authorizedWhenInUse: .whenInUse
        case .authorizedAlways: .always
        @unknown default: .unavailable
        }
    }

    static let alwaysAskedKey = "location.alwaysAsked"

    /// Sıradaki adım. iOS "her zaman" istemini yalnız bir kez gösterir; sonrası
    /// ve ret yalnız Ayarlar'dan değişir (önceden düğme bu durumda hiçbir şey yapmıyordu).
    public var nextAction: LocationPermissionAction? {
        switch permission {
        case .notDetermined: .ask
        case .whenInUse: UserDefaults.standard.bool(forKey: Self.alwaysAskedKey) ? .openSettings : .askAlways
        case .denied: .openSettings
        case .restricted, .always, .unavailable: nil
        }
    }

    /// iOS iki aşamalı ister: önce "kullanırken", sonra "her zaman"; ikisi de geçtiyse Ayarlar.
    public func requestPermission() {
        switch nextAction {
        case .ask: manager.requestWhenInUseAuthorization()
        case .askAlways:
            UserDefaults.standard.set(true, forKey: Self.alwaysAskedKey)
            manager.requestAlwaysAuthorization()
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        case nil: break
        }
    }

    /// Ekranda: arka planda olay yalnız "her zaman" izniyle gelir.
    public var monitoringTitle: String {
        guard isMonitoring else { return "Kapalı" }
        return permission == .always ? "Açık (ziyaret + önemli değişiklik)" : "Yalnız uygulama açıkken"
    }

    public func startMonitoring() {
        guard permission == .always || permission == .whenInUse else { return }
        if permission == .always {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = false
        }
        manager.startMonitoringVisits()
        if CLLocationManager.significantLocationChangeMonitoringAvailable() {
            manager.startMonitoringSignificantLocationChanges()
        }
        isMonitoring = true
    }

    public func stopMonitoring() {
        manager.stopMonitoringVisits()
        manager.stopMonitoringSignificantLocationChanges()
        isMonitoring = false
    }

    /// Kayıt anının konumu: son 2 dakikadaki iyi bir konum varsa o, yoksa tek istek (en çok ~8 sn).
    public func currentFix() async -> CLLocation? {
        if let l = lastFix, -l.timestamp.timeIntervalSinceNow < 120, l.horizontalAccuracy <= 100 { return l }
        guard permission == .always || permission == .whenInUse else { return lastFix }
        return await withCheckedContinuation { c in
            fixWaiters.append(c)
            manager.requestLocation()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                self.resolveWaiters(self.lastFix)
            }
        }
    }

    private func resolveWaiters(_ l: CLLocation?) {
        let w = fixWaiters; fixWaiters = []
        w.forEach { $0.resume(returning: l) }
    }

    private func save(_ points: [LocationPoint]) {
        guard !points.isEmpty else { return }
        lastEvent = Date()
        let sink = self.sink
        Task {
            await sink.store(points)
            await MainActor.run { self.onNewPoints?() }
        }
    }

    static func point(_ l: CLLocation, source: PointSource, ts: Date? = nil) -> LocationPoint {
        LocationPoint(ts: ts ?? l.timestamp, lat: l.coordinate.latitude, lon: l.coordinate.longitude,
                      acc: max(0, l.horizontalAccuracy), source: source,
                      speed: l.speed >= 0 ? l.speed : nil)
    }

    /// Kayıt anının noktası da çizelgeye girsin.
    public func recordPoint(_ l: CLLocation) {
        guard VisitPoints.isValid(lat: l.coordinate.latitude, lon: l.coordinate.longitude, acc: l.horizontalAccuracy) else { return }
        save([Self.point(l, source: .record)])
    }

    // MARK: CLLocationManagerDelegate

    nonisolated public func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let s = m.authorizationStatus
        Task { @MainActor in
            self.permission = Self.map(s)
            if self.permission == .always || self.permission == .whenInUse { self.startMonitoring() }
        }
    }

    nonisolated public func locationManager(_ m: CLLocationManager, didVisit visit: CLVisit) {
        Task { @MainActor in
            // Sabit kimlik + geçersiz ziyaret elenir (VisitPoints, H3).
            let pts = VisitPoints.points(
                arrival: visit.arrivalDate == .distantPast ? nil : visit.arrivalDate,
                departure: visit.departureDate == .distantFuture ? nil : visit.departureDate,
                lat: visit.coordinate.latitude, lon: visit.coordinate.longitude,
                acc: visit.horizontalAccuracy)
            if !pts.isEmpty { self.save(pts) }
            self.pendingRefine = true
            m.requestLocation()
        }
    }

    nonisolated public func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard let last = locations.last else { return }
            self.lastFix = last
            self.resolveWaiters(last)
            // Önemli yer değişikliği olayları da buraya düşer; ayrıca bir olaydan
            // sonra istenen tek hassas konum. İkisi de "significant" olarak gider.
            // Geçersiz konum (acc < 0) "acc 0" diye yazılmasın.
            let valid = locations.filter {
                VisitPoints.isValid(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude, acc: $0.horizontalAccuracy)
            }
            if !valid.isEmpty { self.save(valid.map { Self.point($0, source: .significant) }) }
            self.pendingRefine = false
        }
    }

    nonisolated public func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.resolveWaiters(self.lastFix) }
    }
}
#endif
