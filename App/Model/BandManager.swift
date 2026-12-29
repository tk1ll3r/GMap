import BandLink
import BandMap
import Foundation
import NavCore

/// What the rider had chosen for do-not-disturb on a Band that GMap keeps quiet. In a file, so that it survives the app.
private enum QuietStore {
    private static let key = "quietKept"
    private static var all: [String: Data] { UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:] }
    static var isEmpty: Bool { all.isEmpty }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
    static func setting(of band: UUID) -> Bytes? { all[band.uuidString].map(Bytes.init) }
    static func keep(_ setting: Bytes?, of band: UUID) {
        var all = all
        all[band.uuidString] = setting.map { Data($0) }
        UserDefaults.standard.set(all, forKey: key)
    }
}

/// The Band as the rest of the app sees it. Everything runs on the main queue.
///
/// The link is held only while something needs it: Mi Fitness wants the same Band.
final class BandManager: ObservableObject {
    enum State: Equatable { case off, searching, connecting, ready, failed(Trouble) }
    enum Trouble: Equatable {
        case noKey, keyRejected, noAnswer
        case radio(BandRadio.Trouble)

        var text: String {
            switch self {
            case .noKey: return "Chưa có khoá ghép đôi"
            case .keyRejected: return "Khoá không khớp với vòng này. Mở Mi Fitness cho đồng bộ xong rồi chọn lại thư mục."
            case .noAnswer: return "Vòng không trả lời. Vuốt đóng hẳn Mi Fitness rồi thử lại."
            case .radio(.bluetoothOff): return "Bluetooth đang tắt"
            case .radio(.bluetoothDenied): return "Hãy cho phép GMap dùng Bluetooth trong Cài đặt"
            case .radio(.notFound): return "Không thấy vòng. Đưa vòng lại gần iPhone rồi thử lại."
            case .radio(.unsupported): return "Vòng này dùng giao thức khác, GMap chưa hỗ trợ"
            case .radio(.busy): return "Vòng đang bận với ứng dụng khác. Vuốt đóng hẳn Mi Fitness rồi thử lại."
            case .radio(.lost): return "Mất kết nối với vòng"
            }
        }
        fileprivate var passes: Bool { [.noAnswer, .radio(.notFound), .radio(.busy), .radio(.lost)].contains(self) }
    }
    /// shake: nothing goes on, but the rider may shake the Band. quiet: the Band has its do-not-disturb to get back.
    enum Need: Hashable { case ride, screen, install, shake, quiet }
    /// What the rider should know while on the way. crowded: another app takes the Band again and again.
    enum RideTrouble { case away, crowded }

    static let package = "vn.duongdi.app"
    /// The version inside DuongDi.rpk; scripts/watch.sh checks that both say the same.
    static let watchVersion = 15

    /// What the Band has told about itself. Kept, so that its page is not empty while it is away.
    struct Facts: Codable, Equatable {
        struct App: Codable, Equatable, Identifiable {
            var package: String, name: String, version: Int
            var id: String { package }
        }
        /// As Mi Fitness calls it, or its model.
        var name: String?
        var firmware: String?
        /// Bytes.
        var used: Int?, total: Int?
        var apps: [App]?
        /// Our page has answered on this Band before.
        var greeted: Bool?
        /// It tells how its do-not-disturb stands. A Band 10 with firmware 3.2.8 never answered.
        var tellsQuiet: Bool?
    }

    @Published private(set) var state = State.off
    /// Percent, as long as the Band is there.
    @Published private(set) var battery: Int?
    @Published private(set) var isCharging = false
    @Published private(set) var facts = Facts.load() { didSet { if facts != oldValue { facts.save() } } }
    /// The watches Mi Fitness knows, and the one this app talks to.
    @Published private(set) var watches: [PairedWatch] = []
    @Published private(set) var chosen = PairingStore.chosen
    @Published private(set) var installing: Double?
    /// Why the last installation did not work.
    @Published private(set) var installTrouble: String?
    /// The app that is being deleted from the Band.
    @Published private(set) var removing: String?
    @Published var notice: String?
    @Published private(set) var isSetUp = PairingStore.hasKey
    /// Whether our page on the Band answers. Asked at the end of the set-up.
    enum Check { case never, asking, works, silent }
    @Published private(set) var check = Check.never

    /// Version of our app on the Band; nil when it is not installed.
    var installedVersion: Int? { facts.apps?.first { $0.package == Self.package }?.version }
    var name: String { facts.name ?? "Xiaomi Smart Band" }

    /// The rider pressed stop on the Band.
    var onStop: () -> Void = {}
    /// The rider has shaken the Band while our page was listening.
    var onShake: () -> Void = {}
    /// Something is going on with the Band that has to come to an end before the phone may sleep.
    var keepAwake: (Bool) -> Void = { _ in }
    /// What the page says while it waits for a shake, and once it has felt one. `jolt`: how strong it has to be, in tenths of a g.
    struct ShakeCall: Equatable { var jolt: Int, hint: String, busy: String }
    private var call: ShakeCall?
    /// Words for a page that was not there.
    private var untold: (words: [String: WireValue], at: Date)?
    /// The last shake with a number of its own: a page that gets no answer says it again.
    private var lastShake: (number: Int, at: Date)?
    /// How strong a jolt has to be under the HUD, or else on a ride: 0 when no shake is of use there, below 0 when only not now.
    var feels: (_ isHud: Bool) -> Int = { _ in 0 }
    /// The last shakes since the app was started, and the strongest jolt the page has told of, in g.
    struct Felt: Equatable { var shakes = 0, last = 0.0, most = 0.0 }
    @Published private(set) var felt = Felt()
    func forgetFelt() { felt = Felt() }

    private let radio = BandRadio()
    private let mapper = BandMapper()
    var turnsPictures: Bool { get { mapper.isTurned } set { mapper.isTurned = newValue } }
    let latencyTrace = LatencyTrace()
    private var session: BandSession? { didSet { wire.session = session } }
    private var keys: [Bytes] = []
    private var needs: Set<Need> = []
    private var idleSince: Date?
    private var timer: Timer?, timerPace = 0.0
    private var retry: DispatchWorkItem?
    private var tries = 0
    private var attempt = 0
    /// When the last login was through.
    private var readyAt = Date.distantPast
    /// Seconds until the next try, one after the other.
    private static let pauses = [0.5, 2, 5, 10, 20]
    /// The same while only waiting for a shake.
    private static let patience = 60.0
    /// When the link to the Band last broke. Other apps have lost it too, and log in again at the same moment.
    private var brokenAt = Date.distantPast
    /// A key has opened this Band since the app was started.
    private var hasWorked = false
    /// Seconds for another app with the Band while only a shake is waited for.
    private static let courtesy = [3.0, 5, 10, 20, 60, 300]
    /// When it has come during the last ten minutes, and when we log in again after it.
    private var visits: [Date] = [], reclaimAt: Date?
    /// iOS gives an app about half a minute before it sleeps. Whatever takes longer has to wait until the Band wakes the phone.
    private static let grace = 20.0
    /// When another app took the link during the last two minutes.
    private var takenAt: [Date] = []
    private var installStarted = Date()
    /// The Band has listed its apps on this link. Before that none of them can be opened.
    @Published private(set) var isListed = false
    private var checkSince = Date.distantPast

