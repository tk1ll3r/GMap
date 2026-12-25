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
    static let agent = "DuongDi/1.0 (iOS)"
    /// Launched with -pretendOffline YES the app behaves as if there were no network, for tests.
    static let isOff = UserDefaults.standard.bool(forKey: "pretendOffline")
    /// The rider wants all routes from the roads on this phone.
    private static var prefersOwn: Bool { UserDefaults.standard.bool(forKey: "ownRoads") }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 15
        c.httpAdditionalHeaders = ["User-Agent": agent]
        return URLSession(configuration: c)
    }()

    /// Retries once: the public servers drop a request now and then.
    private static func load(_ request: URLRequest) async throws -> (Data, Int) {
        guard !isOff else { throw ServiceError.offline }
        for attempt in 0... {
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status < 500 && status != 429 { return (data, status) }
                if attempt == 1 { throw ServiceError.busy }
            } catch let error as URLError {
                if error.code == .cancelled { throw CancellationError() }
                if error.code == .notConnectedToInternet { throw ServiceError.offline }
                if attempt == 1 { throw ServiceError.busy }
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
        let started = Date()
        do {
            let (data, status) = try await load(request)
            Journal.add(.route, "Hỏi máy chủ: \(path), \(Int(-started.timeIntervalSinceNow * 1000)) ms, \(status)")
            return (data, status)
        } catch {
            Journal.add(.route, "Hỏi máy chủ: \(path), \(Int(-started.timeIntervalSinceNow * 1000)) ms, \(error.localizedDescription)")
            throw error
        }
    }
    /// Gives up after so many seconds.
    static func within<T>(_ seconds: Double, _ ask: @escaping () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await ask() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
                throw ServiceError.busy
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw ServiceError.busy }
            return first
        }
    }

    struct Found { let routes: [Route]; /** Found on this phone. */ let own: Bool }
    /// `points`: start, stops in order, destination. Motorbikes are kept off the expressways that are closed to them.
    /// `closed`: the roads there are left out. `hurry`: the rider is on the move, and every second counts.
    static func routes(_ points: [Coord], heading: Double? = nil, vehicle: Vehicle, options: RouteOptions, alternates: Int,
                       closed: [Coord] = [], hurry: Bool = false) async throws -> Found {
        func ask(offExpressways: Bool) async throws -> Found {
            let body = try Route.request(points, heading: heading, vehicle: vehicle, options: options, alternates: alternates,
                                         closed: closed, offExpressways: offExpressways)
            return try await find(body, points, hurry: hurry)
        }
        let found = try await ask(offExpressways: false)
        guard vehicle == .motorbike else { return found }
        let open = found.routes.filter { Expressways.bundled.allows($0) }
        if open.count < found.routes.count { Journal.add(.route, "Bỏ \(found.routes.count - open.count) tuyến đi vào cao tốc cấm xe máy") }
        guard open.isEmpty else { return Found(routes: open, own: found.own) }
        return try await ask(offExpressways: true)
    }
    /// The server knows the newest roads; when it does not answer in time, the roads on this phone do. In a hurry these come first.
    private static func find(_ body: Data, _ points: [Coord], hurry: Bool) async throws -> Found {
        func parse(_ data: Data, own: Bool) throws -> Found {
            do { return Found(routes: try Route.parse(data), own: own) } catch { throw ServiceError.noRoute }
        }
        func own() async throws -> Found {
            guard let (data, _) = await LocalRouter.shared.ask("route", body, for: points) else { throw ServiceError.offline }
            return try parse(data, own: true)
        }
        guard await LocalRouter.shared.knows(points) else {
            // After so many seconds on the road the answer would fit another place.
            let data = hurry ? try await within(8, { try await post("route", body).0 }) : try await post("route", body).0
            return try parse(data, own: false)
        }
        if prefersOwn { return try await own() }
        if hurry, let found = try? await own() { return found }
        do { return try parse(try await within(6, { try await post("route", body).0 }), own: false) } catch is CancellationError {
            throw CancellationError()
        } catch {}
        return try await own()
    }
    /// One route for a rider who has left the old one: on ahead if that costs little, else back.
    static func onward(_ points: [Coord], heading: Double?, vehicle: Vehicle, options: RouteOptions, leaving: Leaving) async throws -> Found {
        let first = try await routes(points, heading: heading, vehicle: vehicle, options: options, alternates: 2, hurry: true)
        var all = first.routes
        if Onward.shouldAskAgain(all, leaving), let more = try? await within(4, {
            try await routes(points, heading: heading, vehicle: vehicle, options: options, alternates: 2, closed: [leaving.refused], hurry: true)
        }) { all += more.routes }
        try Task.checkCancellation()
        return Found(routes: Onward.best(all, leaving).map { [$0] } ?? [], own: first.own)
    }

    /// Limits come from the phone's own roads where there are any: at once, and nobody else learns where the rider is.
    private static func trace(_ body: Data, _ points: [Coord]) async throws -> (Data, Int) {
        if let own = await LocalRouter.shared.ask("trace_attributes", body, for: points) { return own }
        return try await post("trace_attributes", body)
    }
    static func speeds(_ route: Route, vehicle: Vehicle) async throws -> [SpeedSection] {
        // The public server refuses very long shapes; the ride then simply shows no limits.
        let own = await LocalRouter.shared.knows(route.points)
        guard own || route.length < 200_000 else { return [] }
        let (data, status) = try await trace(SpeedRules.request(for: route, vehicle: vehicle), route.points)
        guard status == 200 else { throw ServiceError.busy }
        return try SpeedRules.sections(data, route: route, vehicle: vehicle)
    }

    /// The limits and the names of a stretch of road.
    static func stretch(_ places: [Coord], vehicle: Vehicle) async throws -> Stretch {
        let (data, status) = try await trace(SpeedRules.request(stretch: places, vehicle: vehicle), places)
        guard status == 200 else { throw ServiceError.busy }
        return try SpeedRules.stretch(data, vehicle: vehicle)
    }

    /// Where Google says a shared place is. nil when it does not tell; the name is all there is then.
    static func googlePlace(_ id: UInt64, name: String) async throws -> SavedPlace? {
        let started = Date()
        let answer: (data: Data, status: Int)
        do { answer = try await within(8) { try await load(URLRequest(url: GooglePlace.request(id))) } } catch ServiceError.busy { return nil }
        let place = answer.status == 200 ? GooglePlace.read(String(decoding: answer.data, as: UTF8.self), id: id, name: name) : nil
        // Without the place: the journal can be handed on.
        Journal.add(.route, "Hỏi Google về nơi được chia sẻ: \(Int(-started.timeIntervalSinceNow * 1000)) ms, \(answer.status), \(place == nil ? "không có vị trí" : "có vị trí")")
        return place
    }

    /// Where a short map link leads. Only the redirect is read; the page behind it is never opened.
    static func expand(_ link: URL) async throws -> URL {
        var url = link
        for _ in 0..<5 where SharedLink.isShort(url) {
            guard !isOff else { throw ServiceError.offline }
            let response: URLResponse
            do { response = try await session.data(for: URLRequest(url: url), delegate: NoRedirect()).1 } catch let error as URLError {
                switch error.code {
                case .cancelled: throw CancellationError()
                case .notConnectedToInternet: throw ServiceError.offline
                default: throw ServiceError.busy
                }
            }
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
            let name, housenumber, street, locality, district, city, state, country, osm_key, osm_value: String?
        }
        let features: [Feature]
    }
    private static func places(_ path: String, _ query: [URLQueryItem]) async throws -> [SearchHit] {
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
            // A bus stop has the name of the place it serves.
            let kind = p.osm_value == "bus_stop" ? "Trạm xe buýt" : ""
            let place = SavedPlace(name: p.name ?? (line.isEmpty ? address : line), address: [kind, address].filter { !$0.isEmpty }.joined(separator: ", "),
                                   coord: Coord(f.geometry.coordinates[1], f.geometry.coordinates[0]))
            return SearchHit(place, key: p.osm_key ?? "", value: p.osm_value ?? "")
        }
    }
    /// As the server ranks them; `SearchOrder` knows what a rider wants to see first.
    static func search(_ text: String, near: Coord?) async throws -> [SearchHit] {
        let query = [URLQueryItem(name: "q", value: text), URLQueryItem(name: "limit", value: "30"),
                     // Vietnam: min lon, min lat, max lon, max lat.
                     URLQueryItem(name: "bbox", value: "102.1,8.3,109.6,23.4")] + SearchOrder.useless.map { URLQueryItem(name: "osm_tag", value: "!" + $0) }
        guard let near else { return try await places("api/", query) }
        // Two decimals (about 1 km) rank results well enough without sending the exact position.
        let here = [URLQueryItem(name: "lat", value: String(format: "%.2f", near.lat)), URLQueryItem(name: "lon", value: String(format: "%.2f", near.lon))]
        let found = try await places("api/", query + here)
        // Next to a place the server gives up too early on names from elsewhere: from the city it does not know Hồ Tràm.
        guard !SearchOrder.isFound(text, in: found), let all = try? await places("api/", query), SearchOrder.isFound(text, in: all) else { return found }
        return all
    }
    static func name(of c: Coord) async -> SavedPlace? {
        try? await places("reverse", [URLQueryItem(name: "lat", value: "\(c.lat)"), URLQueryItem(name: "lon", value: "\(c.lon)")]).first?.place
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
