import BandMap
import Combine
import Foundation
import NavCore
import UIKit

@MainActor
final class AppModel: ObservableObject {
    enum Stage: Equatable {
        case browse, place(SavedPlace), choosing(Trip), driving(Trip)
        /// Riding without a route: speed, limit, street and cameras.
        case roaming
    }

    @Published private(set) var stage = Stage.browse
    @Published private(set) var fix: Fix?
    /// Where the phone points; only of use while standing.
    @Published private(set) var compass: Double?
    @Published private(set) var routes: [Route] = []
    /// They were found on this phone, not by the server.
    @Published private(set) var ownRoutes = false
    @Published var chosen = 0 { didSet { if chosen != oldValue { loadSpeeds() } } }
    @Published private(set) var loading = false
    @Published var message: String?
    /// A camera on the map that was tapped.
    @Published var cameraShown: Place?
    @Published private(set) var locationDenied = false

    @Published private(set) var progress: RideProgress?
    @Published private(set) var rerouting = false
    /// The rider has added a stop: that request goes on although the old route is being followed.
    private var changingTrip = false
    /// "GPS yếu" and the like; nil when all is well.
    @Published private(set) var problem: String?
    @Published private(set) var limit: SpeedSection?
    @Published private(set) var camera: CameraAlert?
    /// A ride that was cut off a short while ago.
    @Published var resumable: Trip?
    @Published var following = true
    @Published var layers: Set<PlaceKind> = [.camera]
    /// Set to move the map once; the map clears it.
    @Published var focus: Coord?
    /// Words from a shared link that only has a name; the search screen opens with them.
    @Published var searchFor: String?

    let settings = Settings()
    let library = Library()
    let band = BandManager()
    let offline = OfflineMaps()
    let roads = RoadFiles()
    let places: PlaceStore
    @Published private(set) var cameras = PlaceStore([])

    private let location = LocationService()
    private let voice = Voice()
    private let activity = RideActivity()
    private let road = RoadReader()
    /// The street under the wheels while riding without a route.
    @Published private(set) var street: String?
    private var guide: Guide?
    private var speeds: [SpeedSection] = []
    private var speedWatch = SpeedWatch()
    private var limitAhead = LimitAhead()
    private var cameraWatch = CameraWatch()
    private var clock = RerouteClock()
    private var toldWrongWay = false
    private var toldStops = 0
    private var work: Task<Void, Never>?
    private var speedWork: Task<Void, Never>?
    private var savedAt = Date.distantPast
    /// Drive off as soon as the route is there: going on with a ride, or starting far from the previewed start.
    private var startWhenFound = false
    /// The ride is only being tried out: `trial` says where the rider is, not the GPS.
    @Published private(set) var isTrial = false
    private var trial: TrialRide?
    private var trialClock: Timer?
    /// Where the rider really is meanwhile.
    private var parked: Fix?
    private var links: Set<AnyCancellable> = []

    var route: Route? { routes.indices.contains(chosen) ? routes[chosen] : nil }
    var isDriving: Bool { if case .driving = stage { return true } else { return false } }
    private var lastCourse = 0.0
    /// Which way the rider faces: along the route, else the way of travel, else where the phone points.
    var heading: Double {
        if let progress { return progress.heading }
        return isRiding || (fix?.speed ?? 0) > 1.5 ? lastCourse : compass ?? lastCourse
    }
    var isRiding: Bool { isDriving || stage == .roaming }
    var kph: Double { max(0, (fix?.speed ?? 0) * 3.6) }

