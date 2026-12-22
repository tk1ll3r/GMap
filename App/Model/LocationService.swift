import CoreLocation
import Foundation
import NavCore
import UIKit

final class LocationService: NSObject, CLLocationManagerDelegate {
    /// No fix for this long means the GPS has gone quiet.
    static let silence = 10.0
    /// The first place may be a few minutes old: good enough to show the map and look for routes until the GPS is warm.
    private static let firstMayBe = 300.0

    private let manager = CLLocationManager()
    private var filter = FixFilter()
    private var driving = false
    /// CLBackgroundActivitySession, which iOS 16 does not have.
    private var background: AnyObject?
    private var watchdog: Timer?
    private var lastFix = Date()
    private var lastRestart = Date.distantPast
    private var dropped = 0
    private var located = false

    var onFix: (Fix) -> Void = { _ in }
    var onDenied: () -> Void = {}
    var onSilence: () -> Void = {}
    /// Where the top of the phone points, for when standing still.
    var onHeading: (Double) -> Void = { _ in }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.headingFilter = 4
    }
    func start() {
        if manager.authorizationStatus == .notDetermined { askAgain() } else { begin() }
    }
    /// iOS takes the question away when the phone is locked or a call comes in, and does not bring it back by itself.
    func askAgain() { if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } }

    /// Keeps GPS running with the screen off, only during a ride. Has to be called while the app is on screen.
    func setDriving(_ on: Bool) {
        driving = on
        manager.desiredAccuracy = on ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyBest
        manager.allowsBackgroundLocationUpdates = on
        manager.showsBackgroundLocationIndicator = on
        watchdog?.invalidate()
        watchdog = nil
        if #available(iOS 17.0, *) {
            (background as? CLBackgroundActivitySession)?.invalidate()
            background = on ? CLBackgroundActivitySession() : nil
        }
        guard on else { return }
        lastFix = Date()
        watchdog = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.checkSilence() }
        if manager.accuracyAuthorization == .reducedAccuracy {
            manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "PreciseNavigation") { error in
                Journal.add(.gps, "Xin vị trí chính xác: \(error?.localizedDescription ?? "được")")
            }
        }
    }
    private func checkSilence() {
        let quiet = Date().timeIntervalSince(lastFix)
        guard driving, quiet > Self.silence else { return }
        onSilence()
        // Asking again wakes up a location service that has gone to sleep.
        guard Date().timeIntervalSince(lastRestart) >= 15 else { return }
        lastRestart = Date()
        Journal.add(.gps, "Im \(Int(quiet)) giây, khởi động lại")
        manager.stopUpdatingLocation()
        manager.startUpdatingLocation()
    }

    private func begin() {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            manager.startUpdatingLocation()
            if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
        case .denied, .restricted: onDenied()
        default: break
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Journal.add(.gps, "Quyền \(manager.authorizationStatus.rawValue), chính xác \(manager.accuracyAuthorization == .fullAccuracy)")
        begin()
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let oldest = located || driving ? 10 : Self.firstMayBe
        for l in locations where abs(l.timestamp.timeIntervalSinceNow) < oldest {
            let fix = Fix(coord: Coord(l.coordinate.latitude, l.coordinate.longitude), accuracy: l.horizontalAccuracy,
                          speed: l.speed >= 0 ? l.speed : nil, course: l.course >= 0 ? l.course : nil, time: l.timestamp)
            guard filter.accept(fix) else { dropped += 1; continue }
            located = true
            lastFix = Date()
            if driving {
                Journal.add(.gps, String(format: "%.6f,%.6f ±%.0f v=%.1f c=%.0f bỏ=%d", fix.coord.lat, fix.coord.lon, fix.accuracy,
                                         fix.speed ?? -1, fix.course ?? -1, dropped))
            }
            dropped = 0
            onFix(fix)
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateHeading h: CLHeading) {
        // North is measured from the top of the screen, which is a side of the phone when it lies on its side.
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.interfaceOrientation }.first
        let way: CLDeviceOrientation = screen == .landscapeRight ? .landscapeLeft : screen == .landscapeLeft ? .landscapeRight : .portrait
        guard manager.headingOrientation == way else { manager.headingOrientation = way; return }
        guard h.headingAccuracy >= 0 else { return }
        onHeading(h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading)
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Journal.add(.gps, "Lỗi: \(error.localizedDescription)")
    }
}
