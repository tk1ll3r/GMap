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
    /// The ways to go; during a ride only the one that is being followed.
    @Published private(set) var choices: [RouteChoice] = []
    /// Which of them the map draws in blue.
    @Published private(set) var chosen = 0
    /// Until the first of them is there.
    @Published private(set) var loading = false
    /// There may be more to come.
    @Published private(set) var isLookingFurther = false
    /// No road goes there, only a ferry.
    @Published private(set) var needsFerry = false
    /// What is known about the roads of these routes, by their shape.
    @Published private(set) var facts: [String: RoadFacts] = [:]
    /// Counts the searches: the map shows the whole of each once.
    private(set) var searches = 0
    private var search: RouteChoices?
    /// The route that the rider has tapped. Until then it is the best one for their style.
    private var picked: Route?
    /// Where the rider was when these routes were asked for.
    private var askedFrom: Coord?
    /// Other ways to go on, for a rider under way who has asked for them.
    @Published private(set) var offers: Offers?
    struct Offers: Equatable {
        struct Offer: Equatable {
            /// From the fork on.
            let choice: RouteChoice
            /// Metres along the route being followed where this one turns off.
            let parting: Double
        }
        /// Where all of them begin, in metres along the route being followed.
        let fork: Double
        var list: [Offer] = []
        var isComplete = false
        /// Why there are none.
        var note: String?
        /// They go away by themselves.
        var until: Date
    }
    @Published var message: String?
    /// A camera or signs on the map that were tapped.
    @Published var cameraShown: Place?
    @Published var signsShown: SignsShown?
    enum SignsShown: Identifiable {
        case map(SignPost), own(SignData.Post, SignData)
        var coord: Coord { switch self { case .map(let post): return post.coord; case .own(let post, _): return post.coord } }
        var id: Coord { coord }
    }
    @Published private(set) var locationDenied = false
    /// The iPhone gives this app only a rough place, which is of no use on a road.
    @Published private(set) var isRough = false
    /// Places are allowed at any time: waiting for a shake costs next to nothing.
    @Published private(set) var isAlwaysAllowed = false

    private var noted: String?
    @Published private(set) var rerouting = false
    /// The rider has added a stop: that request goes on although the old route is being followed.
    @Published private(set) var changingTrip = false
    /// The Band's face for riding without a route: whether it is up, or what it waits for.
    @Published private(set) var hud = HudClock.State.off
    /// A ride that was cut off a short while ago.
    @Published var resumable: RideResume?
    @Published var following = true
    @Published var layers: Set<PlaceKind> = [.camera]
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
    let signFiles = SignFiles()
    let places: PlaceStore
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
    @Published private(set) var roadSigns = RoadSignStore([])
    private var readsSigns = false
    private var hudClock = HudClock()
    private var hudTimer: Timer?
    /// Runs as long as a shake of the Band may switch the HUD on.
    private var shakeTimer: Timer?
    private var shakeGate = ShakeGate()
    private var isTryingShake = false
    private var trail = Trail()
    private var lastSpot: Fix?
    /// When somebody was last on a ride or looked at the app.
    private var usedAt = Date()
    private var isOnScreen = true
    /// Time that iOS gives the app to finish something with the Band after it has left the screen.
    private var errandTime = UIBackgroundTaskIdentifier.invalid, isTimeSpent = false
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
    private var factsWork: Task<Void, Never>?
    private var offerWork: Task<Void, Never>?
    private var savedAt = Date.distantPast
    /// Drive off as soon as a route is there that was asked for like this: going on with a ride, or starting far from the previewed start.
    private var startWith: RouteOptions?
    /// The ride is only being tried out: `trial` says where the rider is, not the GPS.
    @Published private(set) var isTrial = false
    private var trial: TrialRide?
    private var trialClock: Timer?
    /// Where the rider really is meanwhile.
    private var parked: Fix?
    private var links: Set<AnyCancellable> = []

    var choice: RouteChoice? { choices.indices.contains(chosen) ? choices[chosen] : nil }
    var route: Route? { choice?.route }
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
    private var camera: CameraAlert? { get { moment.camera } set { moment.camera = newValue; postCamera(); brake() } }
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
        location.onBeat = { [weak self] in if self?.isTrial == false, self?.endForgotten() == false { self?.restGPS() } }
        location.onAlways = { [weak self] in if self?.isAlwaysAllowed != $0 { self?.isAlwaysAllowed = $0 } }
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
        settings.$mapSigns.sink { [weak self] in
            guard let self, $0 else { return }
            self.loadSigns()
        }.store(in: &links)
        // Views observe this model; pass on changes of the lists it owns.
        for list in [library.objectWillChange, signFiles.objectWillChange] { list.sink { [weak self] in self?.objectWillChange.send() }.store(in: &links) }
        Journal.add(.app, "Mở app")
        tellHowItEnded()
        activity.clear()
        resumable = ResumeStore.load()
        location.start()
        Task { await signFiles.scan() }
        wakeHud()
        band.giveBackQuiet()
        band.onStop = { [weak self] in
            guard let self else { return }
            if self.isRiding { self.stopDriving() } else if self.errand != nil { self.back() } else { self.settings.hud = false }
        }
        band.keepAwake = { [weak self] in self?.keepAwake($0) }
        band.onShake = { [weak self] in self?.shaken() }
        band.feels = { [weak self] isHud in self?.feels(at: isHud ? .hud : .ride) ?? 0 }
        settings.$band.sink { [weak self] in self?.band.look = $0 }.store(in: &links)
        settings.$shake.combineLatest(band.$isSetUp).sink { [weak self] in
            self?.awaitShake($0, $1)
            self?.askForSleep()
        }.store(in: &links)
        settings.$bandQuiet.sink { [weak self] in self?.band.hushes = $0 }.store(in: &links)
        settings.$glides.sink { [weak self] in self?.band.turnsPictures = $0 }.store(in: &links)
        offline.$download.map { $0 != nil }.removeDuplicates().sink { [weak self] busy in
            UIApplication.shared.isIdleTimerDisabled = busy || self?.isRiding == true
        }.store(in: &links)
    }

    /// The app is on screen again.
    func returned() {
        isOnScreen = true
        location.setOnScreen(true)
        location.askAgain()
        awaitShake(settings.shake, band.isSetUp)
        askForSleep()
        rest.wake(Date())
        restGPS()
        wakeHud()
        // Set off by a shake, with the phone in the pocket.
        if isRiding, activity.isDue { startActivity() }
        band.giveBackQuiet()
        // The rider may have copied files by cable in the meantime.
        Task {
            await roads.scan()
            await signFiles.scan()
        }
    }
    func left() {
        isOnScreen = false
        location.setOnScreen(false)
        rest.wake(Date())
        stillWaiting()
    }
    private func keepAwake(_ on: Bool) {
        let app = UIApplication.shared
        if !on || isOnScreen { isTimeSpent = false }
        if on, !isOnScreen, !isTimeSpent, errandTime == .invalid {
            // Whoever asks for more when it is over gets the app killed.
            errandTime = app.beginBackgroundTask { [weak self] in
                self?.keepAwake(false)
                self?.isTimeSpent = true
            }
        } else if !on || isOnScreen, errandTime != .invalid {
            app.endBackgroundTask(errandTime)
            errandTime = .invalid
        }
    }
    /// For the journal: when iOS or the rider has ended the app while the Band waited for a shake, nothing else tells of it.
    private static let waitedKey = "waitedLast"
    private func stillWaiting() {
        if shakeTimer != nil { UserDefaults.standard.set(Date(), forKey: Self.waitedKey) } else { UserDefaults.standard.removeObject(forKey: Self.waitedKey) }
    }
    private func tellHowItEnded() {
        guard let last = UserDefaults.standard.object(forKey: Self.waitedKey) as? Date else { return }
        UserDefaults.standard.removeObject(forKey: Self.waitedKey)
        Journal.add(.app, "Lần trước app bị tắt trong lúc chờ lắc, lần cuối còn chạy cách đây \(Int(-last.timeIntervalSinceNow / 60)) phút")
    }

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
        dropErrand()
        cancelSearch()
        following = false
        stage = .place(place)
        focus = place.coord
    }
    func back() {
        if errand != nil {
            dropErrand()
            cancelSearch()
            waitingSince = nil
            stage = .browse
            return followHud()
        }
        cancelSearch()
        waitingSince = nil
        if case .choosing(let trip) = stage { stage = .place(trip.destination) } else { stage = .browse }
    }
    private func cancelSearch() {
        work?.cancel()
        isReadingLink = false
        loading = false
        startWith = nil
        forgetRoutes()
    }
    private func forgetRoutes() {
        factsWork?.cancel()
        choices = []
        chosen = 0
        (isLookingFurther, needsFerry) = (false, false)
        facts = [:]
        speeds = []
        search = nil
        picked = nil
    }

    func findRoutes(_ trip: Trip) {
        guard !locationDenied || trip.start != nil else { message = "Hãy cho phép GNavi dùng vị trí trong Cài đặt."; return }
        work?.cancel()
        isReadingLink = false
        stage = .choosing(trip)
        forgetRoutes()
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
        askedFrom = here
        searches += 1
        let points = trip.points(from: here), vehicle = settings.vehicle
        work = Task {
            var all = RouteChoices(points, startWith ?? settings.routeOptions)
            // One question for each style, the rider's own first. They may change it while the answers come in.
            while let question = all.next(startWith?.style ?? settings.roadStyle) {
                do {
                    let found = try await Services.routes(points, vehicle: vehicle, options: question.options, alternates: 2, ownFirst: !loading)
                    guard !Task.isCancelled else { return }
                    all.add(found.routes, for: question, isOwn: found.own, isDoubtful: found.doubtful)
                } catch {
                    guard !Task.isCancelled, !(error is CancellationError) else { return }
                    Journal.add(.route, "Tìm đường lỗi: \(error.localizedDescription)")
                    guard loading else {
                        // The other styles are extras. A server that does not answer is left alone.
                        all.add([], for: question)
                        if case ServiceError.noRoute = error { continue } else { break }
                    }
                    message = error.localizedDescription
                    loading = false
                    startWith = nil
                    stage = .place(trip.destination)
                    giveUp(error.localizedDescription)
                    return
                }
                search = all
                (loading, isLookingFurther) = (false, true)
                arrange()
                guard startWith != nil else { continue }
                if let fix = self.fix, errand?.place.isWrong(fix) == true {
                    Journal.add(.route, "GPS cho thấy đang ở chỗ khác, tìm lại từ đó")
                    return findRoutes(trip)
                }
                return startDriving()
            }
            isLookingFurther = false
            Journal.add(.route, "Có \(choices.count) tuyến: " + choices.map { "\($0.style.title) \(Int($0.route.length)) m\($0.route.hasFerry ? " qua phà" : "")" }.joined(separator: ", ")
                + ", \(trip.stops.count) điểm dừng")
            loadFacts()
        }
    }
    /// Puts what was found into the order for the rider's style.
    private func arrange() {
        guard let search else { return }
        let before = route
        choices = search.list(settings.roadStyle, keeping: [picked].compactMap { $0 })
        chosen = choices.firstIndex { $0.route == picked } ?? 0
        needsFerry = search.needsFerry
        if route != before { roadChanged() }
    }
    /// The rider likes other roads now. Nothing has to be asked for that.
    func restyle() {
        guard case .choosing = stage else { return }
        picked = nil
        arrange()
    }
    func choose(_ i: Int) {
        guard case .choosing = stage, choices.indices.contains(i) else { return }
        picked = choices[i].route
        guard i != chosen else { return }
        chosen = i
        roadChanged()
    }
    /// Another route is the one to follow.
    private func roadChanged() {
        limit = nil
        limitAhead = LimitAhead()
        speeds = route.flatMap { facts[$0.shape] }?.limits ?? []
        // The server takes one question a second: first all the routes.
        if !isLookingFurther { loadFacts() }
    }
    /// The limits on the chosen route, then what kind of roads the others use. The ride goes on without them.
    private func loadFacts() {
        factsWork?.cancel()
        let vehicle = settings.vehicle, hurry = isRiding
        factsWork = Task {
            var asked = Set(facts.keys)
            while let next = ([route] + choices.map(\.route)).compactMap({ $0 }).first(where: { !asked.contains($0.shape) }) {
                asked.insert(next.shape)
                let found = try? await Services.facts(next, vehicle: vehicle, hurry: hurry)
                guard !Task.isCancelled else { return }
                guard let found else { continue }
                facts[next.shape] = found
                if next == route { speeds = found.limits }
            }
        }
    }

    // MARK: Driving

    func resume() {
        guard let ride = resumable else { return }
        resumable = nil
        startWith = ride.options ?? settings.routeOptions
        findRoutes(ride.trip)
    }
    func forgetResume() {
        resumable = nil
        ResumeStore.clear()
    }

    func startDriving() {
        guard case .choosing(var trip) = stage, let choice else { return }
        if let start = trip.start {
            trip.start = nil
            guard let fix, Geo.distance(fix.coord, start.coord) < 100 else {
                // A preview from somewhere else: guide from where the rider really is.
                startWith = choice.question.options
                return findRoutes(trip)
            }
        }
        library.visited(trip.destination)
        Journal.add(.route, "Bắt đầu, \(Int(choice.route.length)) m, \(choice.style.title)")
        setOff(trip, choice, from: askedFrom)
        if let fix { drive(fix, trip) }
    }
    private func setOff(_ trip: Trip, _ choice: RouteChoice, from: Coord? = nil) {
        // No other routes are needed any more.
        work?.cancel()
        (loading, isLookingFurther) = (false, false)
        startWith = nil
        search = nil
        picked = nil
        choices = [choice]
        chosen = 0
        let route = choice.route
        leaveRoad()
        clock = RerouteClock()
        ledBack = 0
        // A shop has a name of its own, and its address stands below.
        door = HouseAddress(trip.destination.name) ?? HouseAddress(trip.destination.address)
        if door != nil { Task { _ = await readHouses() } }
        begin(route, from: from)
        stage = .driving(trip)
        roadChanged()
        savedAt = .distantPast
        rideStarted()
        startActivity(route.maneuvers[0].text)
        band.startRide(to: trip.destination.name, route)
        say(route.maneuvers[0].text, urgent: false)
    }

    /// The chosen route at 30 km/h, without moving: phone and Band do what they will do on the road.
    func tryRide() {
        guard case .choosing(let trip) = stage, let choice else { return }
        startTrial(Trip(to: trip.destination, stops: trip.stops), choice)
    }
    /// The same on a route through District 3 that comes with the app.
    func trySample() {
        guard !isRiding, let route = BandSample.route, let end = route.points.last else { return }
        cancelSearch()
        startTrial(Trip(to: SavedPlace(name: "Tuyến mẫu ở Quận 3", address: "", coord: end)), RouteChoice(route, .init(settings.routeOptions)))
    }
    private func startTrial(_ trip: Trip, _ choice: RouteChoice) {
        Journal.add(.route, "Chạy thử, \(Int(choice.route.length)) m")
        parked = fix
        isTrial = true
        trial = TrialRide(choice.route)
        setOff(trip, choice)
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
        startActivity()
        band.startRide(to: "Đi không có tuyến", nil)
        if let fix { roam(fix) }
    }
    /// The card on the lock screen. `first`: what it says before anything is known of the way.
    private func startActivity(_ first: String? = nil) {
        guard case .driving(let trip) = stage else { return activity.start("Đi không có tuyến", roadState, mayOpen: isOnScreen) }
        var state = activityState(progress)
        if let first { state.instruction = first }
        activity.start(trip.destination.name, state, mayOpen: isOnScreen)
    }
    /// Whether the ride that is just starting comes from a shake, and how long it has been standing.
    private var shakenDoubt: Double?, rest = RideRest(.distantFuture)
    private func rideStarted() {
        rest = RideRest(Date(), doubt: shakenDoubt ?? (errand == nil ? RideRest.patience : RideRest.doubt))
        (errand, shakenDoubt) = (nil, nil)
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
        let near = ahead.filter { $0.meters <= CameraWatch.sight }
        // A sign may stand before the camera, but the camera is the one to see.
        let next = near.first { $0.what.topic == .camera } ?? near.first
        return RideAttributes.ContentState(
            symbol: next?.what.symbol ?? "location.north.fill", distance: next.map { Say.short($0.meters) } ?? "",
            instruction: next?.what.title ?? street?.nonEmpty ?? "Đang đi", left: "", arrival: nil, limit: limit?.limit, done: 0, problem: problem)
    }

    // MARK: The road without a route

    /// What the rider wants to be told about: on a ride as the Settings have it, for the HUD as its own card has it.
    private var topics: Set<RoadTopic> {
        guard isRiding || hud == .off else { return settings.band.topics }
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
        camera = topics.contains(.camera) ? seen(nextCamera) : nil
        if let words = road.say(fix, topics) {
            Journal.add(.route, "Đọc: \(words)")
            say(words, urgent: false)
        }
        if topics.contains(.limit) { warnSpeed(fix) }
    }
    /// The camera of the last notice on the iPhone. The same one is news again on the way back.
    private var posted: (id: String, at: Date)?
    private func postCamera() {
        guard settings.phoneNotices, let camera, camera.meters > 40, posted.map({ $0.id != camera.camera.id || Date().timeIntervalSince($0.at) > 300 }) ?? true else { return }
        posted = (camera.camera.id, Date())
        PhoneNotices.post(camera.camera.camera.title, "Còn \(Say.short(camera.meters))" + (camera.limit.map { ", tối đa \($0) km/h" } ?? ""), id: "camera")
    }
    private var brakeWatch = BrakeWatch()
    private func brake() {
        guard topics.contains(.limit), let words = brakeWatch.update(camera, kph: kph, limit: limit?.limit, now: Date()) else { return }
        say(words, urgent: false)
    }
    /// Near enough to be shown.
    private func seen(_ camera: CameraAlert?) -> CameraAlert? { camera.flatMap { $0.meters <= CameraWatch.sight ? $0 : nil } }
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
    /// For the map, and for riding without a route. Reading them takes a moment.
    private func loadSigns() {
        guard roadSigns.all.isEmpty, !readsSigns else { return }
        readsSigns = true
        Task {
            defer { readsSigns = false }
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
        location.set(errand != nil || isAwake && state != .resting ? .ride : isAwake ? .rest : shakeTimer != nil ? .wait : .idle)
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

    // MARK: Two shakes of the Band

    /// So long after the last ride or the last look at the app the Band is let go. A phone that sleeps meanwhile has all day.
    private var shakeLasts: Double { location.isAlways && !location.staysAwake ? 43_200 : 1800 }
    /// While no ride is on, the phone has to be ready beforehand: iOS lets nobody begin with the GPS in the background, so it goes on
    /// with rough places, and the link to the Band is held. To be switched on while the app is on screen.
    private func awaitShake(_ plan: ShakePlan, _ isSetUp: Bool) {
        usedAt = Date()
        let deed = plan.waiting
        let call = !isSetUp || !plan.isOn ? nil : isTryingShake ? BandManager.ShakeCall(jolt: plan.force.jolt, hint: "Lắc thử hai cái", busy: "Đã nhận cú lắc")
            : deed == .nothing ? nil : BandManager.ShakeCall(jolt: plan.force.jolt, hint: deed.hint, busy: deed.busy)
        band.awaitShake(call)
        let on = call != nil
        guard on != (shakeTimer != nil) else { return }
        shakeTimer?.invalidate()
        shakeTimer = nil
        if on {
            let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tickShake() } }
            RunLoop.main.add(timer, forMode: .common)
            shakeTimer = timer
        }
        stillWaiting()
        followHud()
    }
    private func tickShake() {
        stillWaiting()
        if isOnScreen || isRiding || hudRuns { usedAt = Date() } else if -usedAt.timeIntervalSinceNow > shakeLasts {
            Journal.add(.band, "Thôi chờ lắc vòng, mở app để chờ tiếp")
            awaitShake(settings.shake, false)
        }
    }
    /// The page about shaking is open: a shake is only counted there.
    func tryShake(_ on: Bool) {
        guard on != isTryingShake else { return }
        isTryingShake = on
        if on { band.forgetFelt() }
        awaitShake(settings.shake, band.isSetUp)
    }
    private var shakeMoment: ShakePlan.Moment { isRiding ? .ride : hudRuns ? .hud : .waiting }
    /// What the page is told about shakes. Asked for whenever something is sent: what held while it waited is wrong for the HUD.
    private func feels(at moment: ShakePlan.Moment) -> Int {
        let plan = settings.shake
        guard plan.isOn, plan[moment] != .nothing || isTryingShake && moment == .hud else { return 0 }
        return shakeGate.isOpen ? plan.force.jolt : -1
    }
    private func shaken() {
        let moment = shakeMoment, deed = settings.shake[moment]
        // What was shaken while standing may arrive when the rider is off again.
        guard settings.shake.isOn, moment == .waiting || shakeGate.isOpen, !(isTryingShake && !isRiding) else { return }
        guard deed != .nothing else { return }
        Journal.add(.band, "\(moment.title), lắc: \(deed.title(at: moment))")
        let isStart = [.hud, .roam, .home, .work].contains(deed)
        guard !isStart || !locationDenied else { return band.tell("Chưa dùng được", "Cho GNavi dùng vị trí trên iPhone") }
        switch deed {
        case .nothing: break
        case .hud: if settings.hud { showHud() } else { settings.hud = true }
        case .roam: roamByShake(RideRest.doubt)
        case .home: head(for: .home)
        case .work: head(for: .work)
        case .hudOff: settings.hud = false
        case .recap: voice.say(recap, urgent: true)
        case .voice:
            isSpoken.toggle()
            if isSpoken { say("Đã bật giọng đọc", urgent: true) } else { voice.stop() }
            band.tell("Giọng đọc", isSpoken ? "Đã bật" : "Đã tắt")
        case .face:
            settings.band.map.toggle()
            // Its pictures take some seconds to get there.
            if settings.band.map { band.tell("Bản đồ", "Đang mở…") }
        }
    }
    private var recap: String {
        guard isDriving else { return Recap.words(street: street, limit: limit?.limit, ahead: ahead) }
        return progress.map { Recap.words($0) } ?? (note ?? .gps(nil)).title
    }

    /// On the way to home or work without anybody touching the phone. The places it had while waiting were rough, so it first
    /// waits for an exact one: a route from the next street would begin with a detour.
    private struct Errand { let spot: Library.Spot, isAsleep: Bool, since = Date(); var place = StartPlace(Date()) }
    private var errand: Errand?
    /// Seconds after which it gives up.
    private static let hopeless = 40.0
    private func head(for spot: Library.Spot) {
        guard errand == nil else { return }
        guard let place = library.place(spot) else {
            Journal.add(.route, "Lắc để đi: chưa đặt \(spot.title)")
            return band.tell("Chưa đặt \(spot.title)", "Mở GNavi trên iPhone, vào Cài đặt")
        }
        guard !isRough else {
            Journal.add(.route, "Lắc để đi: iPhone chỉ cho vị trí ước chừng")
            return band.tell("Cần vị trí chính xác", "Mở GNavi trên iPhone để bật")
        }
        let mine = Errand(spot: spot, isAsleep: !isOnScreen)
        errand = mine
        // The map comes up now. The way follows on it as soon as it is known.
        band.headOut(to: place.name)
        followHud()
        showErrand()
        runErrand()
        // A phone that lies still gets no places that could ask again.
        Task {
            while let errand, errand.since == mine.since, !errand.place.isAsked {
                guard Date().timeIntervalSince(mine.since) < Self.hopeless else {
                    if mine.isAsleep, !hasFix(since: mine.since) { location.sleptTooWell() }
                    return giveUp("Chưa có GPS, ra chỗ thoáng rồi lắc lại")
                }
                try? await Task.sleep(for: .seconds(0.5))
                runErrand()
            }
        }
    }
    private func hasFix(since: Date) -> Bool { fix.map { $0.time >= since } ?? false }
    /// What the Band shows until the way is there: the map around the rider.
    private func showErrand() {
        guard let errand else { return }
        if let fix, Date().timeIntervalSince(fix.time) < 120, fix.accuracy <= 150 { band.move(MapRider(coord: fix.coord, heading: heading, speed: fix.speed ?? 0)) }
        var face = BandFace()
        face.kph = Int(kph.rounded())
        face.note = errand.place.isAsked ? .asking : .gps(nil)
        band.show(face, camera: nil)
    }
    private func dropErrand() {
        guard errand != nil else { return }
        errand = nil
        band.endRide()
    }
    /// The map without a route, for a while. `doubt`: seconds until it closes when the rider stays where they are.
    private func roamByShake(_ doubt: Double) {
        errand = nil
        cancelSearch()
        waitingSince = nil
        stage = .browse
        shakenDoubt = doubt
        startRoaming()
        shakenDoubt = nil
    }
    private func runErrand() {
        guard let fix, let spot = errand?.spot, let place = library.place(spot), errand?.place.takes(fix, Date()) == true else { return }
        Journal.add(.route, String(format: "Lắc để đi: có vị trí ±%.0f m sau %.1f s", fix.accuracy, Date().timeIntervalSince(errand?.since ?? Date())))
        guard Geo.distance(fix.coord, place.coord) >= 100 else {
            // Nothing to be guided to, but whoever has shaken wants to see the map.
            Journal.add(.route, "Lắc để đi: đang ở \(spot.title), chỉ mở bản đồ")
            roamByShake(RideRest.glance)
            return band.tell("Đang ở \(spot.title)", "Không cần chỉ đường")
        }
        showErrand()
        cancelSearch()
        waitingSince = nil
        startWith = settings.routeOptions
        findRoutes(Trip(to: place))
    }
    /// `why`: for the Band; the phone may be deep in a pocket.
    private func giveUp(_ why: String) {
        guard let errand else { return }
        Journal.add(.route, "Lắc để đi: \(why)")
        // The place is known, only the way is not: the map is worth more than a card that goes away.
        if errand.place.isAsked { roamByShake(RideRest.doubt) } else {
            self.errand = nil
            stage = .browse
            band.endRide()
        }
        band.tell("Chưa tìm được đường", why)
        followHud()
    }
    /// Mi Fitness is to have the Band, until the app is opened again.
    func letGoOfBand() {
        // Otherwise it would have the Band back at once.
        settings.hud = false
        awaitShake(settings.shake, false)
        band.letGo()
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
        // Whatever part of the map the rider was looking at: now it is about the new road.
        following = true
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
    /// Asks for places at any time, once, and only when it is of use.
    private func askForSleep() {
        if shakeTimer != nil, UIApplication.shared.applicationState == .active, location.mayAskAlways { location.askAlways() }
    }
    /// Lets the phone sleep while it waits for a shake. iOS asks only once.
    func askAlways() { if location.mayAskAlways { location.askAlways() } else { PhoneSettings.open() } }
    func stopDriving() {
        Journal.add(.route, "Người dùng dừng chuyến")
        activity.stop()
        band.endRide()
        finish()
    }
    /// The bike stands: the GPS rests with it, as long as nobody looks at the phone. A rough place elsewhere wakes it.
    private func restGPS() {
        guard isRiding, !isTrial else { return }
        let rests = !isOnScreen && rest.isStill(Date())
        guard rests != (location.mode == .rest) else { return }
        Journal.add(.gps, rests ? "Xe đứng yên, GPS nghỉ" : "GPS chạy lại")
        location.set(rests ? .rest : .ride)
    }
    /// A ride that nobody has ended must not keep the GPS going all night. One that has been under way is offered again.
    private func endForgotten() -> Bool {
        guard isRiding, !isTrial, rest.isOver(Date()) else { return false }
        Journal.add(.route, rest.hasMoved ? "Tự dừng chuyến, xe đứng yên 1 giờ" : "Tự dừng chuyến, xe chưa chạy")
        var left: RideResume?
        if rest.hasMoved, case .driving(let trip) = stage {
            left = RideResume(trip: trip.rest(after: guide?.stopsPassed ?? 0), options: choice?.question.options, savedAt: Date())
        }
        activity.stop()
        band.endRide()
        finish()
        if let left {
            ResumeStore.save(left)
            resumable = left
        } else { message = "GNavi đã tự dừng vì xe đứng yên lâu." }
        return true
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
        closeOffers()
        voice.stop()
        leaveRoad()
        guide = nil
        rider = nil
        forgetRoutes()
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
        posted = nil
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
        shakeGate.update(fix.speed)
        if isRiding { rest.update(fix) }
        if endForgotten() { return }
        restGPS()
        // A rough place says nothing new about a bike that stands.
        if isRiding, location.mode == .rest { return }
        switch stage {
        case .driving(let trip): drive(fix, trip)
        case .roaming: roam(fix)
        default:
            if case .choosing(let trip) = stage, loading, work == nil { findRoutes(trip) }
            runErrand()
            guard !isRiding else { return }
            showErrand()
            hudClock.update(fix)
            followHud()
            if shakeTimer != nil, trail.isCarried(to: fix) || fix.accuracy <= 50 && (fix.speed ?? 0) >= 3 || isElsewhere(fix) {
                usedAt = Date()
                band.moved()
            }
            if hudRuns {
                follow(fix)
                band.showHud(bandFace)
                activity.update(roadState)
            // While waiting for a shake places also come with the screen off. Nobody has asked for warnings then.
            } else if isOnScreen, hud == .off || hud == .asleep { cruise(fix) }
        }
    }
    /// The phone wakes up for a rough place far from the last one: it is on the way.
    private func isElsewhere(_ fix: Fix) -> Bool {
        guard let last = lastSpot else { lastSpot = fix; return false }
        guard Geo.distance(last.coord, fix.coord) > max(500, last.accuracy + fix.accuracy) else { return false }
        lastSpot = fix
        return true
    }
    private func lostSignal() {
        guard isRiding || hudRuns, !endForgotten() else { return }
        problem = "Mất tín hiệu GPS"
        if isDriving, !memory.away(Date(), isVague: true) { lose(.gps(nil)) }
        logNote()
        activity.update(isDriving ? activityState(progress) : roadState)
        if hudRuns { band.showHud(bandFace) } else { band.show(bandFace, camera: nil) }
    }

    /// Neither a route nor the HUD: still warn about cameras ahead while the app is open.
    private func cruise(_ fix: Fix) {
        guard settings.cameraWarning else { camera = nil; return }
        camera = seen(CameraWatch.next(fix, cameras: cameras))
        guard let hit = cameraWatch.ahead(fix, cameras: cameras), hit.announce else { return }
        announce(hit.0)
        band.tell(hit.0)
    }

    private func drive(_ fix: Fix, _ trip: Trip) {
        guard var guide else { return }
        if let offers, offers.until < Date() { closeOffers() }
        let (state, prompt) = guide.update(fix)
        self.guide = guide
        if !isTrial, Date().timeIntervalSince(savedAt) >= RideResume.interval {
            savedAt = Date()
            ResumeStore.save(RideResume(trip: trip.rest(after: guide.stopsPassed), options: choice?.question.options, savedAt: savedAt))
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
            closeOffers()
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
            keepOffers(p, speed: fix.speed ?? 0)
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
    /// Made by scripts/data/build_numbers.sh. Without it the app has no house numbers of its own, and everything else goes on.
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
        guard settings.cameraWarning else { camera = nil; return }
        camera = seen(cameraWatch.next(along: p.along))
        if let hit = cameraWatch.ahead(along: p.along, speed: fix.speed ?? 0), hit.announce { announce(hit.0) }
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
    /// Another route on this ride is asked for as the one that is being followed was: whoever has taken the ferry goes on to it.
    private func wish(at place: Coord) -> RouteChoices.Question {
        let wish = choice?.question ?? .init(settings.routeOptions)
        // Whoever rides where they did not want to go has changed their mind.
        return wish.closed.contains { Geo.distance($0, place) < 150 } ? .init(wish.options) : wish
    }
    /// `leaving`: where the rider has left the route; nil when they have changed the trip, or set off from another place.
    private func replaceRoute(_ rest: Trip, from fix: Fix, leaving: Leaving? = nil) {
        work?.cancel()
        closeOffers()
        let points = rest.points(from: fix.coord), heading = (fix.speed ?? 0) > 2 ? fix.course : nil, vehicle = settings.vehicle
        func ask(_ wish: RouteChoices.Question) async throws -> Services.Found {
            if let leaving {
                return try await Services.onward(points, heading: heading, vehicle: vehicle, options: wish.options, closed: wish.closed, leaving: leaving)
            }
            return try await Services.routes(points, heading: heading, vehicle: vehicle, options: wish.options, alternates: 0, closed: wish.closed, hurry: true)
        }
        work = Task {
            defer { if !Task.isCancelled { rerouting = false; changingTrip = false } }
            do {
                var wish = wish(at: fix.coord), found: Services.Found
                do { found = try await ask(wish) } catch ServiceError.noRoute where wish.isDetour {
                    wish = .init(wish.options)
                    found = try await ask(wish)
                }
                guard !Task.isCancelled, isDriving, let route = found.routes.first else { return }
                let turnsBack = leaving.map { Onward.returns(route, to: $0) } ?? false
                ledBack = turnsBack ? (leaving?.times ?? 0) + 1 : 0
                if isTrial { trial = TrialRide(route) }
                take(RouteChoice(route, wish, isOwn: found.own, isDoubtful: found.doubtful), rest, from: points[0])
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

    /// The ride goes on along another route. `from`: the place it was asked for.
    private func take(_ choice: RouteChoice, _ trip: Trip, from: Coord) {
        choices = [choice]
        chosen = 0
        stage = .driving(trip)
        begin(choice.route, isNew: true, from: from)
        changingTrip = false
        band.newRoute(choice.route)
        roadChanged()
    }

    // MARK: Changing the route on the way

    /// Other roads from a little further on, so that there is time to choose before the first of them turns off.
    func lookForOffers() {
        guard case .driving(let trip) = stage, let guide, let route else { return }
        offerWork?.cancel()
        func say(_ note: String) { offers = Offers(fork: 0, isComplete: true, note: note, until: Date(timeIntervalSinceNow: 6)) }
        guard let p = progress, !rerouting else { return say("Chưa rõ xe đang ở đâu trên tuyến. Thử lại sau ít giây.") }
        let stop = route.stops.dropFirst(guide.stopsPassed).first ?? route.length, fork = p.along + max(150, (fix?.speed ?? 0) * 12)
        guard stop - fork > 300 else { return say("Sắp tới nơi, không còn đường khác để đổi.") }
        offers = Offers(fork: fork, until: Date(timeIntervalSinceNow: 30))
        Journal.add(.route, "Tìm đường khác, còn \(Int(p.left)) m")
        let (start, i) = route.position(at: fork), heading = Geo.bearing(route.points[i], route.points[i + 1]), vehicle = settings.vehicle
        let points = trip.rest(after: guide.stopsPassed).points(from: start), options = wish(at: p.coord).options
        offerWork = Task {
            var all = RouteChoices(points, options, instead: route, from: fork), isAnswered = false
            while let question = all.next(options.style) {
                let found = try? await Services.within(8) {
                    try await Services.routes(points, heading: heading, vehicle: vehicle, options: question.options, alternates: 2, closed: question.closed, ownFirst: true)
                }
                guard !Task.isCancelled, let known = offers else { return }
                if found != nil { isAnswered = true }
                all.add(found?.routes ?? [], for: question, isOwn: found?.own ?? false, isDoubtful: found?.doubtful ?? false)
                let list = all.list(options.style, keeping: known.list.map(\.choice.route)).map { choice in
                    known.list.first { $0.choice.route == choice.route }.map { Offers.Offer(choice: choice, parting: $0.parting) }
                        ?? Offers.Offer(choice: choice, parting: route.parting(from: fork, with: choice.route))
                }
                if list.count > known.list.count { offers?.until = Date(timeIntervalSinceNow: Self.offerTime) }
                offers?.list = list
                // The map shows them all, unless the rider has already turned to something else.
                if known.list.isEmpty, !list.isEmpty { following = false }
                if let p = progress { keepOffers(p, speed: fix?.speed ?? 0) }
            }
            Journal.add(.route, "Có \(offers?.list.count ?? 0) đường khác")
            offers?.isComplete = true
            if offers?.list.isEmpty == true {
                offers?.note = isAnswered ? "Không có đường nào khác đáng đi." : "Không hỏi được máy chủ. Thử lại sau ít giây."
                offers?.until = Date(timeIntervalSinceNow: 6)
            }
        }
    }
    private static let offerTime = 20.0
    /// The rider is still looking at them.
    func touchOffers() { offers?.until = Date(timeIntervalSinceNow: Self.offerTime) }
    func closeOffers() {
        guard offers != nil else { return }
        offerWork?.cancel()
        offers = nil
        following = true
    }
    /// Those whose turn is too near by now go.
    private func keepOffers(_ p: RideProgress, speed: Double) {
        guard let known = offers else { return }
        let left = known.list.filter { $0.parting - p.along > max(speed * 3, 20) }
        if left.isEmpty, !known.list.isEmpty { return closeOffers() }
        if left.count < known.list.count { offers?.list = left }
    }
    func take(_ offer: Offers.Offer) {
        guard case .driving(let trip) = stage, let guide, let route, let offers, let p = progress else { return }
        // Behind the fork both are one road until the new one turns off, and the guide finds the rider on it.
        let next = offer.choice.route, isAhead = p.along < offers.fork
        let new = isAhead ? route.branch(from: p.along, at: offers.fork, to: next) : next
        Journal.add(.route, "Đổi tuyến: \(offer.choice.question.isDetour ? "tránh đoạn trước mặt" : offer.choice.style.title), \(Int(new.length)) m, "
            + "chênh \(Int(next.seconds - route.secondsLeft(from: offers.fork))) giây")
        closeOffers()
        if isTrial { trial = TrialRide(new, from: isAhead ? 0 : p.along - offers.fork) }
        ledBack = 0
        let rest = trip.rest(after: guide.stopsPassed)
        take(offer.choice.on(new), rest, from: new.points[0])
        if let fix { drive(fix, rest) }
    }

    private func activityState(_ p: RideProgress?) -> RideAttributes.ContentState {
        let length = route?.length ?? 0
        return RideAttributes.ContentState(
            symbol: p?.next.turn.symbol ?? "location.north.fill", distance: p.map { Say.short($0.toNext) } ?? note?.distance ?? "",
            instruction: p?.next.text ?? note?.title ?? RideNote.gps(nil).title, left: Say.short(p?.left ?? remaining?.meters ?? length),
            arrival: (p?.secondsLeft ?? remaining?.seconds ?? route?.seconds).map { Date(timeIntervalSinceNow: $0) }.map(Self.minute),
            limit: limit?.limit, done: p.map { min(max($0.along / max(length, 1), 0), 1) } ?? 0, problem: problem,
            camera: camera.map { "\($0.camera.camera.title) · \(Say.short($0.meters))" })
    }
    /// Whole minutes, or the arrival time would change with every fix.
    private static func minute(_ date: Date) -> Date { Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded() * 60) }
}
