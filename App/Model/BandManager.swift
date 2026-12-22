import BandLink
import BandMap
import Foundation
import NavCore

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
            case .radio(.bluetoothDenied): return "Hãy cho phép GNavi dùng Bluetooth trong Cài đặt"
            case .radio(.notFound): return "Không thấy vòng. Đưa vòng lại gần iPhone rồi thử lại."
            case .radio(.unsupported): return "Vòng này dùng cách nói chuyện khác, chưa hỗ trợ"
            case .radio(.busy): return "Vòng đang bận với ứng dụng khác. Vuốt đóng hẳn Mi Fitness rồi thử lại."
            case .radio(.lost): return "Mất kết nối với vòng"
            }
        }
        fileprivate var passes: Bool { [.noAnswer, .radio(.notFound), .radio(.busy), .radio(.lost)].contains(self) }
    }
    enum Need: Hashable { case ride, screen, options, install }

    static let package = "vn.duongdi.app"
    /// The version inside DuongDi.rpk; scripts/watch.sh checks that both say the same.
    static let watchVersion = 4

    @Published private(set) var state = State.off
    @Published private(set) var battery: Int?
    @Published private(set) var model: String?
    /// Version of our app on the Band; nil when it is not installed.
    @Published private(set) var installedVersion: Int?
    @Published private(set) var installing: Double?
    @Published var notice: String?
    @Published private(set) var isSetUp = PairingStore.hasKey

    /// The rider pressed stop on the Band.
    var onStop: () -> Void = {}

    private let radio = BandRadio()
    private let mapper = BandMapper()
    private var session: BandSession?
    private var keys: [Bytes] = []
    private var needs: Set<Need> = []
    private var idleSince: Date?
    private var timer: Timer?
    private var retry: DispatchWorkItem?
    private var tries = 0
    private var attempt = 0
    private var readyAt = Date.distantPast
    private var reclaims = 0
    private var installStarted = Date()

    private var pageWasOpen = false
    /// Since when the page is there without having been told about the ride; nil once it has been.
    private var greetingSince: Date?
    private var begunAt = Date.distantPast

    /// What the rider has chosen; takes effect at once, also during a ride.
    var look = BandLook() { didSet { if look != oldValue { lookChanged(oldValue) } } }
    private var turnBuzz = TurnBuzz()
    private var speedWatch = SpeedWatch()
    private var warnedCamera: String?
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

    private var destination: String?
    private var riding: Bool { destination != nil }
    /// Tells the page a ride that goes on from a new one.
    private var rideID = ""
    /// The page's map, as it last said.
    private var pageMap = RideWire.Receipt()
    private var pageVersion = 0
    private var page = BandPage()
    private var pageTickedAt = Date.distantPast
    private var wire = RideWire()
    private var face = BandFace()
    private var faceSentAt = Date.distantPast

    private var knownID: UUID? {
        get { UserDefaults.standard.string(forKey: "bandID").flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "bandID") }
    }
    var packageURL: URL? { Bundle.main.url(forResource: "DuongDi", withExtension: "rpk") }
    var needsInstall: Bool { packageURL != nil && (installedVersion ?? 0) < Self.watchVersion }
    private var isActive: Bool { state == .searching || state == .connecting || state == .ready }

    init() {
        radio.onEvent = { [weak self] in self?.handle($0) }
        mapper.hasRoom = { [weak self] in self?.session?.hasRoom ?? false }
        mapper.send = { [weak self] payload, urgent in
            guard let self else { return }
            self.session?.message(Self.package, self.wire.message(.map, payload), urgent: urgent)
        }
    }

    // MARK: Set-up

    /// The Mi Fitness folder the user picked. Reads files, so it answers later.
    func link(_ folder: URL, done: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let found = PairingStore.link(folder)
            DispatchQueue.main.async { [weak self] in
                self?.setUpChanged()
                done(found)
            }
        }
    }
    func save(key text: String) -> Bool {
        guard PairingStore.save(text: text) else { return false }
        setUpChanged()
        return true
    }
    func forget() {
        disconnect()
        PairingStore.forget()
        knownID = nil
        isSetUp = false
    }
    private func setUpChanged() {
        isSetUp = PairingStore.hasKey
        knownID = nil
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
    func retryNow() {
        tries = 0
        connect()
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        // Also while a finger scrolls a list.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    private func tick() {
        let now = Date()
        session?.tick()
        if state == .ready {
            if tries > 0, now.timeIntervalSince(readyAt) > 60 { tries = 0 }
            if now.timeIntervalSince(pageTickedAt) >= 1 {
                pageTickedAt = now
                if session?.isHeld == false { perform(page.tick(now)) }
                if !page.isOpen { mapper.closed() }
                if riding, page.isOpen, begunAt == .distantPast, greetingSince == nil { greetingSince = now }
                // Its first word can get lost while the link to the page is still opening.
                if riding, page.isOpen, session?.isHeld == false, let since = greetingSince, now.timeIntervalSince(since) >= 3 {
                    Journal.add(.band, "App trên vòng mở nhưng chưa chào, vẫn bắt đầu")
                    beginOnPage()
                }
                sendFace(now)
                renewPage(now)
            }
            mapper.pump()
        }
        // A short wait: leaving one screen for the next must not drop the link.
        if let idleSince, now.timeIntervalSince(idleSince) > 4 { disconnect() }
    }

    private func connect() {
        retry?.cancel()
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
                self.radio.open(known: self.knownID, patient: self.riding)
            }
        }
    }
    private func disconnect() {
        retry?.cancel()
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
        dropSession()
        radio.close()
        state = .off
        // Something may have asked for the Band during that last second.
        if !needs.isEmpty, isSetUp { connect() }
    }
    private func dropSession() {
        session = nil
        installing = nil
        pageWasOpen = page.isOpen
        page.stop()
        mapper.closed()
        greetingSince = nil
        begunAt = .distantPast
    }

    private func failed(_ trouble: Trouble) {
        Journal.add(.band, trouble.text)
        dropSession()
        radio.close()
        state = .failed(trouble)
        needs.remove(.install)
        guard trouble.passes, !needs.isEmpty else { return }
        tries += 1
        // On a ride it never gives up; on a screen three tries are enough.
        guard tries <= 3 || riding else { return }
        let next = DispatchWorkItem { [weak self] in if self?.needs.isEmpty == false { self?.connect() } }
        retry = next
        DispatchQueue.main.asyncAfter(deadline: .now() + (tries <= 3 ? Double(tries) * 2 : 30), execute: next)
    }

    private func handle(_ event: BandRadio.Event) {
        switch event {
        case .joining: state = .connecting
        case .open(let id):
            session = BandSession(keys: keys, write: { [weak self] in self?.radio.send($0) }, event: { [weak self] in self?.handle($0) },
                                  log: { Journal.add(.band, $0) })
            session?.radioBusy = { [weak self] in self?.radio.isBusy ?? false }
            session?.onRoom = { [weak self] in self?.mapper.pump() }
            link = id
            session?.start()
        case .bytes(let data): session?.receive(data)
        case .trouble(let t):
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
            reclaims = 0
            knownID = link
            if let key = session?.key { DispatchQueue.global(qos: .utility).async { PairingStore.remember(key) } }
            Journal.add(.band, "Đăng nhập xong")
        case .battery(let level): battery = level
        case .model(let name): model = name
        case .apps(let apps):
            installedVersion = apps.first { $0.package == Self.package }?.version
            Journal.add(.band, "\(apps.count) ứng dụng trên vòng, GNavi bản \(installedVersion.map(String.init) ?? "chưa cài")")
            openPage()
        case .appOpened(let package):
            guard package == Self.package else { break }
            page.heard(Date())
            // The word itself may have come first.
            if Date().timeIntervalSince(begunAt) > 3 { greetingSince = Date() }
        case .appMessage(let package, let bytes):
            if package == Self.package, let word = RideWire.read(bytes) { heard(word) }
        case .taken: taken()
        case .reclaimed: Journal.add(.band, "Đã lấy lại kết nối")
        case .registered(let ok):
            Journal.add(.band, ok ? "Đã đăng ký với vòng" : "Đăng ký không được")
            perform(page.registrationDone(Date()))
        case .installProgress(let p): installing = p
        case .installed:
            let seconds = Date().timeIntervalSince(installStarted)
            Journal.add(.band, "Cài xong sau \(Int(seconds)) s, đã gửi \(radio.sent) byte")
            installing = nil
            notice = "Đã cài GNavi lên vòng."
            release(.install)
        case .installFailed(let reason):
            Journal.add(.band, "Cài hỏng: \(reason)")
            installing = nil
            release(.install)
            if case .installRejected(let code) = reason {
                notice = "Vòng từ chối cài (mã \(code)). Có thể vòng đã hết chỗ."
            } else { notice = "Gói cài cho vòng bị hỏng." }
        case .failed(.keyRejected): failed(.keyRejected)
        case .failed(.noAnswer): failed(.noAnswer)
        case .failed(.busy): failed(.radio(.busy))
        case .failed: failed(.radio(.lost))
        }
    }
    /// Mi Fitness wants the Band. Outside a ride it may have it; on a ride we log in again on the same link.
    private func taken() {
        guard riding || installing != nil else { return failed(.radio(.busy)) }
        reclaims += 1
        // Both apps taking turns helps nobody: wait longer each time.
        DispatchQueue.main.asyncAfter(deadline: .now() + min(Double(reclaims - 1) * 2, 20)) { [weak self] in self?.session?.reclaim() }
    }

    // MARK: Riding

    /// `route` nil: riding without one.
    func startRide(to name: String, _ route: Route?) {
        destination = name
        rideID = String(Int(Date().timeIntervalSince1970), radix: 36)
        mapper.start(route)
        face = BandFace()
        wire = RideWire()
        turnBuzz = TurnBuzz()
        speedWatch = SpeedWatch()
        light = BandLight()
        warnedCamera = nil
        isDark = false
        wakeAsked = nil
        cannotWake = false
        hold(.ride)
        openPage()
    }
    private func openPage() {
        guard riding, !page.isActive, state == .ready, installedVersion != nil else { return }
        // After a lost link the page is still there but believes that the phone is gone.
        if pageWasOpen { session?.tellPresence(Self.package, here: true) }
        pageWasOpen = false
        greetingSince = nil
        begunAt = .distantPast
        if let step = page.start(Date()) { perform(step) } else { beginOnPage() }
    }
    private func beginOnPage() {
        guard let destination else { return }
        greetingSince = nil
        begunAt = Date()
        wire.forget()
        send(.settings, lookInUse.fields)
        send(.started, ["to": .text(destination), "id": .text(rideID)])
        faceSentAt = .distantPast
        sendFace(Date())
        if look.map { mapper.opened(pageMap.have, version: pageVersion) }
    }
    /// Pictures fill up the page's memory: close it in good time, before the Band does, and open it again.
    private func renewPage(_ now: Date) {
        guard riding, page.isOpen, greetingSince == nil, session?.isHeld == false,
              BandPage.isFull(pageMap.load, speed: Double(face.kph) / 3.6, toNext: face.progress?.toNext) else { return }
        Journal.add(.band, "Trang trên vòng đã nhận \(pageMap.load) KB ảnh, đóng rồi mở lại")
        send(.restart)
        mapper.closed()
        begunAt = .distantPast
        pageMap.load = 0
        page.close(now)
    }
    private func lookChanged(_ old: BandLook) {
        mapper.change(look)
        guard riding, page.isOpen else { return }
        if look.fields != old.fields { send(.settings, lookInUse.fields) }
        if look.map != old.map {
            if look.map { mapper.opened(pageMap.have, version: pageVersion) } else {
                mapper.closed()
                send(.map, ["k": "off"])
            }
        }
        faceSentAt = .distantPast
        sendFace(Date())
    }
    /// After looking for the way again.
    func newRoute(_ route: Route) { mapper.route(route) }
    func move(_ rider: MapRider) { mapper.move(rider) }
    private func perform(_ step: BandPage.Step?) {
        guard let step else { return }
        switch step {
        case .launch:
            Journal.add(.band, "Mở app trên vòng")
            session?.open(Self.package)
        case .register:
            Journal.add(.band, "App trên vòng chưa trả lời, đăng ký lại")
            session?.register()
        case .ask: send(.ping)
        }
    }
    private func heard(_ word: RideWire.Word) {
        if case .bye = word {
            let after = begunAt == .distantPast ? "" : " sau \(Int(Date().timeIntervalSince(begunAt))) s, đã nhận \(pageMap.load) KB ảnh"
            Journal.add(.band, page.isClosing ? "App trên vòng đã đóng để mở lại" : "App trên vòng đóng\(after)")
            mapper.closed()
            greetingSince = nil
            begunAt = .distantPast
            return page.left(Date())
        }
        // What it said just before it closed.
        guard !page.isClosing else { return }
        page.heard(Date())
        switch word {
        case .hello(let version, let map):
            Journal.add(.band, "App trên vòng chào, bản \(version), có \(map.have.count) ảnh bản đồ")
            pageMap = map
            pageVersion = version
            send(.helloAck, ["idle": .int(riding ? 0 : 1)])
            if trial.isEmpty { beginOnPage() } else { nextTrial() }
        case .command("stop"):
            Journal.add(.band, "Bấm dừng trên vòng")
            onStop()
        case .receipt(let receipt):
            pageMap = receipt
            mapper.receipt(receipt)
        case .command, .pong, .bye: break
        }
    }

    /// `camera`: the next one, near or not.
    func show(_ face: BandFace, camera: CameraAlert?) {
        self.face = face
        let camera = camera.flatMap { $0.meters <= Double(look.cameraMeters) ? $0 : nil }
        self.face.camera = camera?.meters
        self.face.speeding = face.limit.map { face.kph > $0 + look.margin } ?? false
        let now = Date()
        warn(camera, now)
        shade(now)
        sendFace(now)
    }
    /// The Band's own warnings, at the distances chosen for it. The voice on the phone keeps to its own.
    private func warn(_ camera: CameraAlert?, _ now: Date) {
        if let p = face.progress, let moment = turnBuzz.update(p, look: look) {
            alert(moment == .before ? .turnAhead(p.next.text) : .turnNow(p.next.turn, p.next.text), title: Say.short(p.toNext))
        }
        if look.speeding, speedWatch.update(kph: Double(face.kph), limit: face.limit, margin: Double(look.margin), now: now), let limit = face.limit {
            alert(.speeding(limit))
        }
        if look.cameras, let camera, camera.meters > 40, warnedCamera != camera.camera.id {
            warnedCamera = camera.camera.id
            alert(.camera(Say.short(camera.meters)))
        }
    }
    /// Dark between turns, when the rider wants to save the Band's battery.
    private func shade(_ now: Date) {
        if let asked = wakeAsked {
            if page.isOpen { wakeAsked = nil } else if state == .ready, now.timeIntervalSince(asked) > 6 {
                wakeAsked = nil
                cannotWake = true
                Journal.add(.band, "Vòng không tự sáng lại, từ giờ chỉ giảm sáng")
            }
        }
        let bright = light.isBright(lookInUse, toNext: face.progress?.toNext, problem: face.problem != nil || face.speeding, now: now)
        guard bright == isDark else { return }
        isDark = !bright
        guard bright, lookInUse.saving == .rest, state == .ready else { return }
        // Opening the page lights the glass. Going out may have taken the page with it, or left it behind the dark glass.
        if page.isOpen { session?.open(Self.package) } else if let step = page.needed(now) {
            wakeAsked = now
            perform(step)
        }
    }
    /// At most once a second, and only after the last one has arrived: a slow link must not pile up old news.
    private func sendFace(_ now: Date) {
        // Before the greeting the page would take the numbers for the whole story and never ask for the map.
        guard riding, page.isOpen, greetingSince == nil, let session, !session.isHeld, session.urgentBacklog == 0, now.timeIntervalSince(faceSentAt) >= 0.9,
              let message = wire.update(face.fields(look, now: now).merging(["dark": .int(isDark ? 1 : 0)]) { $1 }) else { return }
        faceSentAt = now
        session.message(Self.package, message)
    }
    func alert(_ alert: BandAlert, title: String? = nil) {
        guard riding else { return }
        light.alerted(Date())
        if page.isOpen { return send(.alert, alert.fields(look)) }
        // Without our page, turns and warnings arrive as ordinary notifications.
        notify(title ?? alert.title, alert.text)
        perform(page.needed(Date()))
    }
    func arrive(_ name: String) {
        if page.isOpen { send(.arrived, ["text": .text(name)]) } else { notify("Đã đến nơi", name) }
        finishRide()
    }
    func endRide() {
        guard riding else { return }
        if page.isOpen { send(.ended) }
        finishRide()
    }
    private func finishRide() {
        destination = nil
        page.stop()
        mapper.stop()
        // The last message still has to get there.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in if self?.riding == false { self?.release(.ride) } }
    }
    private func send(_ kind: RideWire.Kind, _ payload: [String: WireValue] = [:]) {
        session?.message(Self.package, wire.message(kind, payload))
    }

    private func notify(_ title: String, _ body: String) {
        guard state == .ready else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        // One id: each notice replaces the last instead of piling up on the Band.
        session?.dismiss(id: 7001, package: Self.package)
        session?.notify(id: 7001, title: title, body: body, appName: "GNavi", package: Self.package, timestamp: f.string(from: Date()))
    }
    func test() {
        guard state == .ready else { return }
        notify("120 m", "Rẽ phải vào Lê Lợi")
        notice = "Đã gửi. Xem trên vòng."
    }
    /// Left, right and the early one, a few seconds apart. Needs our page, so it is opened first.
    func tryBuzzes() {
        guard state == .ready, installedVersion != nil else { notice = "Hãy cài app GNavi lên vòng trước."; return }
        guard !riding else { return send(.alert, BandAlert.trial(.at, left: true).fields(look)) }
        guard trial.isEmpty else { return }
        trial = [.trial(.before, left: false), .trial(.at, left: true), .trial(.at, left: false)]
        trialNext = .distantPast
        if page.isOpen { nextTrial() } else {
            session?.open(Self.package)
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
                guard let self, self.trial.count == 3 else { return }
                self.trial = []
                self.notice = "Vòng chưa trả lời. Mở GNavi trên vòng rồi thử lại."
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

    func install() {
        guard state == .ready, installing == nil, !riding, let url = packageURL, let data = try? Data(contentsOf: url) else { return }
        hold(.install)
        installing = 0
        installStarted = Date()
        session?.install(package: Self.package, version: Self.watchVersion, bytes: Bytes(data))
    }
}