    /// The page was on the glass when the link went away, and nobody has greeted it since.
    private var pageWasOpen = false
    /// Since when the page is there without having been told about the ride; nil once it has been.
    private var greetingSince: Date?
    private var begunAt = Date.distantPast
    /// When the rider's choices were sent, until the page confirms them.
    private var settling: (since: Date, tries: Int)?
    /// The last word of a ride, while the Band is out of reach.
    private var farewell: (kind: RideWire.Kind, payload: [String: WireValue], until: Date)?
    /// When the link was last made anew because the page stayed away, and how often in a row.
    private var renewedAt = Date.distantPast, renewals = 0
    /// Seconds between two of these. Soon at first, but without the page turns still arrive as notifications, and those need the link.
    private static let renewalPauses = [0.0, 10, 20, 60]
    @Published private(set) var rideTrouble: RideTrouble?
    /// When the page last was where it should be during this ride; nil until it has been.
    private var fineAt: Date?
    private var watchedAt = Date.distantPast

    /// What the rider has chosen; takes effect at once, also during a ride.
    var look = BandLook() { didSet { if look != oldValue { lookChanged(oldValue) } } }
    private var turnBuzz = TurnBuzz()
    private var speedWatch = SpeedWatch()
    private var aheadBuzz = AheadBuzz()
    private var light = BandLight()
    private var isDark = false
    /// The page was opened to light the glass, and has not answered yet.
    private var wakeAsked: Date?
    /// This Band stays dark when asked: until the end of the ride its glass is only dimmed.
    private var cannotWake = false
    private var lookInUse: BandLook {
        var look = look
        if cannotWake, look.saving == .rest { look.saving = .dim }
        return look
    }

    /// The rider wants no notifications of other apps while our page is on the glass.
    var hushes = false { didSet { if hushes != oldValue { keepQuiet(Date()) } } }
    private var quiet = BandQuiet()
    /// The Band that `quiet` is about.
    private var quietBand: UUID?
    /// How far it has come with that, and whether a Band still waits for its own setting although no ride is on.
    @Published private(set) var quietState = BandQuiet.State.idle
    @Published private(set) var owesQuiet = false
    private var quietUntil = Date.distantPast
    /// When the page was last on the glass during this ride.
    private var glassAt = Date.distantPast

    /// The page that waits for a shake, and when the rider was last seen on the way.
    private var standby = BandStandby()
    private var movedAt = Date.distantPast

    private var destination: String?
    private var riding: Bool { destination != nil }
    /// The ride is only the HUD, which makes way for everything else.
    private var isHud = false
    /// The ride has begun with the map alone; its route is still being looked for.
    private var isHeading = false
    /// The page on the Band answers and shows the HUD.
    @Published private(set) var showsHud = false
    /// The last word of a ride stays on the glass for a while: only then the HUD may come.
    private var hudAfter = Date.distantPast
    /// Tells the page a ride that goes on from a new one.
    private var rideID = ""
    /// The page's map, as it last said.
    private var pageMap = RideWire.Receipt()
    private var pageVersion = 0
    /// When the page last said hello. While it waits it does so every other second.
    private var greetedAt = Date.distantPast
    private var page = BandPage()
    private var pageTickedAt = Date.distantPast
    private let wire = RideLink(package: BandManager.package)
    private var face = BandFace()
    /// The page has begun with nothing to show yet, and says that it waits for the GPS: the first words must not queue behind that.
    private var isBlank = false

