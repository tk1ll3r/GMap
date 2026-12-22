import AVFoundation
import Foundation
import NavCore
import UserNotifications

enum ServiceError: LocalizedError {
    case offline, busy, noRoute, deadLink

    var errorDescription: String? {
        switch self {
        case .offline: return "Không có mạng. Kiểm tra kết nối rồi thử lại."
        case .busy: return "Máy chủ bản đồ đang bận. Thử lại sau ít giây."
        case .noRoute: return "Không tìm được đường đi tới điểm này."
        case .deadLink: return "Liên kết này không mở được. Thử chép lại từ ứng dụng bản đồ."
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

    /// `points`: start, stops in order, destination.
    static func routes(_ points: [Coord], heading: Double? = nil, vehicle: Vehicle, options: RouteOptions,
                       alternates: Int) async throws -> [Route] {
        let body = try Route.request(points, heading: heading, vehicle: vehicle, options: options, alternates: alternates)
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

    /// The road at the end of the last few places of a ride.
    static func road(_ trail: [Coord], vehicle: Vehicle) async throws -> Road {
        let (data, status) = try await post("trace_attributes", SpeedRules.request(trail: trail, vehicle: vehicle))
        guard status == 200 else { throw ServiceError.busy }
        return try SpeedRules.road(data, vehicle: vehicle)
    }

    /// Where a short map link leads. Only the redirect is read; the page behind it is never opened.
    static func expand(_ link: URL) async throws -> URL {
        var url = link
        for _ in 0..<5 where SharedLink.isShort(url) {
            let (_, response) = try await session.data(for: URLRequest(url: url), delegate: NoRedirect())
            guard let answer = response as? HTTPURLResponse, let next = answer.value(forHTTPHeaderField: "Location"),
                  let target = URL(string: next, relativeTo: url)?.absoluteURL else { throw ServiceError.deadLink }
            url = target
        }
        return url
    }
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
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
        // Names as they are written there: without this Photon follows the phone's language, which it knows only in English.
        parts.queryItems = query + [URLQueryItem(name: "lang", value: "default")]
        let (data, status) = try await load(URLRequest(url: parts.url!))
        guard status == 200, let found = try? JSONDecoder().decode(Features.self, from: data) else { throw ServiceError.busy }
        return found.features.compactMap { f in
            guard f.geometry.coordinates.count >= 2 else { return nil }
            let p = f.properties
            let line = [p.housenumber, p.street].compactMap { $0 }.joined(separator: " ")
            var seen = Set<String>()
            let address = [line, p.locality, p.district, p.city, p.state].compactMap { $0 }.map(CityName.vietnamese)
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
