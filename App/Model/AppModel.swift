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

    @Published private(set) var stage = Stage.browse { didSet { location.needsCompass = !isRiding } }
    /// Where the last fix that was good for anything has the rider, for drawing them until the next one.
    private(set) var rider: RideMotion.Place?
    @Published private(set) var routes: [Route] = []
    /// They were found on this phone, not by the server.
    @Published private(set) var ownRoutes = false
    /// Where the rider was when these routes were asked for.
    private var askedFrom: Coord?
    @Published var chosen = 0 { didSet { if chosen != oldValue { loadSpeeds() } } }
    @Published private(set) var loading = false
    @Published var message: String?
    /// A camera on the map that was tapped.
    @Published var cameraShown: Place?
    @Published private(set) var locationDenied = false
    /// The iPhone gives this app only a rough place, which is of no use on a road.
    @Published private(set) var isRough = false

    private var noted: String?
    @Published private(set) var rerouting = false
    /// The rider has added a stop: that request goes on although the old route is being followed.
    @Published private(set) var changingTrip = false
    /// The Band's face for riding without a route: whether it is up, or what it waits for.
    @Published private(set) var hud = HudClock.State.off
    /// A ride that was cut off a short while ago.
    @Published var resumable: Trip?
    @Published var following = true
    @Published var layers: Set<PlaceKind> = [.camera]
    @Published var showsSigns = true
    /// Set to move the map once; the map clears it.
    @Published var focus: Coord?
    /// Words from a shared link that only has a name; the search screen opens with them.
    @Published var searchFor: SharedWords?
    /// A shared link is being read, which takes a second or two.
    @Published private(set) var isReadingLink = false

    let moment = RideMoment()
    let settings = Settings()
    let library = Library()
    let band = BandManager()
    let offline = OfflineMaps()
    let roads = RoadFiles()
    let places: PlaceStore
    let signs: SignStore
    /// House numbers and alleys of TP.HCM. Read when somebody looks for an address for the first time.
    private var houses: HouseNumbers?
    private var housesRead: Task<HouseNumbers?, Never>?
    /// The address that the ride goes to, when it is one.
    private var door: HouseAddress?
    /// Close to it: the houses beside the rider.
    private var beside: HouseNumbers.Passing?
    @Published private(set) var cameras = PlaceStore([])

    private let location = LocationService()
    private let voice = Voice()
    private let activity = RideActivity()
    private let road = RoadReader()
    private var roadSigns = RoadSignStore([])
    private var hudClock = HudClock()
    private var hudTimer: Timer?
    /// It is up now, and no other ride has pushed it aside.
    private var hudRuns = false
    private var guide: Guide?
    private var speeds: [SpeedSection] = []
    private var speedWatch = SpeedWatch()
    private var limitAhead = LimitAhead()
    private var cameraWatch = CameraWatch()
    private var clock = RerouteClock()
    private var memory = TurnMemory()
    /// New routes in a row that led back to where the rider had left the old one.
    private var ledBack = 0
    private var searchFailed = false
    private var toldFailure = false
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
        if isOnLine, let progress { return progress.heading }
        return isRiding || (fix?.speed ?? 0) > 1.5 ? lastCourse : compass ?? lastCourse
    }
    var isRiding: Bool { isDriving || stage == .roaming }
    private var kph: Double { moment.kph }
    // The moment's values by their own names. Private: a screen that shows one of them has to watch `moment`.
    private var fix: Fix? { get { moment.fix } set { moment.fix = newValue } }
    private var compass: Double? { get { moment.compass } set { moment.compass = newValue } }
    private var progress: RideProgress? { get { moment.progress } set { moment.progress = newValue } }
    private var isOnLine: Bool { get { moment.isOnLine } set { moment.isOnLine = newValue } }
    private var note: RideNote? { get { moment.note } set { moment.note = newValue } }
    private var remaining: (seconds: Double, meters: Double)? { get { moment.remaining } set { moment.remaining = newValue } }
    private var problem: String? { get { moment.problem } set { moment.problem = newValue } }
    private var limit: SpeedSection? { get { moment.limit } set { moment.limit = newValue } }
    private var camera: CameraAlert? { get { moment.camera } set { moment.camera = newValue } }
    private var ahead: [Ahead] { get { moment.ahead } set { moment.ahead = newValue } }
    private var street: String? { get { moment.street } set { moment.street = newValue } }
    private var house: String? { get { moment.house } set { moment.house = newValue } }
    /// The rider's place, once it is good enough to start a route from: a place that is off by a street gives a route from there.
    private var sharp: Fix? {
        guard let fix else { return nil }
        // Indoors and far from any Wi-Fi it may never get better.
        let patient = waitingSince.map { Date().timeIntervalSince($0) >= 8 } ?? false
        return fix.accuracy <= (patient && !isRough ? 2000 : 150) ? fix : nil
    }
    private var waitingSince: Date?
    /// Routes are waiting for the GPS, not for an answer.
    var isWaitingForPlace: Bool { loading && work == nil }

    init() {
        let file = Bundle.main.url(forResource: "places", withExtension: "json")
        places = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? PlaceStore(json: $0) } ?? PlaceStore([])
        let signFile = Bundle.main.url(forResource: "traffic-signs", withExtension: "json")
        signs = signFile.flatMap { try? Data(contentsOf: $0) }.flatMap { try? SignStore(json: $0) } ?? SignStore([])
        location.onFix = { [weak self] in
            guard let self else { return }
            self.locationDenied = false
            if self.isTrial { self.parked = $0 } else { self.received($0) }
        }
        location.onDenied = { [weak self] in
            self?.locationDenied = true
            self?.loading = false
        }
        location.onRough = { [weak self] in if self?.isRough != $0 { self?.isRough = $0 } }
        location.onSilence = { [weak self] in if self?.isTrial == false { self?.lostSignal() } }
        location.onHeading = { [weak self] in if self?.isRiding == false { self?.compass = $0 } }
        library.$cameras.sink { [weak self] mine in
            guard let self else { return }
            let own = mine.map {
                Place(id: $0.id.uuidString, kind: .camera, coord: $0.coord, name: "Camera của bạn",
                      detail: $0.limit.map(String.init) ?? "", heading: $0.heading, camera: $0.kind ?? ($0.limit == nil ? .other : .speed))
            }
            self.cameras = PlaceStore(self.places.all.filter { $0.kind == .camera } + own)
            self.knowRoad(self.settings.vehicle)
        }.store(in: &links)
        settings.$vehicle.dropFirst().sink { [weak self] in self?.knowRoad($0) }.store(in: &links)
        settings.$hud.dropFirst().removeDuplicates().sink { [weak self] in self?.switchHud($0) }.store(in: &links)
        // Views observe this model; pass on changes of the lists it owns.
        library.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &links)
        Journal.add(.app, "Mở app")
        activity.clear()
        resumable = ResumeStore.load()
        location.start()
        wakeHud()
        band.onStop = { [weak self] in
            guard let self else { return }
            if self.isRiding { self.stopDriving() } else { self.settings.hud = false }
        }
        settings.$band.sink { [weak self] in self?.band.look = $0 }.store(in: &links)
        settings.$glides.sink { [weak self] in self?.band.turnsPictures = $0 }.store(in: &links)
        offline.$download.map { $0 != nil }.removeDuplicates().sink { [weak self] busy in
            UIApplication.shared.isIdleTimerDisabled = busy || self?.isRiding == true
        }.store(in: &links)
    }

    /// The app is on screen again.
    func returned() {
        location.setOnScreen(true)
        location.askAgain()
        wakeHud()
        // The rider may have copied roads by cable in the meantime.
        Task { await roads.scan() }
    }
    func left() { location.setOnScreen(false) }

    // MARK: Choosing a destination

    /// A link opened from another app or pasted into the search field.
    func open(text: String) {
        guard !isDriving else { message = "Đang dẫn đường. Kết thúc chuyến này rồi mở lại liên kết."; return }
        work?.cancel()
        isReadingLink = true
        work = Task {
            do {
                let found = try await read(text)
                guard !Task.isCancelled else { return }
                isReadingLink = false
                switch found {
                case .place(let place): show(place)
                case .point(let c, let name): pick(c, name: name)
                case .words(let words): searchFor = words
                }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                isReadingLink = false
                message = error.localizedDescription
            }
        }
    }
    /// What is left of a shared place when nobody can say where it is.
    struct SharedWords: Equatable {
        /// For the search field.
        let words: String
        /// With ward and district, which tell streets of the same name apart.
        let full: String
        /// There was a link, but nobody could say which place it means.
        let isFromLink: Bool
    }
    private enum Found { case place(SavedPlace), point(Coord, String?), words(SharedWords) }
    private func read(_ text: String) async throws -> Found {
        do { return try await follow(text) } catch ServiceError.deadLink {
            // Words without a link, an address from a message say, or beside one that leads nowhere.
            let words = SharedLink.words(in: text)
            guard !words.isEmpty else { throw ServiceError.deadLink }
            return .words(SharedWords(words: GooglePlace.search(for: words), full: words, isFromLink: text.contains("://")))
        }
    }
    private func follow(_ text: String) async throws -> Found {
        var text = text
        var found = SharedLink.read(text)
        if case .short(let link)? = found {
            text = try await Services.expand(link).absoluteString
            found = SharedLink.read(text)
        }
        if case .google(let id, let name)? = found {
            if let place = try await Services.googlePlace(id, name: name) { return .place(place) }
            found = SharedLink.read(text, asksGoogle: false)
        }
        switch found {
        case .point(let c, let name)?:
            // "82 Đường Số 27, Phường 6, Gò Vấp": the link itself knows the address.
            guard let name, name.contains(",") else { return .point(c, name) }
            let (title, address) = GooglePlace.split(name)
            return .place(SavedPlace(name: title, address: address, coord: c))
        case .name(let name)?: return .words(SharedWords(words: GooglePlace.search(for: name), full: name, isFromLink: true))
        case .plusCode(let code)?:
            var near = fix?.coord
            if !code.isFull, !code.locality.isEmpty { near = try await Services.search(code.locality, near: near).first?.place.coord ?? near }
            guard let c = code.coordinate(near: near) else { throw ServiceError.deadLink }
            return .point(c, nil)
        default: throw ServiceError.deadLink
        }
    }
    /// What a link leads to, for a stop or a start: a place, or words to look for when the link does not tell.
    enum Target { case place(SavedPlace), words(SharedWords) }
    func target(of text: String) async throws -> Target {
        switch try await read(text) {
        case .place(let place): return .place(place)
        case .point(let c, let name):
            let known = await Services.name(of: c)
            return .place(SavedPlace(name: name ?? known?.name ?? "Điểm đã chọn", address: known?.address ?? "", coord: c))
        case .words(let words): return .words(words)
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
        waitingSince = nil
        if case .choosing(let trip) = stage { stage = .place(trip.destination) } else { stage = .browse }
    }
    private func cancelSearch() {
        work?.cancel()
        isReadingLink = false
        loading = false
        startWhenFound = false
        routes = []
    }

    func findRoutes(_ trip: Trip) {
        guard !locationDenied || trip.start != nil else { message = "Hãy cho phép GNavi dùng vị trí trong Cài đặt."; return }
        work?.cancel()
        isReadingLink = false
        stage = .choosing(trip)
        routes = []
        loading = true
        // Without a good position yet, the first one starts the request.
        guard let here = trip.start?.coord ?? sharp?.coord else {
            work = nil
            if waitingSince == nil {
                waitingSince = Date()
                location.askAgain()
                location.askPrecise()
            }
            return
        }
        waitingSince = nil
        work = Task {
            do {
                let found = try await Services.routes(trip.points(from: here), vehicle: settings.vehicle, options: settings.routeOptions, alternates: 2)
                guard !Task.isCancelled else { return }
                routes = found.routes
                ownRoutes = found.own
                askedFrom = here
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
        setOff(trip, route, from: askedFrom)
        if let fix { drive(fix, trip) }
    }
    private func setOff(_ trip: Trip, _ route: Route, from: Coord? = nil) {
        startWhenFound = false
        leaveRoad()
        clock = RerouteClock()
        ledBack = 0
        // A shop has a name of its own, and its address stands below.
        door = HouseAddress(trip.destination.name) ?? HouseAddress(trip.destination.address)
        if door != nil { Task { _ = await readHouses() } }
        begin(route, from: from)
        stage = .driving(trip)
        following = true
        savedAt = .distantPast
        rideStarted()
        var first = activityState(nil)
        first.instruction = route.maneuvers[0].text
        activity.start(trip.destination.name, first)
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
        leaveRoad()
        loadSigns()
        speedWatch = SpeedWatch()
        rideStarted()
        Journal.add(.route, "Bắt đầu đi không có tuyến")
        activity.start("Đi không có tuyến", roadState)
        band.startRide(to: "Đi không có tuyến", nil)
        if let fix { roam(fix) }
    }
    private func rideStarted() {
        location.set(.ride)
        location.askPrecise()
        UIApplication.shared.isIdleTimerDisabled = true
        hudRuns = false
    }
    private func roam(_ fix: Fix) {
        follow(fix)
        rider = offLine(fix)
        band.move(MapRider(coord: fix.coord, heading: heading, speed: fix.speed ?? 0))
        band.show(bandFace, camera: nextCamera)
        activity.update(roadState)
    }
    private var roadState: RideAttributes.ContentState {
        let next = ahead.first { $0.meters <= 500 }
        return RideAttributes.ContentState(
            symbol: next?.what.symbol ?? "location.north.fill", distance: next.map { Say.short($0.meters) } ?? "",
            instruction: next?.what.title ?? street?.nonEmpty ?? "Đang đi", left: "", arrival: nil, limit: limit?.limit, done: 0, problem: problem)
    }

    // MARK: The road without a route

    /// What the rider wants to be told about: on a ride as the Settings have it, for the HUD as its own card has it.
    private var topics: Set<RoadTopic> {
        guard isRiding else { return settings.band.topics }
        var topics = settings.band.topics.intersection([.turn, .hazard])
        if settings.speedWarning { topics.insert(.limit) }
        if settings.cameraWarning { topics.insert(.camera) }
        return topics
    }
    private func follow(_ fix: Fix) {
        problem = isRough ? RideNote.rough.brief : fix.accuracy > 65 ? "GPS yếu" : nil
        road.update(fix)
        if street != road.street { street = road.street }
        if limit != road.limit { limit = road.limit }
        ahead = road.ahead(topics)
        camera = topics.contains(.camera) ? nextCamera.flatMap { $0.meters <= 500 ? $0 : nil } : nil
        if let words = road.say(fix, topics) {
            Journal.add(.route, "Đọc: \(words)")
            say(words, urgent: false)
        }
        if topics.contains(.limit) { warnSpeed(fix) }
    }
    private var nextCamera: CameraAlert? {
        guard let next = road.ahead([.camera]).first, case .camera(let place) = next.what else { return nil }
        return CameraAlert(camera: place, meters: next.meters)
    }
    /// The street under the wheels, or why there is no name to show.
    var streetLine: String {
        if let street { return street.nonEmpty ?? "Đường không có tên" }
        if road.isBlind { return "Chưa tải được bản đồ ở đây" }
        return kph < 6 ? "Tên đường hiện khi xe chạy" : "Đang tìm tên đường…"
    }
    private func leaveRoad() {
        road.stop()
        street = nil
        ahead = []
        camera = nil
        limit = nil
    }
    private func knowRoad(_ vehicle: Vehicle) { road.use(cameras: cameras, signs: roadSigns, vehicle: vehicle) }
    /// Only needed without a route, and reading them takes a moment.
    private func loadSigns() {
        guard roadSigns.all.isEmpty else { return }
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                Bundle.main.url(forResource: "signs", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? RoadSignStore(json: $0) }
            }.value
            guard let found else { return }
            roadSigns = found
            knowRoad(settings.vehicle)
        }
    }

    // MARK: HUD: the same on the Band, behind whatever the phone shows

    private func switchHud(_ on: Bool) {
        if on {
            guard !locationDenied else {
                message = "Hãy cho phép GNavi dùng vị trí trong Cài đặt."
                // Not at once: the new value is only on its way into the settings.
                Task { settings.hud = false }
                return
            }
            location.askPrecise()
            hudClock.start(Date())
        } else { hudClock.stop() }
        followHud()
    }
    /// Without waiting until the rider sets off.
    func showHud() {
        guard settings.hud else { return }
        hudClock.start(Date())
        followHud()
    }
    private func wakeHud() {
        guard settings.hud, !isRiding else { return }
        if hudClock.state != .on { hudClock.wait(Date()) }
        followHud()
        if hudRuns, !activity.isOn { activity.start(Self.hudName, roadState) }
    }
    private static let hudName = "HUD khi không dẫn đường"
    /// Brings everything in line with the clock. A ride that shows on the phone comes first; the HUD goes on after it.
    private func followHud() {
        let state = hudClock.state, isAwake = state != .off && state != .asleep
        if hud != state {
            Journal.add(.route, "HUD: \(state.rawValue)")
            hud = state
            if isAwake, hudTimer == nil {
                let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tickHud() } }
                RunLoop.main.add(timer, forMode: .common)
                hudTimer = timer
            } else if !isAwake {
                hudTimer?.invalidate()
                hudTimer = nil
            }
        }
        guard !isRiding else { return }
        location.set(!isAwake ? .idle : state == .resting ? .rest : .ride)
        if state == .on, !hudRuns {
            hudRuns = true
            leaveRoad()
            loadSigns()
            speedWatch = SpeedWatch()
            if let fix { follow(fix) }
            band.showHud(bandFace)
            if activity.isOn { activity.update(roadState) } else { activity.start(Self.hudName, roadState) }
        } else if state != .on, hudRuns {
            hudRuns = false
            leaveRoad()
            problem = nil
            band.endHud(isAwake ? "HUD đang nghỉ" : "Đã tắt HUD", isAwake ? "Tự bật lại khi xe chạy" : "")
            var rest = roadState
            (rest.symbol, rest.instruction) = ("moon.zzz.fill", "HUD đang nghỉ, tự bật lại khi xe chạy")
            activity.rest(rest)
        }
        if !isAwake { activity.stop() }
    }
    private func tickHud() {
        hudClock.tick(Date())
        followHud()
    }

    // MARK: On the route

    /// `isNew`: found on the way, after the rider has left the old one or added a stop. `from`: the place it was asked for.
    private func begin(_ route: Route, isNew: Bool = false, from: Coord?) {
        guide = Guide(route, isNew: isNew, from: from)
        memory = TurnMemory()
        cameraWatch.setRoute(route, cameras: cameras)
        lose(isRough ? .rough : .gps(nil))
        remaining = (route.seconds, route.length)
        (rerouting, searchFailed, toldFailure, toldWrongWay) = (false, false, false, false)
        toldStops = 0
    }
    /// No turn to show: the rider is not on the route, or nobody knows.
    private func lose(_ why: RideNote) {
        isOnLine = false
        progress = nil
        limit = nil
        note = why
    }
    private func logNote() {
        guard noted != note?.title else { return }
        noted = note?.title
        Journal.add(.route, "Màn hình: \(noted ?? "có chỉ dẫn")")
    }
    /// The iPhone gives only a rough place: asks for the exact one, and opens the Settings when it is refused.
    func askPrecise() {
        location.askPrecise { [weak self] given in
            self?.isRough = !given
            if !given { PhoneSettings.open() }
        }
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
        // From here on the rider needs to know which alleys to take.
        band.arrive(door?.brief?.replacingOccurrences(of: " · ", with: "\n") ?? trip.destination.name)
        let end = isTrial ? "Chạy thử xong." : "Đã đến \(trip.destination.name)." + (door?.brief == nil ? "" : " Lối vào: \(door?.way ?? "").")
        finish()
        // Still a word of the ride, whatever the HUD may say from now on.
        if settings.voice { voice.say("Bạn đã đến nơi", urgent: true) }
        message = end
    }
    private func finish() {
        work?.cancel()
        speedWork?.cancel()
        voice.stop()
        leaveRoad()
        guide = nil
        rider = nil
        routes = []
        speeds = []
        progress = nil
        isOnLine = false
        note = nil
        door = nil
        beside = nil
        house = nil
        remaining = nil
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
        } else {
            ResumeStore.clear()
            if settings.hud { hudClock.wait(Date()) }
        }
        followHud()
        UIApplication.shared.isIdleTimerDisabled = offline.download != nil
        PhoneNotices.clear()
    }
    func markCamera(_ kind: CameraKind, limit: Int? = nil) {
        guard let fix else { return }
        library.add(MyCamera(coord: fix.coord, heading: fix.course, limit: limit, kind: kind))
        message = "Đã lưu camera ở vị trí này."
    }

    private func received(_ fix: Fix) {
        let from = CACurrentMediaTime()
        defer { RideMeter.current?.thought(CACurrentMediaTime() - from) }
        self.fix = fix
        if let course = fix.course, (fix.speed ?? 0) > 1.5 { lastCourse = course }
        switch stage {
        case .driving(let trip): drive(fix, trip)
        case .roaming: roam(fix)
        default:
            if case .choosing(let trip) = stage, loading, work == nil { findRoutes(trip) }
            hudClock.update(fix)
            followHud()
            if hudRuns {
                follow(fix)
                band.showHud(bandFace)
                activity.update(roadState)
            } else if hud == .off || hud == .asleep { cruise(fix) }
        }
    }
    private func lostSignal() {
        guard isRiding || hudRuns else { return }
        problem = "Mất tín hiệu GPS"
        if isDriving, !memory.away(Date(), isVague: true) { lose(.gps(nil)) }
        logNote()
        activity.update(isDriving ? activityState(progress) : roadState)
        if hudRuns { band.showHud(bandFace) } else { band.show(bandFace, camera: nil) }
    }

    /// Neither a route nor the HUD: still warn about cameras ahead while the app is open.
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
        case .arrived: return arrive(trip)
        case .weak:
            problem = "GPS yếu"
            // In a tunnel the route is still the best guess for a while.
            if !memory.away(fix.time, isVague: true) { lose(isRough ? .rough : .gps(fix.accuracy)) }
        case .drifting:
            problem = nil
            isOnLine = false
            rider = offLine(fix)
            moveBand(fix, nil)
            if !memory.away(fix.time) { lose(rerouting ? .searching : .away(guide.away ?? 0, guide.street)) }
        case .offRoute:
            problem = nil
            _ = memory.away(fix.time)
            rider = offLine(fix)
            moveBand(fix, nil)
            lose(rerouting ? .searching : searchFailed ? .failed : .away(guide.away ?? 0, guide.street))
            reroute(fix, trip, guide)
        case .onRoute(let p):
            memory.onRoute(fix.time)
            (progress, isOnLine) = (p, true)
            rider = .init(coord: p.coord, heading: p.heading, speed: fix.speed ?? 0, along: p.along, time: fix.time)
            note = rerouting && !changingTrip ? .searching : nil
            remaining = (p.secondsLeft, p.left)
            beside = p.left <= Self.closeToTheDoor ? door.flatMap {
                houses?.passing(p.coord, heading: p.heading, to: $0, at: trip.destination.coord, ahead: route?.rest(from: p.along))
            } : nil
            let words = p.left <= Self.closeToTheDoor ? door.flatMap { beside?.text(for: $0) ?? $0.brief } : nil
            if house != words { house = words }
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
                problem = nil
                // One place on the old line may be a street crossed. After several the rider is back, and needs no other route.
                if memory.isBack {
                    if rerouting, !changingTrip { work?.cancel(); rerouting = false; note = nil }
                    clock.onRoute()
                    (searchFailed, toldFailure, toldWrongWay) = (false, false, false)
                }
            }
            warn(fix, p)
            if let prompt {
                say(prompt.text, urgent: prompt.urgent)
                Journal.add(.route, "\(Int(p.toNext)) m: \(prompt.text)")
                if settings.phoneNotices { PhoneNotices.post(Say.short(p.toNext), p.next.text) }
            }
        }
        // Off the route the cameras ahead still count.
        if progress == nil, state != .weak { cruise(fix) }
        logNote()
        activity.update(activityState(progress))
        band.show(bandFace, camera: progress.map { cameraWatch.next(along: $0.along) } ?? CameraWatch.next(fix, cameras: cameras))
    }
    /// Metres before the end where the house numbers begin to matter.
    private static let closeToTheDoor = 400.0
    /// Made by scripts/build_numbers.sh. Without it the app has no house numbers of its own, and everything else goes on.
    nonisolated static let houseFile = Bundle.main.url(forResource: "numbers", withExtension: "bin")
    private func readHouses() async -> HouseNumbers? {
        let read = housesRead ?? Task.detached(priority: .userInitiated) {
            // `-houses <file>`: a town of its own for `testAnAlley`.
            let file = UserDefaults.standard.string(forKey: "houses").map { URL(fileURLWithPath: $0) } ?? Self.houseFile
            return file.flatMap { try? Data(contentsOf: $0) }.flatMap { HouseNumbers($0) }
        }
        housesRead = read
        houses = await read.value
        return houses
    }
    /// Places that an address in TP.HCM may mean. Needs no network.
    func doors(_ words: String) async -> [HouseNumbers.Spot] {
        guard let address = HouseAddress(words), let houses = await readHouses() else { return [] }
        return houses.find(address, near: fix?.coord)
    }
    /// `p` is nil away from the route.
    private func offLine(_ fix: Fix) -> RideMotion.Place { .init(coord: fix.coord, heading: lastCourse, speed: fix.speed ?? 0, time: fix.time) }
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
        face.road = isDriving ? nil : street ?? ""
        face.ahead = ahead
        face.note = note
        face.problem = problem
        face.length = route?.length ?? 0
        face.beside = door.flatMap { beside?.text(for: $0, isShort: true) }
        face.door = house == nil ? nil : door?.brief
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
    /// The button with the loudspeaker is about whatever is being read out: the ride, or the HUD.
    var isSpoken: Bool {
        get { hud != .off && !isRiding ? settings.hudVoice : settings.voice }
        set { if hud != .off && !isRiding { settings.hudVoice = newValue } else { settings.voice = newValue } }
    }
    private func say(_ text: String, urgent: Bool) { if isSpoken { voice.say(text, urgent: urgent) } }

    private func reroute(_ fix: Fix, _ trip: Trip, _ guide: Guide) {
        guard !rerouting, clock.mayAsk(Date()) else { return }
        rerouting = true
        note = .searching
        let rest = trip.rest(after: guide.stopsPassed)
        // Whoever has just turned down a way back means to go on. Whoever sets off from another place has not turned down anything.
        let isElsewhere = !guide.isJoined && (fix.speed ?? 0) <= 2
        let leaving = isElsewhere ? nil : guide.leaving(times: guide.furthest < 500 ? ledBack : 0)
        Journal.add(.route, "Tìm lại đường, cách tuyến \(Int(guide.away ?? -1)) m, ngược hướng: \(guide.wrongWay), "
            + "không quay lại \(leaving?.times ?? 0) lần, còn \(rest.stops.count) điểm dừng")
        replaceRoute(rest, from: fix, leaving: leaving)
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
    /// `leaving`: where the rider has left the route; nil when they have changed the trip, or set off from another place.
    private func replaceRoute(_ rest: Trip, from fix: Fix, leaving: Leaving? = nil) {
        work?.cancel()
        let points = rest.points(from: fix.coord), heading = (fix.speed ?? 0) > 2 ? fix.course : nil
        let vehicle = settings.vehicle, options = settings.routeOptions
        work = Task {
            defer { if !Task.isCancelled { rerouting = false; changingTrip = false } }
            do {
                let found: Services.Found
                if let leaving {
                    found = try await Services.onward(points, heading: heading, vehicle: vehicle, options: options, leaving: leaving)
                } else {
                    found = try await Services.routes(points, heading: heading, vehicle: vehicle, options: options, alternates: 0, hurry: true)
                }
                guard !Task.isCancelled, isDriving, let route = found.routes.first else { return }
                let turnsBack = leaving.map { Onward.returns(route, to: $0) } ?? false
                ledBack = turnsBack ? (leaving?.times ?? 0) + 1 : 0
                routes = [route]
                ownRoutes = found.own
                chosen = 0
                stage = .driving(rest)
                if isTrial { trial = TrialRide(route) }
                begin(route, isNew: true, from: points[0])
                changingTrip = false
                band.newRoute(route)
                loadSpeeds()
                Journal.add(.route, "Tuyến mới \(Int(route.length)) m, \(found.own ? "tìm trên máy" : "từ máy chủ")\(turnsBack ? ", quay lại chỗ cũ" : "")")
                // The rider has gone on in the meantime. Their newest place shows the first turn at once.
                if let now = self.fix { drive(now, rest) }
            } catch {
                guard !Task.isCancelled else { return }
                // Without a network the old line stays on the map; the clock decides when to try again.
                Journal.add(.route, "Tìm lại đường lỗi: \(error.localizedDescription)")
                if changingTrip { message = error.localizedDescription; return }
                searchFailed = true
                if note == .searching { note = .failed }
                if !toldFailure {
                    toldFailure = true
                    say("Chưa tìm được đường mới. Bạn cứ đi tiếp", urgent: false)
                }
            }
        }
    }

    private func activityState(_ p: RideProgress?) -> RideAttributes.ContentState {
        let length = route?.length ?? 0
        return RideAttributes.ContentState(
            symbol: p?.next.turn.symbol ?? "location.north.fill", distance: p.map { Say.short($0.toNext) } ?? note?.distance ?? "",
            instruction: p?.next.text ?? note?.title ?? RideNote.gps(nil).title, left: Say.short(p?.left ?? remaining?.meters ?? length),
            arrival: (p?.secondsLeft ?? remaining?.seconds ?? route?.seconds).map { Date(timeIntervalSinceNow: $0) }.map(Self.minute),
            limit: limit?.limit, done: p.map { min(max($0.along / max(length, 1), 0), 1) } ?? 0, problem: problem)
    }
    /// Whole minutes, or the arrival time would change with every fix.
    private static func minute(_ date: Date) -> Date { Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded() * 60) }
}