    init() {
        let file = Bundle.main.url(forResource: "places", withExtension: "json")
        places = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? PlaceStore(json: $0) } ?? PlaceStore([])
        location.onFix = { [weak self] in
            guard let self else { return }
            self.locationDenied = false
            if self.isTrial { self.parked = $0 } else { self.received($0) }
        }
        location.onDenied = { [weak self] in
            self?.locationDenied = true
            self?.loading = false
        }
        location.onSilence = { [weak self] in if self?.isTrial == false { self?.lostSignal() } }
        location.onHeading = { [weak self] in self?.compass = $0 }
        library.$cameras.sink { [weak self] mine in
            guard let self else { return }
            let own = mine.map {
                Place(id: $0.id.uuidString, kind: .camera, coord: $0.coord, name: "Camera của bạn",
                      detail: $0.limit.map(String.init) ?? "", heading: $0.heading, camera: $0.kind ?? ($0.limit == nil ? .other : .speed))
            }
            self.cameras = PlaceStore(self.places.all.filter { $0.kind == .camera } + own)
        }.store(in: &links)
        // Views observe this model; pass on changes of the lists it owns.
        library.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &links)
        Journal.add(.app, "Mở app")
        activity.clear()
        resumable = ResumeStore.load()
        location.start()
        band.onStop = { [weak self] in if self?.isRiding == true { self?.stopDriving() } }
        settings.$band.sink { [weak self] in self?.band.look = $0 }.store(in: &links)
        offline.$download.map { $0 != nil }.removeDuplicates().sink { [weak self] busy in
            UIApplication.shared.isIdleTimerDisabled = busy || self?.isRiding == true
        }.store(in: &links)
    }

    /// The app is on screen again.
    func returned() {
        location.askAgain()
        // The rider may have copied roads by cable in the meantime.
        Task { await roads.scan() }
    }

    // MARK: Choosing a destination

    /// A link opened from another app or pasted into the search field.
    func open(text: String) {
        guard !isDriving else { message = "Đang dẫn đường. Kết thúc chuyến này rồi mở lại liên kết."; return }
        work?.cancel()
        work = Task {
            do {
                let found = try await read(text)
                guard !Task.isCancelled else { return }
                switch found {
                case .point(let c, let name): pick(c, name: name)
                case .words(let name): searchFor = name
                }
            } catch is CancellationError {} catch { message = error.localizedDescription }
        }
    }
    private enum Found { case point(Coord, String?), words(String) }
    private func read(_ text: String) async throws -> Found {
        var found = SharedLink.read(text)
        if case .short(let link)? = found { found = SharedLink.read(try await Services.expand(link).absoluteString) }
        switch found {
        case .point(let c, let name)?: return .point(c, name)
        case .name(let name)?: return .words(name)
        case .plusCode(let code)?:
            var near = fix?.coord
            if !code.isFull, !code.locality.isEmpty { near = try await Services.search(code.locality, near: near).first?.coord ?? near }
            guard let c = code.coordinate(near: near) else { throw ServiceError.deadLink }
            return .point(c, nil)
        // Shared words without a link: an address from a message, say.
        case nil where !text.contains("://") && !text.isEmpty: return .words(String(text.prefix(120)))
        default: throw ServiceError.deadLink
        }
    }
    /// The place behind a link, for a stop or a start.
    func place(from text: String) async throws -> SavedPlace {
        switch try await read(text) {
        case .point(let c, let name):
            let known = await Services.name(of: c)
            return SavedPlace(name: name ?? known?.name ?? "Điểm đã chọn", address: known?.address ?? "", coord: c)
        case .words(let words):
            guard let first = try await Services.search(words, near: fix?.coord).first else { throw ServiceError.deadLink }
            return first
        }
    }
    /// A point from the map or a link: shown at once, named when the answer arrives.
    func pick(_ c: Coord, name: String? = nil) {
        let place = SavedPlace(name: name ?? "Điểm đã chọn", address: String(format: "%.5f, %.5f", c.lat, c.lon), coord: c)
        show(place)
        Task {
            guard let named = await Services.name(of: c), case .place(let current) = stage, current.id == place.id else { return }
            stage = .place(SavedPlace(id: place.id, name: name ?? (named.name.isEmpty ? place.name : named.name),
                                      address: named.address.isEmpty ? place.address : named.address, coord: c))
        }
    }
    func show(_ place: SavedPlace) {
        guard !isDriving else { return }
        if stage == .roaming { stopDriving() }
        cancelSearch()
        following = false
        stage = .place(place)
        focus = place.coord
    }
    func back() {
        cancelSearch()
        if case .choosing(let trip) = stage { stage = .place(trip.destination) } else { stage = .browse }
    }
    private func cancelSearch() {
        work?.cancel()
        loading = false
        startWhenFound = false
        routes = []
    }

    func findRoutes(_ trip: Trip) {
        guard !locationDenied || trip.start != nil else { message = "Hãy cho phép GNavi dùng vị trí trong Cài đặt."; return }
        work?.cancel()
        stage = .choosing(trip)
        routes = []
        loading = true
        // Without a position yet, the first fix starts the request.
        guard let here = fix?.coord ?? trip.start?.coord else {
            work = nil
            return location.askAgain()
        }
        work = Task {
            do {
                let found = try await Services.routes(trip.points(from: here), vehicle: settings.vehicle, options: settings.routeOptions, alternates: 2)
                guard !Task.isCancelled else { return }
                routes = found.routes
                ownRoutes = found.own
                chosen = 0
                loadSpeeds()
                loading = false
                Journal.add(.route, "Tìm được \(routes.count) tuyến, \(Int(routes[0].length)) m, \(trip.stops.count) điểm dừng")
                if startWhenFound { startDriving() }
            } catch is CancellationError { return } catch {
                Journal.add(.route, "Tìm đường lỗi: \(error.localizedDescription)")
                message = error.localizedDescription
                loading = false
                startWhenFound = false
                stage = .place(trip.destination)
            }
        }
    }
    private func loadSpeeds() {
        speedWork?.cancel()
        speeds = []
        limit = nil
        limitAhead = LimitAhead()
        guard let route else { return }
        let vehicle = settings.vehicle
        speedWork = Task {
            // Limits are an extra: without them the ride goes on.
            guard let found = try? await Services.speeds(route, vehicle: vehicle), !Task.isCancelled, self.route == route else { return }
            speeds = found
        }
    }

    // MARK: Driving

    func resume() {
        guard let trip = resumable else { return }
        resumable = nil
        startWhenFound = true
        findRoutes(trip)
    }
    func forgetResume() {
        resumable = nil
        ResumeStore.clear()
    }

    func startDriving() {
        guard case .choosing(var trip) = stage, let route else { return }
        if let start = trip.start {
            trip.start = nil
            guard let fix, Geo.distance(fix.coord, start.coord) < 100 else {
                // A preview from somewhere else: guide from where the rider really is.
                startWhenFound = true
                return findRoutes(trip)
            }
        }
        library.visited(trip.destination)
        Journal.add(.route, "Bắt đầu, \(Int(route.length)) m")
        setOff(trip, route)
        if let fix { drive(fix, trip) }
    }
    private func setOff(_ trip: Trip, _ route: Route) {
        startWhenFound = false
        clock = RerouteClock()
        begin(route)
        stage = .driving(trip)
        following = true
        savedAt = .distantPast
        rideStarted()
        activity.start(trip.destination.name, activityState(nil))
        band.startRide(to: trip.destination.name, route)
        say(route.maneuvers[0].text, urgent: false)
    }

    /// The chosen route at 30 km/h, without moving: phone and Band do what they will do on the road.
    func tryRide() {
        guard case .choosing(let trip) = stage, let route else { return }
        startTrial(Trip(to: trip.destination, stops: trip.stops), route)
    }
    /// The same on a route through District 3 that comes with the app.
    func trySample() {
        guard !isRiding, let route = BandSample.route, let end = route.points.last else { return }
        cancelSearch()
        routes = [route]
        chosen = 0
        loadSpeeds()
        startTrial(Trip(to: SavedPlace(name: "Tuyến mẫu ở Quận 3", address: "", coord: end)), route)
    }
    private func startTrial(_ trip: Trip, _ route: Route) {
        Journal.add(.route, "Chạy thử, \(Int(route.length)) m")
        parked = fix
        isTrial = true
        trial = TrialRide(route)
        setOff(trip, route)
        let clock = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.stepTrial() } }
        RunLoop.main.add(clock, forMode: .common)
        trialClock = clock
        stepTrial()
    }
    private func stepTrial() { if let next = trial?.fix(Date()) { received(next) } }
    /// Riding without a route.
    func startRoaming() {
        guard stage == .browse else { return }
        guard !locationDenied else { message = "Hãy cho phép GNavi dùng vị trí trong Cài đặt."; return }
        cancelSearch()
        stage = .roaming
        following = true
        cameraWatch = CameraWatch()
        speedWatch = SpeedWatch()
        rideStarted()
        Journal.add(.route, "Bắt đầu đi không có tuyến")
        activity.start("Đi không có tuyến", roamingState)
        band.startRide(to: "Đi không có tuyến", nil)
        if let fix { roam(fix) }
    }
    private func rideStarted() {
        location.setDriving(true)
        UIApplication.shared.isIdleTimerDisabled = true
    }
    private func roam(_ fix: Fix) {
        problem = fix.accuracy > 65 ? "GPS yếu" : nil
        road.update(fix, vehicle: settings.vehicle)
        if street != road.name { street = road.name }
        if limit != road.limit { limit = road.limit }
        warnSpeed(fix)
        cruise(fix)
        band.move(MapRider(coord: fix.coord, heading: heading, speed: fix.speed ?? 0))
        band.show(bandFace, camera: CameraWatch.next(fix, cameras: cameras))
        activity.update(roamingState)
    }
    private var roamingState: RideAttributes.ContentState {
        RideAttributes.ContentState(
            symbol: camera == nil ? "location.north.fill" : "camera.fill", distance: camera.map { Say.short($0.meters) } ?? "", instruction: street ?? "Đang đi",
            left: "", arrival: nil, limit: limit?.limit, done: 0, problem: problem)
    }
    private func begin(_ route: Route) {
        guide = Guide(route)
        cameraWatch.setRoute(route, cameras: cameras)
        progress = nil
        rerouting = false
        toldWrongWay = false
        toldStops = 0
    }
    func stopDriving() {
        Journal.add(.route, "Người dùng dừng chuyến")
        activity.stop()
        band.endRide()
        finish()
    }
    private func arrive(_ trip: Trip) {
        Journal.add(.route, "Đến nơi")
        var last = activityState(progress)
        last.symbol = Turn.arrive.symbol
        last.distance = ""
        last.instruction = "Đã đến \(trip.destination.name)"
        last.done = 1
        last.problem = nil
        last.arrived = true
        activity.arrive(last)
        band.arrive(trip.destination.name)
        let end = isTrial ? "Chạy thử xong." : "Đã đến \(trip.destination.name)."
        finish()
        say("Bạn đã đến nơi", urgent: true)
        message = end
    }
    private func finish() {
        work?.cancel()
        speedWork?.cancel()
        voice.stop()
        road.stop()
        street = nil
        guide = nil
        routes = []
        speeds = []
        progress = nil
        limit = nil
        camera = nil
        rerouting = false
        changingTrip = false
        problem = nil
        stage = .browse
        following = true
        cameraWatch = CameraWatch()
        if isTrial {
            trialClock?.invalidate()
            trialClock = nil
            trial = nil
            isTrial = false
            fix = parked
        } else { ResumeStore.clear() }
        location.setDriving(false)
        UIApplication.shared.isIdleTimerDisabled = offline.download != nil
        PhoneNotices.clear()
    }
    func markCamera(_ kind: CameraKind, limit: Int? = nil) {
        guard let fix else { return }
        library.add(MyCamera(coord: fix.coord, heading: fix.course, limit: limit, kind: kind))
        message = "Đã lưu camera ở vị trí này."
    }

    private func received(_ fix: Fix) {
        self.fix = fix
        if let course = fix.course, (fix.speed ?? 0) > 1.5 { lastCourse = course }
        switch stage {
        case .driving(let trip): drive(fix, trip)
        case .roaming: roam(fix)
        case .choosing(let trip) where loading && work == nil: findRoutes(trip)
        default: cruise(fix)
        }
    }
    private func lostSignal() {
        guard isRiding else { return }
        problem = "Mất tín hiệu GPS"
        activity.update(isDriving ? activityState(progress) : roamingState)
        band.show(bandFace, camera: nil)
    }

    /// No route: still warn about cameras ahead while the app is open.
    private func cruise(_ fix: Fix) {
        guard settings.cameraWarning else { camera = nil; return }
        let hit = cameraWatch.ahead(fix, cameras: cameras)
        camera = hit?.0
        if let hit, hit.announce { announce(hit.0) }
    }

    private func drive(_ fix: Fix, _ trip: Trip) {
        guard var guide else { return }
        let (state, prompt) = guide.update(fix)
        self.guide = guide
        if !isTrial, Date().timeIntervalSince(savedAt) >= RideResume.interval {
            savedAt = Date()
            ResumeStore.save(RideResume(trip: trip.rest(after: guide.stopsPassed), savedAt: savedAt))
        }
        if guide.stopsPassed > toldStops {
            toldStops = guide.stopsPassed
            say("Đã đến điểm dừng \(toldStops)", urgent: false)
            Journal.add(.route, "Điểm dừng \(toldStops)")
        }
        switch state {
        case .weak: problem = "GPS yếu"
        case .drifting:
            problem = nil
            moveBand(fix, nil)
        case .offRoute:
            moveBand(fix, nil)
            problem = rerouting ? "Đang tìm lại đường…" : "Bạn đang ngoài tuyến"
            reroute(fix, trip, guide)
        case .arrived: return arrive(trip)
        case .onRoute(let p):
            progress = p
            moveBand(fix, p)
            if guide.wrongWay {
                problem = "Bạn đang đi ngược hướng"
                if !toldWrongWay {
                    toldWrongWay = true
                    say("Bạn đang đi ngược hướng", urgent: true)
                    band.alert(.wrongWay)
                }
                reroute(fix, trip, guide)
            } else {
                if rerouting, !changingTrip { work?.cancel(); rerouting = false }
                clock.onRoute()
                toldWrongWay = false
                problem = nil
            }
            warn(fix, p)
            if let prompt {
                say(prompt.text, urgent: prompt.urgent)
                Journal.add(.route, "\(Int(p.toNext)) m: \(prompt.text)")
                if settings.phoneNotices { PhoneNotices.post(Say.short(p.toNext), p.next.text) }
            }
        }
        activity.update(activityState(progress))
        band.show(bandFace, camera: progress.flatMap { cameraWatch.next(along: $0.along) })
    }
    /// `p` is nil away from the route.
    private func moveBand(_ fix: Fix, _ p: RideProgress?) {
        band.move(MapRider(coord: p?.coord ?? fix.coord, heading: p?.heading ?? lastCourse, speed: fix.speed ?? 0,
                           along: p?.along, toNext: p?.toNext))
    }
    private var bandFace: BandFace {
        var face = BandFace()
        face.progress = progress
        face.kph = Int(kph.rounded())
        face.limit = limit?.limit
        face.speeding = limit.map { kph > Double($0.limit) + 3 } ?? false
        face.road = stage == .roaming ? street ?? "" : nil
        face.problem = problem
        face.length = route?.length ?? 0
        return face
    }
    /// Speed limits and cameras.
    private func warn(_ fix: Fix, _ p: RideProgress) {
        limit = speeds.first { $0.from <= p.along && p.along < $0.to }
        warnSpeed(fix)
        if settings.speedWarning, let next = limitAhead.update(along: p.along, speed: fix.speed ?? 0, sections: speeds) {
            say("Sau \(Say.distance(next.from - p.along)), giới hạn \(next.limit)", urgent: false)
        }
        let hit = settings.cameraWarning ? cameraWatch.ahead(along: p.along, speed: fix.speed ?? 0) : nil
        camera = hit?.0
        if let hit, hit.announce { announce(hit.0) }
    }
    private func warnSpeed(_ fix: Fix) {
        guard settings.speedWarning, speedWatch.update(kph: kph, limit: limit?.limit, now: fix.time), let limit else { return }
        say("Bạn đang chạy quá tốc độ. Giới hạn \(limit.limit)", urgent: false)
    }
    private func announce(_ alert: CameraAlert) {
        say(alert.spoken, urgent: false)
    }
    private func say(_ text: String, urgent: Bool) { if settings.voice { voice.say(text, urgent: urgent) } }

    private func reroute(_ fix: Fix, _ trip: Trip, _ guide: Guide) {
        guard !rerouting, clock.mayAsk(Date()) else { return }
        rerouting = true
        problem = "Đang tìm lại đường…"
        let rest = trip.rest(after: guide.stopsPassed)
        Journal.add(.route, "Tìm lại đường, ngược hướng: \(guide.wrongWay), còn \(rest.stops.count) điểm dừng")
        if !guide.wrongWay { say("Đang tìm lại đường", urgent: false) }
        replaceRoute(rest, from: fix)
    }
    /// A stop to make first, chosen while riding.
    func addStop(_ place: SavedPlace) {
        guard case .driving(let trip) = stage, let guide, let fix else { return }
        var rest = trip.rest(after: guide.stopsPassed)
        guard rest.stops.count < Trip.maxStops else { message = "Mỗi chuyến có tối đa \(Trip.maxStops) điểm dừng."; return }
        rest.stops.insert(place, at: 0)
        rerouting = true
        changingTrip = true
        Journal.add(.route, "Thêm điểm dừng giữa chuyến")
        replaceRoute(rest, from: fix)
    }
    private func replaceRoute(_ rest: Trip, from fix: Fix) {
        work?.cancel()
        work = Task {
            defer { if !Task.isCancelled { rerouting = false; changingTrip = false } }
            do {
                let found = try await Services.routes(rest.points(from: fix.coord), heading: (fix.speed ?? 0) > 2 ? fix.course : nil,
                                                      vehicle: settings.vehicle, options: settings.routeOptions, alternates: 0)
                guard !Task.isCancelled, isDriving, let route = found.routes.first else { return }
                routes = [route]
                chosen = 0
                stage = .driving(rest)
                if isTrial { trial = TrialRide(route) }
                begin(route)
                band.newRoute(route)
                loadSpeeds()
                Journal.add(.route, "Tuyến mới \(Int(route.length)) m")
            } catch {
                // Off the route without a network: keep the old line on screen; the clock decides when to try again.
                Journal.add(.route, "Tìm lại đường lỗi: \(error.localizedDescription)")
                if changingTrip, !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    private func activityState(_ p: RideProgress?) -> RideAttributes.ContentState {
        let length = route?.length ?? 0
        return RideAttributes.ContentState(
            symbol: p?.next.turn.symbol ?? "location.north.fill", distance: p.map { Say.short($0.toNext) } ?? "",
            instruction: p?.next.text ?? "Đang định vị…", left: Say.short(p?.left ?? length),
            arrival: (p?.secondsLeft ?? route?.seconds).map { Date(timeIntervalSinceNow: $0) }.map(Self.minute),
            limit: limit?.limit, done: p.map { min(max($0.along / max(length, 1), 0), 1) } ?? 0, problem: problem)
    }
    /// Whole minutes, or the arrival time would change with every fix.
    private static func minute(_ date: Date) -> Date { Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded() * 60) }
}
