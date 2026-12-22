import AVFoundation
import CoreLocation
import Foundation
import NavCore
import UserNotifications

enum ServiceError: LocalizedError {
    case offline, busy, noRoute

    var errorDescription: String? {
        switch self {
        case .offline: return "Không có mạng. Kiểm tra kết nối rồi thử lại."
        case .busy: return "Máy chủ bản đồ đang bận. Thử lại sau ít giây."
        case .noRoute: return "Không tìm được đường đi tới điểm này."
        }
    }
}

/// Public OpenStreetMap services. Change the addresses here to use your own servers.
enum Services {
    static let valhalla = URL(string: "https://valhalla1.openstreetmap.de")!
    static let photon = URL(string: "https://photon.komoot.io")!

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 15
        c.httpAdditionalHeaders = ["User-Agent": "DuongDi/1.0 (iOS)"]
        return URLSession(configuration: c)
    }()

    /// Retries once: the public servers drop a request now and then.
    private static func load(_ request: URLRequest) async throws -> (Data, Int) {
        for attempt in 0... {
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status < 500 && status != 429 { return (data, status) }
                if attempt == 1 { throw ServiceError.busy }
            } catch let error as URLError {
                if error.code == .cancelled { throw CancellationError() }
                if attempt == 1 { throw error.code == .notConnectedToInternet ? ServiceError.offline : .busy }
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        throw ServiceError.busy
    }
    private static func post(_ path: String, _ body: Data) async throws -> (Data, Int) {
        var request = URLRequest(url: valhalla.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await load(request)
    }

    static func routes(from: Coord, heading: Double?, to: Coord, vehicle: Vehicle, options: RouteOptions,
                       alternates: Int) async throws -> [Route] {
        let body = try Route.request(from: from, heading: heading, to: to, vehicle: vehicle, options: options, alternates: alternates)
        let (data, _) = try await post("route", body)
        do { return try Route.parse(data) } catch { throw ServiceError.noRoute }
    }

    static func speeds(_ route: Route, vehicle: Vehicle) async throws -> [SpeedSection] {
        // The public server refuses very long shapes; the ride then simply shows no limits.
        guard route.length < 200_000 else { return [] }
        let (data, status) = try await post("trace_attributes", SpeedRules.request(for: route, vehicle: vehicle))
        guard status == 200 else { throw ServiceError.busy }
        return try SpeedRules.sections(data, route: route, vehicle: vehicle)
    }

    private struct Features: Decodable {
        struct Feature: Decodable { let geometry: Point; let properties: Properties }
        struct Point: Decodable { let coordinates: [Double] }
        struct Properties: Decodable {
            let name, housenumber, street, locality, district, city, state, country: String?
        }
        let features: [Feature]
    }
    private static func places(_ path: String, _ query: [URLQueryItem]) async throws -> [SavedPlace] {
        var parts = URLComponents(url: photon.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        parts.queryItems = query
        let (data, status) = try await load(URLRequest(url: parts.url!))
        guard status == 200, let found = try? JSONDecoder().decode(Features.self, from: data) else { throw ServiceError.busy }
        return found.features.compactMap { f in
            guard f.geometry.coordinates.count >= 2 else { return nil }
            let p = f.properties
            let line = [p.housenumber, p.street].compactMap { $0 }.joined(separator: " ")
            var seen = Set<String>()
            let address = [line, p.locality, p.district, p.city, p.state].compactMap { $0 }
                .filter { !$0.isEmpty && $0 != p.name && seen.insert($0).inserted }.joined(separator: ", ")
            return SavedPlace(name: p.name ?? (line.isEmpty ? address : line), address: address,
                              coord: Coord(f.geometry.coordinates[1], f.geometry.coordinates[0]))
        }
    }
    static func search(_ text: String, near: Coord?) async throws -> [SavedPlace] {
        var query = [URLQueryItem(name: "q", value: text), URLQueryItem(name: "limit", value: "15"),
                     // Vietnam: min lon, min lat, max lon, max lat.
                     URLQueryItem(name: "bbox", value: "102.1,8.3,109.6,23.4")]
        if let near {
            // Two decimals (about 1 km) rank results well enough without sending the exact position.
            query.append(URLQueryItem(name: "lat", value: String(format: "%.2f", near.lat)))
            query.append(URLQueryItem(name: "lon", value: String(format: "%.2f", near.lon)))
        }
        return try await places("api/", query)
    }
    static func name(of c: Coord) async -> SavedPlace? {
        try? await places("reverse", [URLQueryItem(name: "lat", value: "\(c.lat)"), URLQueryItem(name: "lon", value: "\(c.lon)")]).first
    }
}

final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var onFix: (Fix) -> Void = { _ in }
    var onDenied: () -> Void = {}

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }
    func start() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { begin() }
    }
    /// Keeps GPS running with the screen off, only during a ride.
    func setDriving(_ on: Bool) {
        manager.desiredAccuracy = on ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyBest
        manager.allowsBackgroundLocationUpdates = on
        manager.showsBackgroundLocationIndicator = on
    }
    private func begin() {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.startUpdatingLocation()
        case .denied, .restricted: onDenied()
        default: break
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { begin() }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, abs(l.timestamp.timeIntervalSinceNow) < 10 else { return }
        onFix(Fix(coord: Coord(l.coordinate.latitude, l.coordinate.longitude), accuracy: l.horizontalAccuracy,
                  speed: l.speed >= 0 ? l.speed : nil, course: l.course >= 0 ? l.course : nil))
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var waiting = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }
    static var hasVietnamese: Bool { AVSpeechSynthesisVoice(language: "vi-VN") != nil }

    func say(_ text: String, urgent: Bool) {
        if urgent { synthesizer.stopSpeaking(at: .immediate) } else if waiting > 1 { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "vi-VN")
        waiting += 1
        synthesizer.speak(u)
    }
    func stop() { synthesizer.stopSpeaking(at: .immediate) }
    private func done() {
        waiting = max(0, waiting - 1)
        // Give music its volume back.
        if waiting == 0 { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { DispatchQueue.main.async { self.done() } }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { DispatchQueue.main.async { self.done() } }
}

enum PhoneNotices {
    static func allow() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }
    static func post(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "turn", content: content, trigger: nil))
    }
    static func clear() { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["turn"]) }
}
