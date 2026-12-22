import Combine
import Foundation
import NavCore
import UIKit

@MainActor
final class AppModel: ObservableObject {
    enum Stage: Equatable { case browse, place(SavedPlace), choosing(SavedPlace), driving(SavedPlace) }

    @Published private(set) var stage = Stage.browse
    @Published private(set) var fix: Fix?
    @Published private(set) var routes: [Route] = []
    @Published var chosen = 0 { didSet { if chosen != oldValue { loadSpeeds() } } }
    @Published private(set) var loading = false
    @Published var message: String?
    @Published private(set) var locationDenied = false

    @Published private(set) var progress: Progress?
    @Published private(set) var rerouting = false
    @Published private(set) var weakSignal = false
    @Published private(set) var limit: SpeedSection?
    @Published private(set) var camera: CameraAlert?
    @Published var following = true
    @Published var layers: Set<PlaceKind> = [.camera]
    /// Set to move the map once; the map clears it.
    @Published var focus: Coord?

    let settings = Settings()
    let library = Library()
    let band = BandManager()
    let places: PlaceStore
    @Published private(set) var cameras = PlaceStore([])

    private let location = LocationService()
    private let voice = Voice()
    private var guide: Guide?
    private var speeds: [SpeedSection] = []
    private var speedWatch = SpeedWatch()
    private var cameraWatch = CameraWatch()
    private var work: Task<Void, Never>?
    private var speedWork: Task<Void, Never>?
    private var lastReroute = Date.distantPast
    private var links: Set<AnyCancellable> = []

    var route: Route? { routes.indices.contains(chosen) ? routes[chosen] : nil }
    var isDriving: Bool { if case .driving = stage { return true } else { return false } }
    var kph: Double { max(0, (fix?.speed ?? 0) * 3.6) }

