import CoreLocation
import Foundation
import ImageIO

/// A fresh, optional fix. Coordinates stay on device and are written only to captured files.
nonisolated struct CaptureLocation: Sendable {
    let latitude: Double, longitude: Double, accuracy: Double
    let altitude: Double?
    let date: Date
    init?(
        _ fix: CLLocation, now: Date = Date(), maxAge: TimeInterval = 60,
        maxHorizontalAccuracy: Double = .infinity
    ) {
        guard fix.horizontalAccuracy.isFinite, fix.horizontalAccuracy >= 0,
            fix.horizontalAccuracy <= maxHorizontalAccuracy,
            abs(fix.timestamp.timeIntervalSince(now)) < maxAge,
            CLLocationCoordinate2DIsValid(fix.coordinate)
        else { return nil }
        latitude = fix.coordinate.latitude
        longitude = fix.coordinate.longitude
        accuracy = fix.horizontalAccuracy
        altitude = fix.verticalAccuracy >= 0 && fix.altitude.isFinite ? fix.altitude : nil
        date = fix.timestamp
    }
    var gps: [String: Any] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy:MM:dd"
        let day = formatter.string(from: date)
        formatter.dateFormat = "HH:mm:ss.SSS"
        var result: [String: Any] = [
            kCGImagePropertyGPSLatitude as String: abs(latitude),
            kCGImagePropertyGPSLatitudeRef as String: latitude < 0 ? "S" : "N",
            kCGImagePropertyGPSLongitude as String: abs(longitude),
            kCGImagePropertyGPSLongitudeRef as String: longitude < 0 ? "W" : "E",
            kCGImagePropertyGPSHPositioningError as String: accuracy,
            kCGImagePropertyGPSDateStamp as String: day,
            kCGImagePropertyGPSTimeStamp as String: formatter.string(from: date),
        ]
        if let altitude {
            result[kCGImagePropertyGPSAltitude as String] = abs(altitude)
            result[kCGImagePropertyGPSAltitudeRef as String] = altitude < 0 ? 1 : 0
        }
        return result
    }
}

nonisolated final class LatestLocationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var fix: CLLocation?
    private var activatedAt: Date?
    private var active = false

    func update(fix: CLLocation?, activatedAt: Date?, active: Bool) {
        lock.lock()
        self.fix = fix
        self.activatedAt = activatedAt
        self.active = active
        lock.unlock()
    }

    func resolve(now: Date = Date()) -> CaptureLocation? {
        lock.lock()
        let fix = self.fix
        let activatedAt = self.activatedAt
        let active = self.active
        lock.unlock()
        guard let fix else { return nil }
        if let fresh = CaptureLocation(fix, now: now, maxAge: 180, maxHorizontalAccuracy: 2500) {
            return fresh
        }
        if active, let activatedAt, abs(now.timeIntervalSince(activatedAt)) <= 12 {
            return CaptureLocation(fix, now: now, maxAge: 900, maxHorizontalAccuracy: 1500)
        }
        return nil
    }
}

@MainActor final class CameraLocation: NSObject, @MainActor CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let box = LatestLocationBox()
    private var active = false
    private var activatedAt: Date?
    private var fix: CLLocation?
    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = kCLDistanceFilterNone
    }
    var fallbackLocationProvider: @Sendable () -> CaptureLocation? {
        let box = self.box
        return { box.resolve() }
    }
    var captureLocation: CaptureLocation? {
        syncCachedFixIfNewer()
        if let resolved = box.resolve() { return resolved }
        guard active else { return nil }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            syncCachedFixIfNewer()
            return box.resolve()
        default: return nil
        }
    }
    private func syncCachedFixIfNewer() {
        guard let cached = manager.location,
              cached.horizontalAccuracy.isFinite, cached.horizontalAccuracy >= 0,
              CLLocationCoordinate2DIsValid(cached.coordinate)
        else { return }
        if let current = fix {
            if cached.timestamp > current.timestamp {
                if cached.timestamp.timeIntervalSince(current.timestamp) < 2,
                   cached.horizontalAccuracy > current.horizontalAccuracy * 2.5
                {
                    return
                }
                fix = cached
            }
        } else {
            fix = cached
        }
        box.update(fix: fix, activatedAt: activatedAt, active: active)
    }
    func setActive(_ active: Bool) {
        self.active = active
        if !active {
            activatedAt = nil
            box.update(fix: fix, activatedAt: nil, active: false)
            manager.stopUpdatingLocation()
            return
        }
        activatedAt = activatedAt ?? Date()
        switch manager.authorizationStatus {
        case .notDetermined:
            box.update(fix: fix, activatedAt: activatedAt, active: true)
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            syncCachedFixIfNewer()
            box.update(fix: fix, activatedAt: activatedAt, active: true)
            manager.startUpdatingLocation()
        default:
            box.update(fix: fix, activatedAt: activatedAt, active: false)
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            fix = nil
            box.update(fix: nil, activatedAt: activatedAt, active: active)
        }
        if active { setActive(true) }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for candidate in locations where candidate.horizontalAccuracy.isFinite
            && candidate.horizontalAccuracy >= 0
            && CLLocationCoordinate2DIsValid(candidate.coordinate)
        {
            if let current = fix {
                let dt = candidate.timestamp.timeIntervalSince(current.timestamp)
                if dt < 0 { continue }
                if dt < 2 && candidate.horizontalAccuracy > current.horizontalAccuracy * 2.5 {
                    continue
                }
            }
            fix = candidate
        }
        box.update(fix: fix, activatedAt: activatedAt, active: active)
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // A missing location never prevents capture.
    }
}