    private var knownID: UUID? {
        get { UserDefaults.standard.string(forKey: "bandID").flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "bandID") }
    }
    var packageURL: URL? { Bundle.main.url(forResource: "DuongDi", withExtension: "rpk") }
    var needsInstall: Bool { packageURL != nil && (installedVersion ?? 0) < Self.watchVersion }
    var isActive: Bool { state == .searching || state == .connecting || state == .ready }
    var linkStats: LinkStats { session?.linkStats ?? LinkStats() }

    init() {
        radio.onEvent = { [weak self] in self?.handle($0) }
        mapper.hasRoom = { [weak self] in self?.session?.hasRoom ?? false }
        mapper.send = { [weak self] payload, urgent in self?.wire.map(payload, urgent: urgent) }
        mapper.onFace = { [weak self] in self?.sendFace(Date(), atOnce: true) }
        #if targetEnvironment(simulator)
        pretend(UserDefaults.standard.integer(forKey: "sampleBand"))
        #endif
    }
    #if targetEnvironment(simulator)
    /// A simulator has no Bluetooth. Launched with -sampleBand 6 it shows a made-up Band with version 6 of our app, for pictures.
    private func pretend(_ version: Int) {
        guard version > 0 else { return }
        let key = String(repeating: "0f", count: 16)
        let record = #"[{"name":"Xiaomi Smart Band 10","mac":"00:00:00:00:1A:2B","encryptKey":"\#(key)"},{"name":"Xiaomi Watch S4","mac":"00:00:00:00:3C:4D","encryptKey":"\#(key)"}]"#
        watches = PairedWatch.list(in: Data(record.utf8))
        chosen = watches.first?.id
        facts = Facts(name: watches.first?.title, firmware: "3.2.8", used: 20 << 20, total: 127 << 20,
                      apps: [.init(package: Self.package, name: "GMap", version: version), .init(package: "com.example.notes", name: "Ghi chú", version: 12)])
        battery = 78
        isSetUp = true
        isListed = true
        state = .ready
    }
    #endif

    // MARK: Set-up

    /// The Mi Fitness folder the user picked. Reads files, so it answers later.
    func link(_ folder: URL, done: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let found = PairingStore.link(folder), watches = found ? PairingStore.watches() : []
            DispatchQueue.main.async { [weak self] in
                if found { self?.watches = watches }
                self?.setUpChanged()
                done(found)
            }
        }
    }
    /// Asks Mi Fitness's folder which watches there are.
    func findWatches() {
        guard isSetUp else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let watches = PairingStore.watches()
            DispatchQueue.main.async { [weak self] in if !watches.isEmpty { self?.watches = watches; self?.nameWatch() } }
        }
    }
    /// The one in use: chosen, or the only one there is.
    var watch: PairedWatch? { watches.first { $0.id == chosen } ?? (watches.count == 1 ? watches[0] : nil) }
    private func nameWatch() { if let watch { facts.name = watch.title } }
    func choose(_ watch: PairedWatch) {
        guard watch.id != self.watch?.id, !riding || isHud else { return }
        endHud()
        PairingStore.chosen = watch.id
        chosen = watch.id
        facts = Facts()
        nameWatch()
        setUpChanged()
    }
    func save(key text: String) -> Bool {
        guard PairingStore.save(text: text) else { return false }
        setUpChanged()
        return true
    }
    func forget() {
        endHud()
        disconnect()
        needs.remove(.quiet)
        (quiet, quietBand, owesQuiet) = (BandQuiet(), nil, false)
        QuietStore.clear()
        PairingStore.forget()
        knownID = nil
        isSetUp = false
        watches = []
        chosen = nil
        facts = Facts()
        check = .never
    }
    private func setUpChanged() {
        isSetUp = PairingStore.hasKey
        nameWatch()
        knownID = nil
        hasWorked = false
        pageWasOpen = false
        tries = 0
        if !needs.isEmpty { connect() }
    }

    // MARK: Holding the link

    func hold(_ need: Need) {
        needs.insert(need)
        idleSince = nil
        guard isSetUp else { return }
        startTimer()
        if !isActive { tries = 0; connect() }
    }
    func release(_ need: Need) {
        needs.remove(need)
        if needs.isEmpty { idleSince = Date() }
    }
    /// What two shakes of the Band are to do while no ride is on, nil for nothing. The page only feels them while it is open,
    /// and can only say so while this link is held.
    func awaitShake(_ call: ShakeCall?) {
        let isNew = call != self.call
        self.call = call
        if call != nil { hold(.shake) } else if needs.contains(.shake) { release(.shake) }
        if isNew, page.isOpen, !riding { greet() }
        if call != nil { standby.renew() }
    }
    /// The phone is on the way somewhere, though nothing is being shown of it.
    func moved() { movedAt = Date() }
    /// Only an open page feels a shake, so it is opened without the rider and waits there like a watch face.
    private func standBy(_ now: Date) {
        // Pages before version 9 have no sense for it.
        let isAble = isListed && (installedVersion ?? 0) >= 9 && session?.isHeld == false
        let isFree = !riding && !page.isActive && installing == nil && removing == nil && trial.isEmpty && check != .asking && now >= hudAfter
        guard standby.update(now, wanted: needs.contains(.shake) && isAble && isFree, isOpen: page.isOpen, isMoving: now.timeIntervalSince(movedAt) < 90) else { return }
        Journal.add(.band, "Mở sẵn app trên vòng để chờ lắc")
        session?.open(Self.package)
    }
    private func greet() {
        var words: [String: WireValue] = ["idle": .int(riding ? 0 : 1), "shake": .int(call?.jolt ?? 0), "hint": .text(call?.hint ?? ""), "busy": .text(call?.busy ?? "")]
        // The last shake that has arrived: the page says a later one again.
        if let lastShake { words["k"] = .int(lastShake.number) }
        send(.helloAck, words)
        if let untold, !riding, -untold.at.timeIntervalSinceNow < 10 { send(.alert, untold.words) }
        untold = nil
    }
    private func shaken(_ jolt: Int, _ number: Int?) {
        if let number {
            let last = lastShake
            lastShake = (number, Date())
            if let last, last.number == number, -last.at.timeIntervalSinceNow < 30 {
                Journal.add(.band, "Vòng nhắc lại cú lắc")
                // Something is on its way already, or the page would have to hear a word.
                return riding ? { wire.forget(); sendFace(Date(), atOnce: true) }() : greet()
            }
        }
        felt.shakes += 1
        felt.last = Double(jolt) / 10
        felt.most = max(felt.most, felt.last)
        Journal.add(.band, "Lắc vòng" + (jolt > 0 ? ", \(felt.last) g" : ""))
        onShake()
    }
    /// A few words over whatever the page shows. When it is hidden behind the dark glass it has to come up first.
    func tell(_ title: String, _ text: String) {
        let words: [String: WireValue] = ["title": .text(title), "text": .text(text), "calm": 1]
        if page.isOpen, !riding || begunAt != .distantPast { return send(.alert, words) }
        // The page of the ride is on its way up.
        if riding { return untold = (words, Date()) }
        guard state == .ready, isListed, installedVersion != nil, session?.isHeld == false else { return }
        untold = (words, Date())
        session?.open(Self.package)
    }

    /// The user wants Mi Fitness to have the Band.
    func letGo() {
        release(.screen)
        // The last word of a ride has a second to get there.
        if !riding { needs.remove(.ride) }
        if needs.isEmpty { disconnect() }
    }
    func retryNow() {
        tries = 0
        connect()
    }

    /// Seconds between two looks at everything. Pictures and logins need it quick; while only a shake is waited for, for half an hour
    /// with the phone in the pocket, each look costs battery.
    private var pace: Double {
        guard needs.isSubset(of: [.shake, .quiet]), !riding, installing == nil, removing == nil, trial.isEmpty, check != .asking else { return 0.25 }
        switch state {
        case .ready: return session?.isHeld == false ? 1 : 0.25
        case .failed: return 1
        case .off, .searching, .connecting: return 0.25
        }
    }
    private func startTimer() {
        let pace = pace
        guard timer == nil || timerPace != pace else { return }
        timer?.invalidate()
        timerPace = pace
        let timer = Timer(timeInterval: pace, repeats: true) { [weak self] _ in self?.tick() }
        // Also while a finger scrolls a list.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    /// Out of the phone's sleep only the Band wakes it, and for some seconds: a login, or a page that is just opening, needs a few more.
    private var isBusy: Bool {
        guard !riding, needs.contains(.shake) else { return false }
        switch state {
        case .off: return false
        case .failed: return retry != nil
        case .searching: return false
        // Asked for and not there yet: that may take hours.
        case .connecting: return session != nil
        case .ready:
            if let reclaimAt { return reclaimAt.timeIntervalSinceNow <= Self.grace }
            return !isListed || session?.isHeld != false || standby.isOpening
        }
    }
    private func tick() {
        let now = Date()
        defer { keepAwake(isBusy) }
        // Nobody waits longer than they have to once there is something to show.
        if let at = reclaimAt, now >= at || riding || installing != nil || needs.contains(.screen) {
            reclaimAt = nil
            session?.reclaim()
        }
        session?.tick()
        if state == .ready {
            if tries > 0, now.timeIntervalSince(readyAt) > 60 { tries = 0 }
            if now.timeIntervalSince(pageTickedAt) >= 1 {
                pageTickedAt = now
                if session?.isHeld == false { perform(page.tick(now)) }
                if !page.isOpen { mapper.closed() }
                keepQuiet(now)
                standBy(now)
                if riding, page.isOpen, begunAt == .distantPast, greetingSince == nil { greetingSince = now }
                // Its first word can get lost while the link to the page is still opening.
                if riding, page.isOpen, session?.isHeld == false, let since = greetingSince, now.timeIntervalSince(since) >= 3 {
                    Journal.add(.band, "App trên vòng mở nhưng chưa chào, vẫn bắt đầu")
                    beginOnPage()
                }
                if let sent = settling, now.timeIntervalSince(sent.since) >= 4 { settle(tries: sent.tries + 1) }
                if check == .asking, now.timeIntervalSince(checkSince) > 45 { checked(.silent) }
                let isUp = isHud && page.isOpen && begunAt != .distantPast
                if showsHud != isUp { showsHud = isUp }
                sendFace(now)
                renewPage(now)
                // A Band can confirm everything and answer nothing. When that happens it is soon after a login, and the next turn is too late to find out.
                if riding, let session, now.timeIntervalSince(session.heardAt) >= (now.timeIntervalSince(readyAt) < 60 ? 4 : 20) { session.check() }
            }
            mapper.pump()
        }
        if now.timeIntervalSince(watchedAt) >= 1 { watchedAt = now; watchOver(now) }
        if needs.contains(.quiet), quiet.kept == nil && state == .ready || now > quietUntil { release(.quiet) }
        // A short wait: leaving one screen for the next must not drop the link.
        if let idleSince, now.timeIntervalSince(idleSince) > 4 { return disconnect() }
        if timer != nil { startTimer() }
    }

    private func watchOver(_ now: Date) {
        takenAt.removeAll { now.timeIntervalSince($0) > 120 }
        // One that the rider has closed is where it should be, once it has been there.
        if state == .ready, session?.isHeld == false, page.isOpen || fineAt != nil && !page.isWanted { fineAt = now }
        if renewals > 0, page.isOpen, now.timeIntervalSince(renewedAt) > 60 { renewals = 0 }
        let isAway = fineAt.map { now.timeIntervalSince($0) > 10 } ?? false
        let next: RideTrouble? = !riding || isHud ? nil : takenAt.count >= 3 ? .crowded : isAway ? .away : nil
        guard next != rideTrouble else { return }
        rideTrouble = next
        Journal.add(.band, next.map { $0 == .crowded ? "Báo người đi: app khác giành vòng" : "Báo người đi: vòng mất nối" } ?? "Vòng ổn lại")
    }

    private func connect() {
        retry?.cancel()
        retry = nil
        dropSession()
        radio.close()
        guard isSetUp else { return state = .failed(.noKey) }
        state = .searching
        startTimer()
        attempt += 1
        let mine = attempt
        DispatchQueue.global(qos: .userInitiated).async {
            let keys = PairingStore.keys()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.attempt == mine, self.state == .searching else { return }
                guard !keys.isEmpty else { return self.failed(.noKey) }
                self.keys = keys
                self.radio.open(known: self.knownID, suffix: self.watch?.suffix ?? self.nameEnd, patient: self.riding || self.needs.contains(.shake))
            }
        }
    }
    /// The four digits at the end of the kept name, when there are any.
    private var nameEnd: String? {
        facts.name?.split(separator: " ").last.flatMap { $0.count == 4 && $0.allSatisfy(\.isHexDigit) ? String($0) : nil }
    }
    private func disconnect() {
        retry?.cancel()
        retry = nil
        attempt += 1
        timer?.invalidate()
        timer = nil
        idleSince = nil
        guard state == .ready, let session, installedVersion != nil else { return finishDisconnect() }
        // Let the page know before the link goes; a second is all it gets.
        session.tellPresence(Self.package, here: false)
        let mine = attempt
        DispatchQueue.main.asyncAfter(deadline: .now() + (session.backlog == 0 ? 0 : 1)) { [weak self] in
            if self?.attempt == mine { self?.finishDisconnect() }
        }
    }
    private func finishDisconnect() {
        if state != .off { Journal.add(.band, "Thả kết nối") }
        keepAwake(false)
        dropSession()
        radio.close()
        state = .off
        // Something may have asked for the Band during that last second.
        if !needs.isEmpty, isSetUp { connect() }
    }
    private func dropSession() {
        if let tally = session?.tally, tally.frames > 0 { Journal.add(.band, "Kết nối vừa rồi: \(tally.text)") }
        session = nil
        reclaimAt = nil
        installing = nil
        // Called again before the next connection: what the first call saw counts.
        pageWasOpen = pageWasOpen || page.isOpen
        page.stop()
        mapper.closed()
        greetingSince = nil
        begunAt = .distantPast
        settling = nil
        isListed = false
        battery = nil
        isCharging = false
        removing = nil
        if check == .asking { check = .silent }
        if showsHud { showsHud = false }
    }

    private func failed(_ trouble: Trouble) {
        Journal.add(.band, trouble.text)
        dropSession()
        radio.close()
        state = .failed(trouble)
        needs.remove(.install)
        guard trouble.passes, !needs.isEmpty else { return }
        tries += 1
        // On a ride it never gives up; on a screen three tries are enough. Waiting for a shake is in no hurry after a while, but a longer
        // pause than the grace of iOS lasts until something else wakes the phone.
        guard tries <= 3 || riding || needs.contains(.shake) else { return }
        // A Band out of reach is waited for by the system, which costs nothing; so ask soon, before the phone goes to sleep.
        let isGone = trouble == .radio(.lost)
        let pause = riding || isGone || tries <= 10 ? Self.pauses[min(tries, Self.pauses.count) - 1] : Self.patience
        let next = DispatchWorkItem { [weak self] in if self?.needs.isEmpty == false { self?.connect() } }
        retry = next
        DispatchQueue.main.asyncAfter(deadline: .now() + pause, execute: next)
    }

    private func handle(_ event: BandRadio.Event) {
        switch event {
        case .joining: state = .connecting
        case .open(let id):
            session = BandSession(keys: keys, write: { [weak self] in self?.radio.send($0) }, event: { [weak self] in self?.handle($0) },
                                  log: { Journal.add(.band, $0) }, trace: latencyTrace)
            session?.listsApps = facts.apps != nil
            session?.radioBusy = { [weak self] in self?.radio.isBusy ?? false }
            session?.onRoom = { [weak self] in self?.mapper.pump() }
            session?.setMTU(radio.maximumWriteLength)
            session?.trustsKeys = hasWorked && (riding || needs.contains(.shake))
            link = id
            // A link that has just come up brings the other apps as well.
            session?.start(listening: radio.isFresh || brokenAt.timeIntervalSinceNow > -60 ? 1 : 0)
        case .bytes(let data): session?.receive(data)
        case .trouble(let t):
            if t == .lost || t == .bluetoothOff { brokenAt = Date() }
            // The radio waits for Bluetooth by itself and goes on when it is back.
            if t == .bluetoothOff { dropSession(); state = .failed(.radio(t)) } else { failed(.radio(t)) }
        }
    }
    private var link: UUID?

    private func handle(_ event: BandEvent) {
        switch event {
        case .ready:
            state = .ready
            readyAt = Date()
            hasWorked = true
            knownID = link
            meetQuiet()
            if let key = session?.key { DispatchQueue.global(qos: .utility).async { PairingStore.remember(key) } }
            Journal.add(.band, "Đăng nhập xong")
        // Asked for over and over during a ride: only news is worth drawing the screens again.
        case .battery(let level): if battery != level { battery = level }
        case .charging(let on): if isCharging != on { isCharging = on }
        case .model(let name): if facts.name == nil { facts.name = name }
        case .firmware(let version): facts.firmware = version
        case .storage(let used, let total):
            facts.used = used
            facts.total = total
        case .quiet(let setting):
            if facts.tellsQuiet != true {
                facts.tellsQuiet = true
                Journal.add(.band, "Vòng cho biết chế độ Không làm phiền")
            }
            perform(quiet.heard(setting, Date()))
        case .quietChanged(let setting):
            quiet.reported(setting)
            quietMoved()
        case .apps(let apps):
            facts.apps = apps.map { Facts.App(package: $0.package, name: $0.name, version: $0.version) }
            isListed = true
            // A Band that was reset has everything to learn again.
            if installedVersion == nil { facts.greeted = nil }
            Journal.add(.band, "\(apps.count) ứng dụng trên vòng, GMap bản \(installedVersion.map(String.init) ?? "chưa cài")")
            sayFarewell()
            openPage()
            stillThere()
            // Asked for its own sake: the switch for notifications is only there when the Band can do it.
            if facts.tellsQuiet != true, needs.contains(.screen) || hushes { session?.perform(.ask) }
        case .removed(let package, let gone):
            Journal.add(.band, "Xoá \(package): \(gone ? "xong" : "không được")")
            removing = nil
            if !gone { notice = "Chưa xoá được app này. Thử lại." }
        case .appOpened(let package):
            guard package == Self.package else { break }
            Journal.add(.band, "Vòng báo app đã mở")
            page.heard(Date())
            standby.heard(Date())
            // The word itself may have come first.
            if Date().timeIntervalSince(begunAt) > 3 { greetingSince = Date() }
        case .appMessage(let package, let bytes):
            if package == Self.package, let word = RideWire.read(bytes) { heard(word) }
        case .taken: taken()
        case .mute: break
        case .reclaimed:
            Journal.add(.band, "Đã lấy lại kết nối")
            readyAt = Date()
            quiet.linked()
            sayFarewell()
            greetAgain()
            stillThere()
        case .registered(let ok):
            Journal.add(.band, ok ? "Đã đăng ký với vòng" : "Đăng ký không được")
            perform(page.registrationDone(Date()))
        case .installProgress(let p): installing = p
        case .installed:
            let seconds = Date().timeIntervalSince(installStarted)
            Journal.add(.band, "Cài xong sau \(Int(seconds)) s, đã gửi \(radio.sent) byte")
            // Its own list follows; until then nobody must think that the old one is still there.
            facts.apps = (facts.apps ?? []).filter { $0.package != Self.package } + [Facts.App(package: Self.package, name: "GMap", version: Self.watchVersion)]
            installing = nil
            release(.install)
        case .installFailed(let reason):
            Journal.add(.band, "Cài hỏng: \(reason)")
            installing = nil
            installTrouble = reason.installAdvice
            release(.install)
        // One that has worked is not wrong all of a sudden: another app was in the way.
        case .failed(.keyRejected): failed(hasWorked && (riding || needs.contains(.shake)) ? .noAnswer : .keyRejected)
        case .failed(.noAnswer): failed(.noAnswer)
        case .failed(.busy): failed(.radio(.busy))
        case .failed: failed(.radio(.lost))
        }
    }
    /// Mi Fitness wants the Band. On a ride we log in again on the same link, and also while a shake is waited for: letting go of the link
    /// would leave the phone asleep. It gets more time then, and more each time it comes.
    private func taken() {
        let waits = !riding && installing == nil && needs.contains(.shake)
        guard riding || installing != nil || waits else { return failed(.radio(.busy)) }
        let now = Date()
        takenAt.append(now)
        guard !waits else {
            visits = visits.filter { now.timeIntervalSince($0) < 600 } + [now]
            let pause = Self.courtesy[min(visits.count, Self.courtesy.count) - 1]
            reclaimAt = now.addingTimeInterval(pause)
            if pause <= Self.grace { keepAwake(true) }
            return
        }
        // The session lets the other app finish first. Both taking turns still helps nobody: wait longer each time.
        DispatchQueue.main.asyncAfter(deadline: .now() + min(Double(takenAt.count - 1) * 2, 20)) { [weak self] in self?.session?.reclaim() }
    }

    // MARK: Notifications of other apps

    /// While the page is on the glass, and for the moments in which it closes and opens again by itself, or after a new link.
    private func keepQuiet(_ now: Date) {
        if riding, page.isOpen { glassAt = now }
        guard state == .ready, session?.isHeld == false else { return }
        let isBack = page.isWanted || !page.isActive
        perform(quiet.update(now, wanted: hushes && facts.tellsQuiet == true && riding && (page.isOpen || isBack && now.timeIntervalSince(glassAt) < 12)))
    }
    private func perform(_ steps: [BandQuiet.Step]) {
        // Written down before the Band is told: this app may not live to see the answer.
        quietMoved()
        steps.forEach { session?.perform($0) }
    }
    private func quietMoved() {
        if let id = quietBand, QuietStore.setting(of: id) != quiet.kept { QuietStore.keep(quiet.kept, of: id) }
        if quietState != quiet.state {
            quietState = quiet.state
            switch quiet.state {
            case .quiet: Journal.add(.band, quiet.kept == nil ? "Vòng đang Không làm phiền sẵn" : "Đã bật Không làm phiền trên vòng")
            case .refused: Journal.add(.band, "Vòng không nhận lệnh Không làm phiền")
            case .overruled: Journal.add(.band, "Không làm phiền bị tắt trên vòng, để nguyên")
            case .idle: break
            }
        }
        let owes = !riding && isQuietOwed
        if owesQuiet != owes {
            owesQuiet = owes
            if !owes { Journal.add(.band, "Không làm phiền trên vòng đã trở lại như cũ") }
        }
    }
    /// Before a Band has let us in, any that is written down may be this one.
    private var isQuietOwed: Bool { quietBand.map { QuietStore.setting(of: $0) != nil } ?? !QuietStore.isEmpty }
    /// A Band has just let us in.
    private func meetQuiet() {
        if let link, link != quietBand {
            quietBand = link
            quiet = BandQuiet(kept: QuietStore.setting(of: link))
        }
        quiet.linked()
        // The page is still there, or comes back in a moment.
        if riding, quiet.kept != nil { glassAt = Date() }
        keepQuiet(Date())
    }
    /// After a ride, and after a start of the app that finds a ride cut short: holds the link until the Band has its own setting back.
    func giveBackQuiet() {
        guard !riding, isSetUp, isQuietOwed else { return }
        owesQuiet = true
        quietUntil = Date().addingTimeInterval(60)
        hold(.quiet)
    }

    // MARK: Riding

    /// `route` nil: riding without one.
    func startRide(to name: String, _ route: Route?) {
        // The map is up already, and the way comes onto it.
        if isHeading, destination == name, let route {
            isHeading = false
            mapper.route(route)
            isBlank = true
            return
        }
        mapper.start(route)
        begin(name)
    }
    /// The rider has asked for the way to this place: the map around them at once, before anything is known of the way.
    func headOut(to name: String) {
        mapper.start(nil)
        begin(name)
        isHeading = true
    }
    private func begin(_ name: String, hud: Bool = false) {
        destination = name
        isHud = hud
        isHeading = false
        glassAt = .distantPast
        rideID = String(Int(Date().timeIntervalSince1970), radix: 36)
        face = BandFace()
        wire.begin()
        turnBuzz = TurnBuzz()
        speedWatch = SpeedWatch()
        light = BandLight()
        aheadBuzz = AheadBuzz()
        isDark = false
        wakeAsked = nil
        cannotWake = false
        farewell = nil
        renewedAt = .distantPast
        renewals = 0
        fineAt = nil
        check = .never
        hold(.ride)
        guard page.isActive else { return openPage() }
        // The HUD has had the page until now: it only has to hear of the new ride.
        greetingSince = nil
        begunAt = .distantPast
        if page.isOpen, session?.isHeld == false { beginOnPage() } else { perform(page.needed(Date())) }
    }
    private func openPage() {
        guard riding, !page.isActive, state == .ready, isListed, installedVersion != nil else { return }
        // After a lost link the page is still there but believes that the phone is gone.
        if pageWasOpen { session?.tellPresence(Self.package, here: true) }
        pageWasOpen = false
        greetingSince = nil
        begunAt = .distantPast
        if let step = page.start(Date(), known: facts.greeted == true) { perform(step) } else { beginOnPage() }
    }
    /// After a new login on the same link: what was on its way to the page may be lost, and the page may believe that the phone is gone.
    private func greetAgain() {
        // One that the rider has closed comes back for the next turn, and one that is closing to be opened again does so by itself.
        guard riding, page.isWanted, !page.isClosing else { return }
        page.stop()
        pageWasOpen = true
        mapper.closed()
        session?.dropPictures()
        openPage()
    }
    /// After a new link the page that waits believes that the phone is gone.
    private func stillThere() { if !riding, standby.isThere { session?.tellPresence(Self.package, here: true) } }
    private func beginOnPage() {
        guard let destination else { return }
        greetingSince = nil
        begunAt = Date()
        wire.forget()
        settle(tries: 1)
        var start: [String: WireValue] = ["to": .text(destination), "id": .text(rideID)]
        if canFeel { start["shake"] = .int(feels(isHud)) }
        send(.started, start)
        if let untold, -untold.at.timeIntervalSinceNow < 10 { send(.alert, untold.words) }
        untold = nil
        isBlank = face == BandFace()
        sendFace(Date(), atOnce: true)
        if !isHud { mapper.opened(pageMap.have, version: pageVersion) }
    }
    /// Tells the page what the rider has chosen, again if need be: pages from version 5 on confirm it.
    private func settle(tries: Int) {
        settling = nil
        guard riding, page.isOpen, session?.isHeld == false else { return }
        send(.settings, lookInUse.fields)
        guard pageVersion >= 5 else { return }
        if tries < 3 { settling = (Date(), tries) } else { Journal.add(.band, "Vòng chưa xác nhận lựa chọn hiển thị") }
    }
    /// Pictures fill up the page's memory: close it in good time, before the Band does, and open it again.
    private func renewPage(_ now: Date) {
        guard riding, page.isOpen, greetingSince == nil, session?.isHeld == false,
              BandPage.isFull(pageMap.load, speed: Double(face.kph) / 3.6, toNext: face.progress?.toNext) else { return }
        Journal.add(.band, "Trang trên vòng đã nhận \(pageMap.load) KB ảnh, đóng rồi mở lại")
        reopenPage(now)
    }
    /// Version 11 of the page asked for its sensor again and again, which took the Band down: it must not hear of shakes on a ride.
    private var canFeel: Bool { pageVersion >= 12 }
    private func reopenPage(_ now: Date) {
        send(.restart)
        guard riding else { return standby.close(now) }
        session?.dropPictures()
        mapper.closed()
        begunAt = .distantPast
        pageMap.load = 0
        page.close(now)
    }
    private func lookChanged(_ old: BandLook) {
        mapper.change(look)
        guard riding, page.isOpen else { return }
        if look.fields != old.fields { settle(tries: 1) }
        sendFace(Date(), atOnce: true)
    }
    /// After looking for the way again.
    func newRoute(_ route: Route) { mapper.route(route) }
    func move(_ rider: MapRider) {
        mapper.move(rider)
        // Not while the glass is dark on purpose; it comes back for the turn.
        if state == .ready, !isDark, let step = page.rides(Date(), speed: rider.speed) {
            Journal.add(.band, "Xe đi tiếp, mở lại app trên vòng")
            perform(step)
        }
    }
    private func perform(_ step: BandPage.Step?) {
        guard let step else { return }
        switch step {
        case .launch:
            Journal.add(.band, "Mở app trên vòng")
            session?.open(Self.package)
            // Opening an app keeps a Band busy for up to three seconds.
            session?.check(within: 6)
        case .register:
            Journal.add(.band, "App trên vòng chưa trả lời, đăng ký lại")
            session?.register()
        case .ask:
            send(.ping)
            // Is it the page that is quiet, or the Band?
            session?.check()
        case .knock:
            Journal.add(.band, "App trên vòng im, chào lại")
            session?.tellPresence(Self.package, here: false)
            session?.tellPresence(Self.package, here: true)
        case .reconnect:
            guard riding, -renewedAt.timeIntervalSinceNow >= Self.renewalPauses[min(renewals, Self.renewalPauses.count - 1)] else { return perform(.launch) }
            renewedAt = Date()
            renewals += 1
            Journal.add(.band, "App trên vòng không lên, nối lại với vòng")
            connect()
        }
    }
    private func heard(_ word: RideWire.Word) {
        if case .bye = word {
            let after = begunAt == .distantPast ? "" : " sau \(Int(Date().timeIntervalSince(begunAt))) s, đã nhận \(pageMap.load) KB ảnh"
            Journal.add(.band, page.isClosing ? "App trên vòng đã đóng để mở lại" : "App trên vòng đóng\(after)")
            mapper.closed()
            greetingSince = nil
            begunAt = .distantPast
            page.left(Date())
            standby.left(Date())
            return keepQuiet(Date())
        }
        // Shaken behind another app or the dark glass: it is not open, and has to be.
        if case .shaken(let jolt, true, let number) = word { return shaken(jolt, number) }
        // What it said just before it closed.
        guard !page.isClosing else { return }
        if page.isLeaving(Date()) {
            switch word {
            case .receipt(let late): return pageMap = late
            case .pong, .settled: return
            case .hello, .command, .shaken, .bye: break
            }
        }
        page.heard(Date())
        standby.heard(Date())
        switch word {
        case .hello(let version, let map):
            if riding || !map.slips.isEmpty || -greetedAt.timeIntervalSinceNow > 10 {
                Journal.add(.band, "App trên vòng chào, bản \(version), có \(map.have.count) ảnh bản đồ" + (map.slips.isEmpty ? "" : ", lỗi kênh: " + map.slips.joined(separator: " ")))
            }
            // What a shake is and what is not has been set at a desk: real wrists may tell otherwise.
            if map.hidden.count == 2, map.hidden[0] >= 5 { Journal.add(.band, "App trên vòng bị khuất \(map.hidden[0]) s, trong đó nghe được cú lắc \(map.hidden[1]) s") }
            if map.jolt >= 5 { Journal.add(.band, "Tay lắc mạnh nhất \(Double(map.jolt) / 10) g") }
            if Double(map.jolt) / 10 > felt.most { felt.most = Double(map.jolt) / 10 }
            greetedAt = Date()
            pageMap = map
            pageVersion = version
            facts.greeted = true
            greet()
            if check == .asking { return checked(.works) }
            if trial.isEmpty { beginOnPage() } else { nextTrial() }
        case .command("stop"):
            Journal.add(.band, "Bấm dừng trên vòng")
            onStop()
        case .shaken(let jolt, _, let number): shaken(jolt, number)
        // It has given its sensor back, and only a fresh page may ask for it.
        case .command("renew"):
            guard !page.isClosing, session?.isHeld == false else { break }
            Journal.add(.band, "Mở lại app trên vòng để nghe lắc")
            reopenPage(Date())
        // Something it should have got has never come.
        case .command("again"):
            Journal.add(.band, "App trên vòng thiếu một tin, gửi lại đủ")
            wire.forget()
            sendFace(Date(), atOnce: true)
        case .receipt(let receipt):
            pageMap = receipt
            session?.recordRenderer(draw: receipt.draw, total: receipt.hang, queueDepth: session?.backlog ?? 0,
                                    watchSequence: receipt.sequence, stale: receipt.stale, sourceAge: receipt.age)
            mapper.receipt(receipt)
        case .settled: settling = nil
        case .command, .pong, .bye: break
        }
    }

    /// Limit, speed and signs ahead while no ride is on. To be called again and again as long as they are wanted: they make way for
    /// rides, installations and trials, and come back by themselves.
    func showHud(_ face: BandFace) {
        let now = Date()
        if !riding {
            guard installing == nil, removing == nil, trial.isEmpty, check != .asking, now >= hudAfter else { return }
            begin("HUD", hud: true)
        }
        guard isHud else { return }
        self.face = face
        self.face.speeding = face.limit.map { face.kph > $0 + look.margin } ?? false
        if state == .ready, !isDark, let step = page.rides(now, speed: Double(face.kph) / 3.6) { perform(step) }
        warnSpeed(now)
        if let next = aheadBuzz.update(face.ahead, look: look, kph: face.kph, limit: face.limit) { alert(next) }
        shade(now)
        sendFace(now)
    }
    /// `title` and `text`: what the page says before it closes.
    func endHud(_ title: String = "Đã tắt HUD", _ text: String = "") {
        guard isHud else { return }
        finishRide(.ended, ["title": .text(title), "text": .text(text)])
    }
    /// Once the HUD has left the glass, when it is there.
    private func afterHud(_ go: @escaping (BandManager) -> Void) {
        guard isHud else { return go(self) }
        endHud()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in if let self { go(self) } }
    }

    /// `camera`: the next one, near or not.
    func show(_ face: BandFace, camera: CameraAlert?) {
        self.face = face
        latencyTrace.record(kind: "position", stage: "gps_received", detail: "kph=\(face.kph)")
        let camera = camera.flatMap { $0.meters <= Double(look.cameraMeters) ? $0 : nil }
        self.face.camera = camera?.meters
        self.face.cameraLimit = camera?.limit
        self.face.cameraKind = camera?.camera.camera ?? .other
        self.face.speeding = face.limit.map { face.kph > $0 + look.margin } ?? false
        let now = Date()
        warn(camera, now)
        shade(now)
        sendFace(now, atOnce: isBlank)
        isBlank = false
    }
    /// The Band's own warnings, at the distances chosen for it. The voice on the phone keeps to its own.
    private func warn(_ camera: CameraAlert?, _ now: Date) {
        if let p = face.progress, let moment = turnBuzz.update(p, look: look) {
            alert(moment == .before ? .turnAhead(p.next.text) : .turnNow(p.next.turn, p.next.text), title: Say.short(p.toNext))
        }
        warnSpeed(now)
        let next = camera.map { [Ahead(.camera($0.camera), meters: $0.meters, id: $0.camera.id)] } ?? []
        if let word = aheadBuzz.update(next, look: look, kph: face.kph, limit: face.limit) { alert(word) }
    }
    /// The app is open, but neither a ride nor the HUD is on: a camera comes to the Band as a notice, or onto the page that waits for a shake.
    func tell(_ camera: CameraAlert) {
        guard !riding, look.cameras, installing == nil else { return }
        let word = BandAlert.camera(camera.camera.camera, Say.short(camera.meters))
        if page.isOpen { send(.alert, word.fields(look)) } else { notify(word.title, word.text, within: 5) }
    }
    private func warnSpeed(_ now: Date) {
        if look.speeding, speedWatch.update(kph: Double(face.kph), limit: face.limit, margin: Double(look.margin), now: now), let limit = face.limit {
            alert(.speeding(limit))
        }
    }
    /// Dark between turns, when the rider wants to save the Band's battery. The HUD has signs and cameras in their place.
    private func shade(_ now: Date) {
        if let asked = wakeAsked {
            if page.isOpen { wakeAsked = nil } else if state == .ready, now.timeIntervalSince(asked) > 6 {
                wakeAsked = nil
                cannotWake = true
                Journal.add(.band, "Vòng không tự sáng lại, từ giờ chỉ giảm sáng")
            }
        }
        let next = isHud ? face.ahead.first?.meters ?? .infinity : face.progress?.toNext
        let bright = light.isBright(lookInUse, toNext: next, problem: face.problem != nil || face.speeding, now: now)
        guard bright == isDark else { return }
        isDark = !bright
        guard bright, lookInUse.saving == .rest, state == .ready else { return }
        // Opening the page lights the glass. Going out may have taken the page with it, or left it behind the dark glass.
        if page.isOpen { session?.open(Self.package) } else if let step = page.needed(now) {
            wakeAsked = now
            perform(step)
        }
    }
    /// `atOnce`: the other face is due.
    private func sendFace(_ now: Date, atOnce: Bool = false) {
        // Before the greeting the page would take the numbers for the whole story and never ask for the map.
        guard riding, page.isOpen, greetingSince == nil, let session, !session.isHeld else { return }
        // Pages before version 6 have no pictures of signs, and get words.
        var fields = face.fields(look, on: side, pictures: (pageVersion > 0 ? pageVersion : installedVersion ?? 0) >= 6, now: now)
        fields["dark"] = .int(isDark ? 1 : 0)
        if canFeel { fields["shake"] = .int(feels(isHud)) }
        wire.face(fields, atOnce: atOnce)
    }
    private var side: BandLook.Face { isHud ? .hud : mapper.isShowing ? .map : .text }
    func alert(_ alert: BandAlert, title: String? = nil) {
        guard riding else { return }
        light.alerted(Date())
        if page.isOpen { return send(.alert, alert.fields(look, on: side, pops: pageVersion >= 15)) }
        // Without our page, turns and warnings arrive as ordinary notifications: at once, or not any more.
        notify(title ?? alert.title, alert.text, within: 5)
        perform(page.needed(Date()))
    }
    func arrive(_ name: String) {
        if !page.isOpen { notify("Đã đến nơi", name) }
        finishRide(.arrived, ["text": .text(name)])
    }
    func endRide() { if riding { finishRide(.ended) } }
    private func finishRide(_ kind: RideWire.Kind, _ payload: [String: WireValue] = [:]) {
        if page.isOpen, state == .ready, session?.isHeld == false { send(kind, payload) } else if page.isOpen || pageWasOpen {
            // The page still shows the ride: tell it as soon as the Band is back.
            farewell = (kind, payload, Date().addingTimeInterval(60))
        }
        // As long as the page takes to close.
        hudAfter = Date().addingTimeInterval(kind == .arrived ? 9 : isHud ? 5 : 3)
        destination = nil
        (isHud, isHeading) = (false, false)
        page.stop()
        mapper.stop()
        settling = nil
        keepQuiet(Date())
        giveBackQuiet()
        // The last message still has to get there.
        letGoOfRide(after: farewell == nil ? 5 : 60)
    }
    private func letGoOfRide(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, !self.riding else { return }
            if let farewell = self.farewell, farewell.until.timeIntervalSinceNow > 1 { return }
            self.farewell = nil
            self.release(.ride)
        }
    }
    private func sayFarewell() {
        guard let last = farewell, session?.isHeld == false else { return }
        farewell = nil
        pageWasOpen = false
        session?.tellPresence(Self.package, here: true)
        send(last.kind, last.payload)
        Journal.add(.band, "Đã gửi lại tin kết thúc chuyến")
        letGoOfRide(after: 5)
    }
    private func send(_ kind: RideWire.Kind, _ payload: [String: WireValue] = [:]) { wire.send(kind, payload) }

    private func notify(_ title: String, _ body: String, within deadline: Double? = nil) {
        guard state == .ready else { return }
        // The Band would keep it to itself.
        glassAt = .distantPast
        perform(quiet.update(Date(), wanted: false))
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        // One id: each notice replaces the last instead of piling up on the Band.
        session?.dismiss(id: 7001, package: Self.package)
        session?.notify(id: 7001, title: title, body: body, appName: "GMap", package: Self.package, timestamp: f.string(from: Date()), deadline: deadline)
    }
    func test() {
        guard state == .ready else { return }
        notify("120 m", "Rẽ phải vào Lê Lợi")
        notice = "Đã gửi. Xem trên vòng."
    }
    /// Left, right and the early one, a few seconds apart. Needs our page, so it is opened first.
    func tryBuzzes() {
        guard state == .ready, installedVersion != nil else { notice = "Hãy cài app GMap lên vòng trước."; return }
        guard !riding || isHud else { return send(.alert, BandAlert.trial(.at, left: true).fields(look)) }
        guard trial.isEmpty else { return }
        trial = [.trial(.before, left: false), .trial(.at, left: true), .trial(.at, left: false)]
        trialNext = .distantPast
        if page.isOpen { nextTrial() } else {
            session?.open(Self.package)
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
                guard let self, self.trial.count == 3 else { return }
                self.trial = []
                self.notice = "Vòng chưa trả lời. Mở GMap trên vòng rồi thử lại."
            }
        }
    }
    private var trial: [BandAlert] = []
    private var trialNext = Date.distantPast
    private func nextTrial() {
        // The page may say hello twice.
        guard !trial.isEmpty, Date() >= trialNext else { return }
        trialNext = Date().addingTimeInterval(3)
        send(.alert, trial.removeFirst().fields(look))
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in self?.nextTrial() }
    }

    /// Opens our page to see whether it answers. Some Bands first have to learn which apps this phone has; that takes a while.
    func checkPage() {
        guard !riding || isHud, state == .ready, isListed, installedVersion != nil, check != .asking else { return }
        check = .asking
        checkSince = Date()
        afterHud { me in if let step = me.page.start(Date()) { me.perform(step) } else { me.checked(.works) } }
    }
    private func checked(_ result: Check) {
        check = result
        page.stop()
        Journal.add(.band, result == .works ? "App trên vòng trả lời" : "App trên vòng không trả lời")
    }

    func remove(_ package: String) {
        guard state == .ready, removing == nil, installing == nil, !riding || isHud else { return }
        removing = package
        afterHud { $0.session?.remove(package) }
    }

    func install() {
        guard state == .ready, installing == nil, !riding || isHud, let url = packageURL, let data = try? Data(contentsOf: url) else { return }
        hold(.install)
        installTrouble = nil
        installing = 0
        installStarted = Date()
        // The link may be lost in the meantime.
        afterHud { if $0.installing != nil { $0.session?.install(package: Self.package, version: Self.watchVersion, bytes: Bytes(data)) } }
    }
}

extension BandManager.Facts {
    private static let key = "bandFacts"
    static func load() -> Self {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }
    func save() { if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) } }
}