    init() {
        let file = Bundle.main.url(forResource: "places", withExtension: "json")
        places = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? PlaceStore(json: $0) } ?? PlaceStore([])
        location.onFix = { [weak self] in self?.received($0) }
        location.onDenied = { [weak self] in self?.locationDenied = true }
        library.$cameras.sink { [weak self] mine in
            guard let self else { return }
            let own = mine.map {
                Place(id: $0.id.uuidString, kind: .camera, coord: $0.coord, name: "Camera của bạn",
                      detail: $0.limit.map(String.init) ?? "", heading: $0.heading)
            }
            self.cameras = PlaceStore(self.places.all.filter { $0.kind == .camera } + own)
        }.store(in: &links)
        // Views observe this model; pass on changes of the lists it owns.
        library.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &links)
        location.start()
        band.reconnect()
    }

    // MARK: Choosing a destination

    func open(text: String) {
        guard !isDriving else { return }
        guard let c = SharedLink.coordinate(in: text) else {
            message = "Liên kết này không chứa toạ độ. Mở liên kết trong Google Maps, chép toạ độ rồi dán vào ô tìm kiếm."
            return
        }
        pick(c)
    }
    /// A point from the map or a link: shown at once, named when the answer arrives.
    func pick(_ c: Coord) {
        let place = SavedPlace(name: "Điểm đã chọn", address: String(format: "%.5f, %.5f", c.lat, c.lon), coord: c)
        show(place)
        Task {
            guard let named = await Services.name(of: c), case .place(let current) = stage, current.id == place.id else { return }
            stage = .place(SavedPlace(id: place.id, name: named.name.isEmpty ? place.name : named.name,
                                      address: named.address.isEmpty ? place.address : named.address, coord: c))
        }
    }
    func show(_ place: SavedPlace) {
        guard !isDriving else { return }
        work?.cancel()
        loading = false
        routes = []
        following = false
        stage = .place(place)
        focus = place.coord
    }
    func back() {
        work?.cancel()
        loading = false
        routes = []
        if case .choosing(let place) = stage { stage = .place(place) } else { stage = .browse }
    }

    func findRoutes(to place: SavedPlace) {
        guard let fix else {
            message = locationDenied ? "Hãy cho phép Đường Đi dùng vị trí trong Cài đặt." : "Đang chờ GPS. Thử lại sau ít giây."
            return
        }
        stage = .choosing(place)
        routes = []
        loading = true
        work?.cancel()
        work = Task {
            do {
                let found = try await Services.routes(from: fix.coord, heading: nil, to: place.coord, vehicle: settings.vehicle,
                                                      options: settings.routeOptions, alternates: 2)
                guard !Task.isCancelled else { return }
                routes = found
                chosen = 0
                loadSpeeds()
            } catch is CancellationError { return } catch {
                message = error.localizedDescription
                stage = .place(place)
            }
            loading = false
        }
    }
    private func loadSpeeds() {
        speedWork?.cancel()
        speeds = []
        limit = nil
        guard let route else { return }
        let vehicle = settings.vehicle
        speedWork = Task {
            // Limits are an extra: without them the ride goes on.
            guard let found = try? await Services.speeds(route, vehicle: vehicle), !Task.isCancelled, self.route == route else { return }
            speeds = found
        }
    }

    // MARK: Driving

    func startDriving() {
        guard case .choosing(let place) = stage, let route else { return }
        library.visited(place)
        begin(route)
        stage = .driving(place)
        following = true
        location.setDriving(true)
        UIApplication.shared.isIdleTimerDisabled = true
        band.startRide()
        say(route.maneuvers[0].text, urgent: false)
        if let fix { drive(fix, to: place) }
    }
    private func begin(_ route: Route) {
        guide = Guide(route)
        cameraWatch.setRoute(route, cameras: cameras)
        progress = nil
        rerouting = false
    }
    func stopDriving() {
        work?.cancel()
        speedWork?.cancel()
        voice.stop()
        guide = nil
        routes = []
        speeds = []
        progress = nil
        limit = nil
        camera = nil
        rerouting = false
        weakSignal = false
        stage = .browse
        following = true
        cameraWatch = CameraWatch()
        location.setDriving(false)
        UIApplication.shared.isIdleTimerDisabled = false
        band.endRide()
        PhoneNotices.clear()
    }
    func markCamera(limit: Int?) {
        guard let fix else { return }
        library.add(MyCamera(coord: fix.coord, heading: fix.course, limit: limit))
        message = "Đã lưu camera ở vị trí này."
    }

    private func received(_ fix: Fix) {
        self.fix = fix
        locationDenied = false
        if case .driving(let place) = stage { drive(fix, to: place) } else { cruise(fix) }
    }

    /// No route: still warn about cameras ahead while the app is open.
    private func cruise(_ fix: Fix) {
        guard settings.cameraWarning else { camera = nil; return }
        let hit = cameraWatch.ahead(fix, cameras: cameras)
        camera = hit?.0
        if let hit, hit.announce { announce(hit.0) }
    }

    private func drive(_ fix: Fix, to place: SavedPlace) {
        guard var guide else { return }
        let (state, prompt) = guide.update(fix)
        self.guide = guide
        weakSignal = state == .weak
        switch state {
        case .weak, .drifting: break
        case .offRoute: reroute(fix, to: place)
        case .arrived:
            say("Bạn đã đến nơi", urgent: true)
            band.arrived()
            let name = place.name
            stopDriving()
            // stopDriving silences the voice; say it again after.
            say("Bạn đã đến nơi", urgent: true)
            message = "Đã đến \(name)."
            return
        case .onRoute(let p):
            if rerouting { work?.cancel(); rerouting = false }
            progress = p
            limit = speeds.first { $0.from <= p.along && p.along < $0.to }
            if settings.speedWarning, speedWatch.update(kph: kph, limit: limit?.limit, now: Date()), let limit {
                say("Bạn đang chạy quá tốc độ. Giới hạn \(limit.limit)", urgent: false)
                band.buzz("Quá tốc độ", "Giới hạn \(limit.limit) km/h")
            }
            let hit = settings.cameraWarning ? cameraWatch.ahead(along: p.along, speed: fix.speed ?? 0) : nil
            camera = hit?.0
            if let hit, hit.announce { announce(hit.0) }
            if let prompt {
                say(prompt.text, urgent: prompt.urgent)
                band.prompt(prompt, title: Say.short(p.toNext))
                if settings.phoneNotices { PhoneNotices.post(Say.short(p.toNext), p.next.text) }
            }
            band.show(BandFrame(progress: p, kph: Int(kph.rounded()), limit: limit?.limit, camera: camera, prompt: prompt))
        }
    }
    private func announce(_ alert: CameraAlert) {
        var text = "Sau \(Say.distance(alert.meters)) có camera"
        if let limit = Int(alert.camera.detail) { text += ", tốc độ tối đa \(limit)" }
        say(text, urgent: false)
        band.buzz("Camera", Say.short(alert.meters))
    }
    private func say(_ text: String, urgent: Bool) { if settings.voice { voice.say(text, urgent: urgent) } }

    private func reroute(_ fix: Fix, to place: SavedPlace) {
        guard !rerouting, Date().timeIntervalSince(lastReroute) > 8 else { return }
        rerouting = true
        lastReroute = Date()
        say("Đang tìm lại đường", urgent: false)
        work?.cancel()
        work = Task {
            defer { if !Task.isCancelled { rerouting = false } }
            do {
                let found = try await Services.routes(from: fix.coord, heading: (fix.speed ?? 0) > 2 ? fix.course : nil, to: place.coord,
                                                      vehicle: settings.vehicle, options: settings.routeOptions, alternates: 0)
                guard !Task.isCancelled, isDriving, let route = found.first else { return }
                routes = [route]
                chosen = 0
                begin(route)
                loadSpeeds()
            } catch {
                // Off the route without a network: keep the old line on screen; the next fix tries again.
            }
        }
    }
}
