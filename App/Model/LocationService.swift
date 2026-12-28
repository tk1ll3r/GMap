import CoreLocation
import Foundation
import NavCore
import UIKit

final class LocationService: NSObject, CLLocationManagerDelegate {
    /// No fix for this long means the GPS has gone quiet.
    static let silence = 10.0, stillness = 60.0
    /// The first place may be a few minutes old: good enough to show the map and look for routes until the GPS is warm.
    private static let firstMayBe = 300.0

    enum Mode {
        /// Only while the app is on screen.
        case idle
        /// A shake of the Band may ask for the way. iOS lets nobody begin with the GPS in the background, so the service goes on, but as
        /// roughly as it can: no GPS, no sign of it on the screen, and the phone may sleep.
        case wait
        /// Without a ride, or on one that stands still: with the screen off it only notices that the phone is somewhere else.
        case rest
        /// As exact as it gets, also with the screen off.
        case ride
    }
    private(set) var mode = Mode.idle
    /// The rider allows it at any time, not only while the app is in use. Otherwise iOS shows its sign for as long as anything goes on in
    /// the background, however rough.
    var isAlways: Bool { manager.authorizationStatus == .authorizedAlways }
    /// The GPS did not come back when the phone was asleep: from then on the phone stays awake while it waits.
    private(set) var staysAwake = UserDefaults.standard.bool(forKey: "waitsAwake")
    private var isDeep: Bool { mode == .wait && isAlways && !staysAwake && !isOnScreen }
    private var hasBegun = false
    private let manager = CLLocationManager()
    private var filter = FixFilter()
    private var driving: Bool { mode == .ride }
    private var isOnScreen = true
    /// While riding only the way of travel counts. The compass would turn the whole page over many times a second for nothing.
    var needsCompass = true { didSet { if needsCompass != oldValue { turnCompass() } } }
    /// CLBackgroundActivitySession, which iOS 16 does not have.
    private var background: AnyObject?
    private var watchdog: Timer?
    private var lastFix = Date()
    /// Metres per second.
    private var lastSpeed = 0.0
    private var lastRestart = Date.distantPast
    private var dropped = 0
    private var located = false

    var onFix: (Fix) -> Void = { _ in }
    var onDenied: () -> Void = {}
    /// Whether the iPhone gives this app only a rough place: kilometres wide, of no use on a road.
    var onRough: (Bool) -> Void = { _ in }
    var onSilence: () -> Void = {}
    /// Every few seconds as long as the phone is awake for a ride, also when no place comes.
    var onBeat: () -> Void = {}
    var onAlways: (Bool) -> Void = { _ in }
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

    /// Whether iOS may be asked once more to allow places at any time. It asks only once; after that there are the Settings.
    var mayAskAlways: Bool { manager.authorizationStatus == .authorizedWhenInUse && !UserDefaults.standard.bool(forKey: "askedAlways") }
    func askAlways() {
        UserDefaults.standard.set(true, forKey: "askedAlways")
        manager.requestAlwaysAuthorization()
    }

    /// From `idle` it has to be called while the app is on screen: iOS lets nobody begin in the background.
    func set(_ next: Mode) {
        guard next != mode else { return }
        mode = next
        settle()
        watchdog?.invalidate()
        watchdog = nil
        guard driving || next == .rest else { return }
        lastFix = Date()
        let timer = Timer(timeInterval: driving ? 3 : 30, repeats: true) { [weak self] _ in self?.beat() }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }
    /// Brings iOS in line with the mode, the screen and what the rider allows.
    private func settle() {
        let goesOn = mode != .idle
        manager.allowsBackgroundLocationUpdates = goesOn
        // The sign means that the GPS is on. Without the right to go on at any time iOS shows it anyway.
        manager.showsBackgroundLocationIndicator = driving
        tune()
        if #available(iOS 17.0, *), goesOn != (background != nil) || isAlways {
            (background as? CLBackgroundActivitySession)?.invalidate()
            background = goesOn && !isAlways ? CLBackgroundActivitySession() : nil
        }
        // Whatever was going on in the background goes on; only `idle` ends it.
        if goesOn || isOnScreen { begin() } else if hasBegun {
            hasBegun = false
            manager.stopUpdatingLocation()
        }
    }
    /// The way was asked for while the phone slept, and no place came.
    func sleptTooWell() {
        guard isAlways, !staysAwake else { return }
        staysAwake = true
        UserDefaults.standard.set(true, forKey: "waitsAwake")
        Journal.add(.gps, "GPS không lên khi iPhone đang ngủ, từ giờ chờ lắc thì iPhone thức")
        tune()
    }
    /// The app has come onto the screen or left it, and with it the only one who looks at the compass.
    func setOnScreen(_ on: Bool) {
        guard on != isOnScreen else { return }
        isOnScreen = on
        settle()
        turnCompass()
    }
    private func turnCompass() {
        if isOnScreen, needsCompass, located, CLLocationManager.headingAvailable() { manager.startUpdatingHeading() } else { manager.stopUpdatingHeading() }
    }
    /// Exact places cost the most battery. Without a distance filter iOS keeps the app awake at 100 m, too.
    private func tune() {
        manager.desiredAccuracy = driving ? kCLLocationAccuracyBestForNavigation : mode == .idle || isOnScreen ? kCLLocationAccuracyBest
            : isDeep ? kCLLocationAccuracyThreeKilometers : kCLLocationAccuracyHundredMeters
        manager.distanceFilter = isDeep ? 500 : kCLDistanceFilterNone
    }
    /// Asks for the exact place for as long as the app is in use. `done`: whether it is given now.
    func askPrecise(_ done: @escaping (Bool) -> Void = { _ in }) {
        guard manager.accuracyAuthorization == .reducedAccuracy else { return done(true) }
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "PreciseNavigation") { [weak self] error in
            Journal.add(.gps, "Xin vị trí chính xác: \(error?.localizedDescription ?? "đã hỏi")")
            DispatchQueue.main.async { done(self?.manager.accuracyAuthorization == .fullAccuracy) }
        }
    }
    private func beat() {
        checkSilence()
        onBeat()
    }
    private func checkSilence() {
        let quiet = Date().timeIntervalSince(lastFix)
        // A phone that lies still gets no places for minutes, and nothing is wrong with that.
        guard driving, quiet > (lastSpeed < 1 ? Self.stillness : Self.silence) else { return }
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
            guard isOnScreen || mode != .idle else { return }
            hasBegun = true
            manager.startUpdatingLocation()
            if isOnScreen, needsCompass, CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
        case .denied, .restricted: onDenied()
        default: break
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Journal.add(.gps, "Quyền \(manager.authorizationStatus.rawValue), chính xác \(manager.accuracyAuthorization == .fullAccuracy)")
        onRough(manager.accuracyAuthorization == .reducedAccuracy)
        onAlways(isAlways)
        settle()
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let oldest = located || driving ? 10 : Self.firstMayBe
        for l in locations where abs(l.timestamp.timeIntervalSinceNow) < oldest {
            let fix = Fix(coord: Coord(l.coordinate.latitude, l.coordinate.longitude), accuracy: l.horizontalAccuracy,
                          speed: l.speed >= 0 ? l.speed : nil, course: l.course >= 0 ? l.course : nil, time: l.timestamp)
            guard filter.accept(fix) else { dropped += 1; continue }
            located = true
            lastFix = Date()
            lastSpeed = fix.speed ?? 0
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
