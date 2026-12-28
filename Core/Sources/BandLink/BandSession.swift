import Foundation

public enum BandFailure: Error, Equatable, Sendable {
    /// The Band never answered, or stopped answering.
    case noAnswer, lost
    case keyRejected
    /// Another app holds on to the link.
    case busy
    case installRejected(Int), badPackage

    /// What went wrong with an installation, and what helps.
    public var installAdvice: String {
        switch self {
        case .installRejected(1): return "Vòng đang bận. Đợi một lát rồi thử lại."
        case .installRejected(2): return "Bản này đã có trên vòng."
        // Too many apps, or no room for this one.
        case .installRejected(3), .installRejected(7): return "Vòng đã hết chỗ. Xoá bớt app trên vòng rồi thử lại."
        case .installRejected(4): return "Pin vòng yếu. Sạc vòng rồi thử lại."
        case .installRejected(5): return "Trên vòng đang có bản mới hơn."
        case .installRejected(6): return "Vòng này không nhận app cài từ ngoài."
        case .installRejected(let code): return "Vòng từ chối cài (mã \(code)). Khởi động lại vòng rồi thử lại."
        case .badPackage: return "Gói cài cho vòng bị hỏng. Hãy cài lại GNavi trên iPhone."
        default: return "Vòng không trả lời. Kết nối lại vòng rồi thử lại."
        }
    }
}

public struct BandApp: Equatable, Sendable, Identifiable {
    public let package: String
    public let fingerprint: Bytes
    public let version: Int
    /// As the Band shows it; its package when the Band does not say.
    public let name: String
    public var id: String { package }
    public init(package: String, fingerprint: Bytes, version: Int, name: String = "") {
        self.package = package; self.fingerprint = fingerprint; self.version = version
        self.name = name.isEmpty ? package : name
    }
}

public enum BandEvent: Equatable, Sendable {
    case ready
    case battery(Int)
    case charging(Bool)
    case model(String)
    case firmware(String)
    /// Bytes.
    case storage(used: Int, total: Int)
    /// Do-not-disturb on the Band, as `BandQuiet` reads it: asked for, or changed by the rider or by us.
    case quiet(Bytes), quietChanged(Bytes)
    case apps([BandApp])
    /// The app on the Band asks for its phone app; it has been told we are here.
    case appOpened(String)
    case appMessage(String, Bytes)
    /// Another app, most likely Mi Fitness, has logged in on this link. Our messages are unreadable until `reclaim`.
    /// It may still be at it: the session stays silent until it is through, and only then logs in again.
    case taken
    case reclaimed
    /// The Band has confirmed a question and not answered it. The session is about to log in again; `reclaimed` tells when it is done.
    case mute
    case registered(Bool)
    case installProgress(Double)
    case installed
    case installFailed(BandFailure)
    /// An app is gone from the Band, or still there although it was told to go.
    case removed(String, Bool)
    case failed(BandFailure)
}

/// One conversation with a Xiaomi Band over GATT protocol V2.
///
/// Independent of Bluetooth: bytes go out through `write`, come in through `receive`, and `tick`
/// must run four times a second. Use from one queue only.
///
/// Wire format per the Gadgetbridge project's public documentation of the protocol.
public final class BandSession {
    /// The same login serves several purposes: opening the link, making the Band list this phone's
    /// apps, and taking the link back from another app.
    private struct Login {
        enum Reason { case first, register, reclaim }
        let reason: Reason
        /// What the phone says it is: 0 Android, 1 iPhone. One login for each entry, in order.
        var kinds: [Int]
        var tries: Int
        var nonce: Bytes = []
        var keys: BandKeys?
        var since: Date
        /// Set during the pause between two logins.
        var pauseUntil: Date?
        var wrongProof = false
    }
    private static let loginLimit = 2.0
    private static let loginTries = 5
    /// waiting: nothing is sent but confirmations, for another app is logging in or may be about to.
    private enum Phase { case idle, waiting, opening, open, closed }
    /// Another app that is logging in on this link, or has just done so. Two logins that got mixed up have left the Band confirming
    /// everything and answering nothing, for minutes.
    private struct Guest {
        let since: Date
        /// When the Band last had something to say that was not for us.
        var heardAt: Date
        /// The Band has let it in.
        var isIn = false
    }
    /// Seconds of silence after its login, and the longest it gets for everything.
    private static let guestQuiet = 1.5, guestLimit = 8.0
    /// The same once two came within `strayMemory` and never got in, and when nobody else has been heard on this link.
    private static let strayLimit = 3.0, strayMemory = 120.0
    /// A question that the Band always answers: since when it has it, and how long the answer may take.
    private struct Question { var confirmedAt: Date?; var limit: Double }
    /// A login that does not last this long has not helped.
    private static let relapse = 60.0
    /// Until the session is asked for again.
    private static let openLimit = 2.5
    private struct Upload { let bytes: Bytes; var parts = 0; var movedAt: Date }
    /// Seconds without any sign of life from an installation.
    private static let installLimit = 30.0

    private let write: (Data) -> Void
    private let event: (BandEvent) -> Void
    private let log: (String) -> Void
    private let candidates: [Bytes]
    private let newNonce: () -> Bytes
    private let clock: () -> Date
    private let policy: TransportPolicy
    public let trace: LatencyTrace?
    private var now: Date { clock() }
    /// True while the phone still has bytes waiting for the radio; the Band cannot have answered them.
    public var radioBusy: () -> Bool = { false }

    private var phase = Phase.idle
    private var openedAt = Date.distantPast
    private var openTries = 0
    /// Openings of ours that the Band has not answered yet: any other answer is for somebody else.
    private var opens = 0
    private var guest: Guest?
    private var strays: [Date] = []
    /// Another app has been heard on this link.
    private var hasCompany = false
    /// What the last logins were asked with: a late answer to one of these is no sign of another app.
    private var nonces: [Bytes] = []
    /// Our proof was on its way when we made way: the next word about a login is about ours.
    private var owesUs = false
    /// How long to listen when nobody has come.
    private var listenUntil = Date.distantPast
    /// Whether to go in when the wait is over. After `taken` only `reclaim` says so.
    private var wantsIn = true
    private var question: Question?
    private var mutedAt = Date.distantPast
    private var decoder = FrameDecoder()
    private var pipe: BandPipe
    private var keys: BandKeys?
    private var login: Login?
    /// Commands that came up during a login; the keys change when it ends.
    private var held: [BandPipe.Packet] = []
    private var maxPacket = 4096
    private var lastReceived: UInt8?
    private var unreadable = 0
    private var isTaken = false
    private var nextTraceID = 0

    private var fingerprints: [String: Bytes] = [:]
    private var upload: Upload?
    /// The app that has been told to go, since when, and when to look for it next.
    private var removing: (package: String, since: Date, lookAt: Date)?
    private static let removeLimit = 6.0
    /// The first list of apps after the login, since when it is awaited, and how often it has been asked for.
    /// No app can be opened without it. It takes a Band half a second at most.
    private var listing: (since: Date, asks: Int)?
    private static let listLimit = 2.0, listAsks = 3
    /// This Band has listed its apps before. When it does not, the link is at fault; another Band may simply know no apps.
    public var listsApps = false
    /// Bytes from the Band so far.
    private var received = 0
    public private(set) var tally = LinkTally()
    /// When the Band last said something to us that could be read.
    public private(set) var heardAt = Date.distantPast
    /// One of the keys has opened this Band a moment ago: a proof that fits none of them is meant for another app.
    public var trustsKeys = false

    public private(set) var isReady = false
    public private(set) var linkStats = LinkStats()
    /// The pairing key this Band accepted.
    public private(set) var key: Bytes?
    /// Logging in, or shut out by another app. Commands wait until that is over.
    public var isHeld: Bool { login != nil || isTaken }
    /// Messages still on their way.
    public var backlog: Int { pipe.backlog + held.count }
    public var backlogBytes: Int { pipe.backlogBytes }
    /// Called when the Band has confirmed something and the link can carry more.
    public var onRoom: () -> Void = {}
    /// The link can take another piece of a picture.
    public var hasRoom: Bool { isReady && !isHeld && upload == nil && pipe.patientBacklog < policy.pictures }

    /// `keys`: every pairing key that might fit. The Band's answer shows which one does.
    public init?(keys: [Bytes], nonce: (() -> Bytes)? = nil, clock: @escaping () -> Date = Date.init, write: @escaping (Data) -> Void,
                 event: @escaping (BandEvent) -> Void, log: @escaping (String) -> Void = { _ in },
                 policy: TransportPolicy = TransportPolicy(), trace: LatencyTrace? = nil) {
        candidates = keys.filter { $0.count == 16 }
        guard !candidates.isEmpty else { return nil }
        self.clock = clock
        self.policy = policy
        self.trace = trace
        self.pipe = BandPipe(window: policy.window)
        self.write = write
        self.event = event
        self.log = log
        newNonce = nonce ?? { (0..<16).map { _ in UInt8.random(in: 0...255) } }
    }

    /// `listening`: seconds to wait for other apps first. When a lost link comes back they all log in again, Mi Fitness within half a second.
    public func start(listening: Double = 0) {
        guard phase == .idle else { return }
        record(kind: "session", stage: "start")
        guard listening > 0 else { return enter() }
        phase = .waiting
        listenUntil = now.addingTimeInterval(listening)
    }
    /// Opens the session, which starts the numbering at 0 for everybody. The login follows.
    private func enter() {
        guest = nil
        question = nil
        // What was meant for the other app does not count against us.
        unreadable = 0
        held = leftovers() + held
        pipe = BandPipe(window: policy.window)
        phase = .opening
        openTries = 1
        opens = 0
        sendOpen()
    }
    /// What has not arrived for certain. It goes again after the next login; the messages of the login itself do not.
    private func leftovers() -> [BandPipe.Packet] { pipe.empty().filter { $0.encrypted || $0.channel == .bulk } }
    private func sendOpen() {
        openedAt = now
        opens += 1
        // Request, version 1.0.0, max packet 64512, window 32, timeout 10 s.
        send(Frame(kind: .session, sequence: 0, payload: [
            1, 1, 3, 0, 1, 0, 0, 2, 2, 0, 0x00, 0xfc, 3, 2, 0, 0x20, 0, 4, 2, 0, 0x10, 0x27,
        ]))
    }
    private func send(_ frame: Frame) { write(Data(frame.encoded)) }

    private func fail(_ reason: BandFailure) {
        guard phase != .closed else { return }
        phase = .closed
        isReady = false
        login = nil
        guest = nil
        log("Hỏng: \(reason), vòng đã gửi \(received) byte")
        event(.failed(reason))
    }

    public func tick() {
        switch phase {
        case .idle, .closed: return
        case .waiting: tickGuest()
        case .opening:
            guard now.timeIntervalSince(openedAt) >= Self.openLimit else { return }
            guard openTries < 4 else { return fail(.noAnswer) }
            openTries += 1
            sendOpen()
        case .open:
            tickLogin()
            guard phase == .open else { return }
            guard let result = pipe.tick(now, radioBusy: radioBusy()) else { return fail(.lost) }
            carry(result)
            tickQuestion()
            guard phase == .open else { return }
            tickApps()
        }
    }

    // MARK: Other apps on the link

    /// Another app is logging in, or has just done so: stay silent until it is through. `isIn`: the Band has let it in.
    private func makeWay(isIn: Bool) {
        let interrupted = login
        login = nil
        question = nil
        hasCompany = true
        if phase != .waiting {
            phase = .waiting
            held = leftovers() + held
            owesUs = interrupted?.keys != nil && interrupted?.pauseUntil == nil
        }
        if guest == nil { guest = Guest(since: now, heardAt: now) }
        guest?.heardAt = now
        guest?.isIn = isIn
        // Nothing to take before the first login: that one just starts again.
        let isNews = isReady && (!isTaken || interrupted != nil)
        if isNews { (isTaken, wantsIn) = (true, false) }
        if interrupted?.reason == .register { event(.registered(false)) }
        if isNews { event(.taken) }
    }
    /// The Band has spoken, but not to us.
    private func overheard() {
        guard phase == .waiting else { return }
        // Whoever gets confirmations and sealed messages is in.
        if guest == nil { guest = Guest(since: now, heardAt: now, isIn: true) }
        guest?.heardAt = now
    }
    private func tickGuest() {
        guard let g = guest else {
            if wantsIn, now >= listenUntil { enter() }
            return
        }
        let waited = now.timeIntervalSince(g.since)
        strays.removeAll { now.timeIntervalSince($0) > Self.strayMemory }
        let limit = hasCompany && strays.count < 2 ? Self.guestLimit : Self.strayLimit
        guard g.isIn && now.timeIntervalSince(g.heardAt) >= Self.guestQuiet || waited >= limit else { return }
        guest = nil
        if g.isIn { strays = [] } else { strays.append(now) }
        guard wantsIn else { return }
        log((g.isIn ? "App khác đã xong" : "App khác chưa đăng nhập xong") + String(format: ", vào lại sau %.1f s", waited))
        enter()
    }

    /// Asks for something that the Band always tells. `mute` follows when it only confirms the question. `limit`: seconds for the answer.
    public func check(within limit: Double = 2) {
        guard isReady, !isHeld else { return }
        if let q = question { question?.limit = max(q.limit, limit) } else { askForBattery(urgent: true, within: limit) }
    }
    private func askForBattery(urgent: Bool = false, within limit: Double = 2) {
        question = question ?? Question(limit: limit)
        command(2, 1, urgent: urgent, kind: "question")
    }
    private func tickQuestion() {
        // An installation keeps the Band busy.
        guard let q = question, let at = q.confirmedAt, now.timeIntervalSince(at) >= q.limit, isReady, !isHeld, upload == nil else { return }
        let again = now.timeIntervalSince(mutedAt) < Self.relapse
        mutedAt = now
        tally.mutes += 1
        log(again ? "Vòng lại xác nhận mà không trả lời, chờ app khác đăng nhập xong" : "Vòng xác nhận mà không trả lời, đăng nhập lại")
        isTaken = true
        wantsIn = true
        event(.mute)
        guard again else { return enter() }
        // The last login did not last: somebody else is still trying to get in, and has to first.
        phase = .waiting
        held = leftovers() + held
        guest = Guest(since: now, heardAt: now)
    }

    // MARK: Sending

    private func command(_ type: Int, _ subtype: Int, urgent: Bool = false, traceID: String? = nil,
                         kind: String = "command", coalesceKey: String? = nil,
                         deadline: TimeInterval? = nil,
                         _ body: ((inout Proto) -> Void)? = nil) {
        let message = Proto.build {
            $0.int(1, type)
            $0.int(2, subtype)
            body?(&$0)
        }
        // Everything after the login is encrypted; the login itself cannot be.
        let packet = BandPipe.Packet(channel: .command, body: message, encrypted: type != 1, urgent: urgent,
                                     coalesceKey: coalesceKey,
                                     expiresAt: deadline.map { now.addingTimeInterval($0) }, traceID: traceID, kind: kind)
        if packet.encrypted, login != nil || isTaken || keys == nil { held.append(packet) } else { carry(pipe.add(packet, now)) }
    }
    private func carry(_ r: BandPipe.Result) {
        for packet in r.dropped {
            linkStats.removed()
            record(packet: packet, stage: "expired", detail: "deadline")
        }
        for (sequence, packet) in r.send {
            // Sealed only now, so that a repeat after a new login uses the new key.
            let body = packet.encrypted ? keys?.seal(packet.body) ?? [] : packet.body
            send(Frame(kind: .data, sequence: sequence, payload: [packet.channel.rawValue, packet.encrypted ? 2 : 1] + body))
            let repeated = packet.sends > 1
            linkStats.sent(bytes: packet.body.count, at: now, queuedAt: packet.queuedAt)
            if repeated { linkStats.retried() }
            record(packet: packet, stage: repeated ? "retry" : "ble_write", sequence: sequence,
                   bytes: packet.body.count, retry: packet.sends - 1)
        }
        for packet in r.arrived {
            if packet.kind == "question", question?.confirmedAt == nil { question?.confirmedAt = now }
            let rtt = packet.sentAt.map { now.timeIntervalSince($0) }
            linkStats.acknowledged(bytes: packet.body.count, rtt: rtt ?? 0)
            record(packet: packet, stage: "ack", bytes: packet.body.count, rtt: rtt)
            if let part = packet.part, let parts = upload?.parts, parts > 0 {
                upload?.movedAt = now
                event(.installProgress(Double(part) / Double(parts)))
            }
        }
    }

    // MARK: Receiving

    public func receive(_ data: Data) {
        received += data.count
        record(kind: "link", stage: "receive", bytes: data.count, detail: "notification")
        for frame in decoder.push(Bytes(data)) where [.waiting, .opening, .open].contains(phase) {
            tally.frames += 1
            switch frame.kind {
            case .ack:
                if phase == .open { carry(pipe.confirmed(frame.sequence, now)) } else { overheard() }
                if hasRoom { onRoom() }
            case .nack: if phase == .open { carry(pipe.wanted(frame.sequence, now)) } else { overheard() }
            case .session: opened(frame.payload)
            case .data:
                send(Frame(kind: .ack, sequence: frame.sequence, payload: []))
                // A lost confirmation makes the Band repeat itself; do not act on the same message twice.
                if let last = lastReceived, last &- frame.sequence < 32 { tally.repeats += 1; continue }
                lastReceived = frame.sequence
                deliver(frame.payload)
            }
        }
    }

    private func opened(_ payload: Bytes) {
        guard payload.first == 2 else { return }
        lastReceived = nil
        let isOurs = opens > 0 && now.timeIntervalSince(openedAt) <= Self.openLimit + 0.5
        opens = max(opens - 1, 0)
        guard isOurs else {
            tally.openings += 1
            log("App khác mở lại phiên")
            return makeWay(isIn: false)
        }
        // Asked twice, answered twice.
        if phase == .open { return carry(pipe.restarted(now)) }
        guard phase == .opening else { return overheard() }
        var i = 1
        while i + 3 <= payload.count {
            let size = Int(payload[i + 1]) | Int(payload[i + 2]) << 8
            let start = i + 3
            guard start + size <= payload.count else { break }
            if size == 2, payload[i] == 2 {
                let value = Int(payload[start]) | Int(payload[start + 1]) << 8
                if value >= 256 { maxPacket = value }
            }
            i = start + size
        }
        phase = .open
        record(kind: "session", stage: "open", bytes: payload.count)
        logIn(isReady ? .reclaim : .first, [1])
    }

    private func deliver(_ payload: Bytes) {
        guard payload.count >= 2, payload[0] & 15 == BandPipe.Packet.Channel.command.rawValue else { return }
        let body = Bytes(payload[2...])
        guard let message = read(body, encrypted: payload[1] == 2), let type = message.int(1) else {
            // Sealed with a key we do not have: another app has logged in.
            tally.unreadable += 1
            guard phase == .open else { return overheard() }
            unreadable += 1
            if unreadable == 3, login == nil, isReady { lose() }
            return
        }
        unreadable = 0
        let subtype = message.int(2) ?? 0
        if type == 1 {
            if let login, login.pauseUntil == nil { return authenticate(subtype, message) }
            // Not our login. From the Band's question on, only the one who has asked can finish it.
            if subtype == 26 {
                guard let proof = Proof(message), !nonces.contains(where: { fitting(proof, $0) != nil }) else { return overheard() }
                visited("App khác bắt đầu đăng nhập")
            } else if subtype == 27 {
                if owesUs { owesUs = false; return overheard() }
                lose(isIn: isAccepted(message))
            }
            return
        }
        heardAt = now
        question = nil
        switch (type, subtype) {
        case (2, 1):
            guard let battery = message.message(4)?.message(2)?.message(1) else { return }
            if let level = battery.int(1) { event(.battery(level)) }
            if let state = battery.int(2) { event(.charging(state == 1)) }
        // On and off the charger, unasked.
        case (2, 79):
            if let state = message.message(4)?.message(49)?.int(1) { event(.charging(state == 1)) }
            if isReady { askForBattery() }
        case (2, 2):
            guard let device = message.message(4)?.message(3) else { return }
            if let model = device.text(4) { event(.model(model)) }
            if let firmware = device.text(2) { event(.firmware(firmware)) }
        case (2, 62):
            if let s = message.message(4)?.message(44), let used = s.int(1), let total = s.int(2), total > 0, used <= total { event(.storage(used: used, total: total)) }
        case (2, 22):
            if let setting = message.message(4)?.data(11) { event(.quiet(setting)) } else {
                log("Vòng trả lời lạ khi hỏi Không làm phiền: " + message.outline)
            }
        case (2, 23): if let setting = message.message(4)?.data(11) { event(.quietChanged(setting)) }
        case (20, 0): listApps(message)
        case (20, 1): installAnswer(message.message(22)?.message(3)?.int(1) ?? 0)
        case (20, 2):
            if upload != nil { upload = nil; event(.installed) }
            refreshApps()
            refreshStatus()
        case (20, 6):
            guard let app = message.message(22)?.message(5), let package = app.text(1) else { return }
            remember(package, app.data(2))
            // The app on the Band only talks to a phone app that says it is there.
            tellPresence(package, here: true)
            event(.appOpened(package))
        case (20, 9):
            guard let m = message.message(22)?.message(9), let package = m.message(1)?.text(1) else { return }
            remember(package, m.message(1)?.data(2))
            event(.appMessage(package, m.data(2) ?? []))
        case (22, 0): uploadAnswer(message)
        default: break
        }
    }
    private func read(_ body: Bytes, encrypted: Bool) -> ProtoReader? {
        guard encrypted else { return ProtoReader(body) }
        // Around the end of a login the Band may already be using the new key.
        for keys in [keys, login?.keys].compactMap({ $0 }) {
            if let m = ProtoReader(keys.open(body)), let type = m.int(1), (1...64).contains(type), m.int(2).map({ (0...255).contains($0) }) ?? true { return m }
        }
        return nil
    }

    // MARK: Login

    /// Makes the Band list the apps of this phone, which some models need before a watch app may open.
    /// Logs in twice on the same link: once as Android, once as iPhone.
    public func register() {
        guard isReady else { return }
        guard !isHeld else { return event(.registered(false)) }
        logIn(.register, [0, 1])
    }
    /// Takes the link back after `taken`, as soon as the other app is through.
    public func reclaim() {
        guard isTaken, phase == .waiting else { return }
        wantsIn = true
        if guest == nil { enter() }
    }
    private func lose(isIn: Bool = true) {
        if isIn { log("App khác đã đăng nhập trên kết nối này") }
        makeWay(isIn: isIn)
    }
    private func visited(_ how: String) {
        tally.logins += 1
        log(how)
        makeWay(isIn: false)
    }

    private func logIn(_ reason: Login.Reason, _ kinds: [Int]) {
        login = Login(reason: reason, kinds: kinds, tries: Self.loginTries, since: now)
        sendNonce()
    }
    private func sendNonce() {
        let nonce = newNonce()
        nonces = (nonces + [nonce]).suffix(6)
        login?.nonce = nonce
        login?.keys = nil
        login?.since = now
        login?.pauseUntil = nil
        command(1, 26, urgent: true) { $0.message(3) { $0.message(30) { $0.data(1, nonce) } } }
    }
    private func tickLogin() {
        guard let l = login else { return }
        if let pause = l.pauseUntil {
            if now >= pause { sendNonce() }
        } else if now.timeIntervalSince(l.since) >= Self.loginLimit { loginMissed() }
    }
    private func loginMissed() {
        guard var l = login else { return }
        l.tries -= 1
        login = l
        log("Đăng nhập \(l.kinds.first ?? -1) chưa được, còn \(l.tries) lần")
        if l.tries > 0 { return sendNonce() }
        login = nil
        switch l.reason {
        case .first: fail(l.wrongProof ? .keyRejected : .noAnswer)
        case .register:
            release()
            event(.registered(false))
        case .reclaim: fail(.busy)
        }
    }

    /// What the Band shows to prove that it knows the pairing key.
    private struct Proof {
        let nonce: Bytes, mac: Bytes
        init?(_ message: ProtoReader) {
            guard let p = message.message(3)?.message(31), let nonce = p.data(1), nonce.count == 16, let mac = p.data(2) else { return nil }
            (self.nonce, self.mac) = (nonce, mac)
        }
    }
    /// The pairing key with which this proof answers the question `nonce`.
    private func fitting(_ proof: Proof, _ nonce: Bytes) -> (key: Bytes, keys: BandKeys)? {
        (key.map { [$0] } ?? candidates).lazy.map { (key: $0, keys: BandKeys(pairingKey: $0, phoneNonce: nonce, bandNonce: proof.nonce)) }
            .first { BandCrypto.hmac($0.keys.fromBand, proof.nonce + nonce) == proof.mac }
    }
    private func authenticate(_ subtype: Int, _ message: ProtoReader) {
        guard let l = login else { return }
        switch subtype {
        case 26:
            guard let proof = Proof(message) else { return }
            guard let match = fitting(proof, l.nonce) else {
                if nonces.contains(where: { fitting(proof, $0) != nil }) { return }
                if key != nil || trustsKeys { return visited("App khác đang đăng nhập cùng lúc") }
                // Either no key fits, or this answers another app that is logging in right now
                // and ours is about to follow.
                guard l.keys == nil else { return }
                login?.wrongProof = true
                login?.since = min(l.since, now.addingTimeInterval(0.7 - Self.loginLimit))
                return
            }
            guard l.keys == nil else { return }
            key = match.key
            let keys = match.keys
            login?.keys = keys
            let phone = Proto.build {
                $0.int(1, l.kinds[0])
                $0.text(3, "iPhone")
                $0.int(4, 0xffff_ffff)
            }
            let sealed = BandCrypto.ccmSeal(key: keys.toBand, nonce: keys.toBandNonce + Bytes(repeating: 0, count: 8), phone)
            command(1, 27, urgent: true) {
                $0.message(3) { $0.message(32) {
                    $0.data(1, BandCrypto.hmac(keys.toBand, l.nonce + proof.nonce))
                    $0.data(2, sealed)
                } }
            }
        case 27:
            guard let new = l.keys else { return lose(isIn: isAccepted(message)) }
            guard isAccepted(message) else {
                login?.wrongProof = true
                return loginMissed()
            }
            keys = new
            owesUs = false
            login?.kinds.removeFirst()
            if l.kinds.count > 1 {
                login?.tries = Self.loginTries
                login?.pauseUntil = now.addingTimeInterval(1)
                return
            }
            login = nil
            release()
            switch l.reason {
            case .first:
                isReady = true
                record(kind: "session", stage: "ready")
                event(.ready)
                command(2, 2)
                listing = (now, 1)
                refreshApps()
                refreshStatus()
            case .register: event(.registered(true))
            case .reclaim:
                event(.reclaimed)
                // What has let us in may have been the answer to somebody else.
                check()
                // The Band could not read the question while the link was another app's.
                if listing != nil {
                    listing = (now, 1)
                    refreshApps()
                }
            }
        default: break
        }
    }
    private func isAccepted(_ message: ProtoReader) -> Bool { message.int(100) ?? 0 == 0 }
    private func release() {
        isTaken = false
        unreadable = 0
        let waiting = held
        held = []
        for packet in waiting {
            // A warning for a turn that has been taken in the meantime.
            if let end = packet.expiresAt, end <= now { carry(BandPipe.Result(dropped: [packet])) } else { carry(pipe.add(packet, now)) }
        }
    }

    // MARK: Features

    /// A normal notification. Works on every Band without installing anything. `deadline` as for `message`.
    public func notify(id: Int, title: String, body: String, appName: String, package: String, timestamp: String, deadline: TimeInterval? = nil) {
        guard isReady else { return }
        command(7, 0, urgent: true, deadline: deadline) { $0.message(9) { $0.message(3) { $0.message(1) {
            $0.text(1, package)
            $0.text(2, appName)
            $0.text(3, title)
            $0.text(4, "")
            $0.text(5, body)
            $0.text(6, timestamp)
            $0.int(7, id)
        } } } }
    }
    public func dismiss(id: Int, package: String) {
        guard isReady else { return }
        command(7, 1, urgent: true) { $0.message(9) { $0.message(4) { $0.message(1) { $0.int(1, id); $0.text(2, package) } } } }
    }

    /// Do-not-disturb on the Band.
    public func perform(_ step: BandQuiet.Step) {
        guard isReady else { return }
        switch step {
        case .ask: command(2, 22, urgent: true)
        case .set(let setting): command(2, 23, urgent: true) { $0.message(4) { $0.data(11, setting) } }
        }
    }

    public func refreshApps() { if isReady { command(20, 0) } }
    /// Battery and storage.
    public func refreshStatus() {
        guard isReady else { return }
        askForBattery()
        command(2, 62)
    }
    /// Deletes an app from the Band. `removed` tells how it went.
    public func remove(_ package: String) {
        guard removing == nil, let app = reference(package) else { return event(.removed(package, false)) }
        removing = (package, now, now.addingTimeInterval(1))
        command(20, 3) { $0.message(22) { $0.message(5, app) } }
    }
    private func tickApps() {
        tickListing()
        if let r = removing, now >= r.lookAt {
            // The list says whether it is really gone.
            removing?.lookAt = now.addingTimeInterval(2)
            if now.timeIntervalSince(r.since) < Self.removeLimit { refreshApps() } else {
                removing = nil
                event(.removed(r.package, false))
            }
        }
        if let u = upload, now.timeIntervalSince(u.movedAt) > Self.installLimit {
            upload = nil
            event(.installFailed(.noAnswer))
        }
    }

    /// Two apps on one link number their messages alike: the Band can take our question for one it has had already.
    private func tickListing() {
        guard let l = listing else { return }
        if isHeld || upload != nil { return listing = (now, l.asks) }
        guard now.timeIntervalSince(l.since) >= Self.listLimit else { return }
        guard l.asks < Self.listAsks else {
            listing = nil
            if listsApps { fail(.noAnswer) }
            return
        }
        log("Vòng chưa gửi danh sách app, hỏi lại")
        listing = (now, l.asks + 1)
        refreshApps()
    }
    private func listApps(_ message: ProtoReader) {
        listing = nil
        let apps = (message.message(22)?.message(1)?.messages(1) ?? []).compactMap { a -> BandApp? in
            guard let package = a.text(1) else { return nil }
            return BandApp(package: package, fingerprint: a.data(2) ?? [], version: a.int(3) ?? 0, name: a.text(5) ?? "")
        }
        fingerprints = Dictionary(apps.map { ($0.package, $0.fingerprint) }, uniquingKeysWith: { $1 })
        event(.apps(apps))
        if let r = removing, fingerprints[r.package] == nil {
            removing = nil
            event(.removed(r.package, true))
            refreshStatus()
        }
    }
    private func remember(_ package: String, _ fingerprint: Bytes?) {
        if let fingerprint, !fingerprint.isEmpty { fingerprints[package] = fingerprint }
    }

    private func reference(_ package: String) -> ((inout Proto) -> Void)? {
        guard isReady, let sha = fingerprints[package] else { return nil }
        return { $0.text(1, package); $0.data(2, sha) }
    }
    /// false when the app is not installed on the Band.
    @discardableResult public func open(_ package: String) -> Bool {
        guard let app = reference(package) else { return false }
        command(20, 4, urgent: true) { $0.message(22) { $0.message(6) { $0.message(1, app); $0.text(2, "") } } }
        return true
    }
    /// `urgent` messages overtake map pictures that are still waiting. Of those with the same `coalesceKey` only the newest is sent.
    /// `deadline`: seconds after which the message is no longer worth sending.
    public func message(_ package: String, _ payload: Bytes, urgent: Bool = true, kind: String = "app", coalesceKey: String? = nil, deadline: TimeInterval? = nil) {
        guard let app = reference(package) else { return }
        let traceID = makeTraceID()
        if let coalesceKey { takeBack(coalesceKey) }
        command(20, 8, urgent: urgent, traceID: traceID, kind: kind, coalesceKey: coalesceKey, deadline: deadline) {
            $0.message(22) { $0.message(9) { $0.message(1, app); $0.data(2, payload) } }
        }
        record(traceID: traceID, kind: kind, stage: "app_enqueue", bytes: payload.count, queueDepth: backlog)
    }
    /// A message with this key has left the phone, but the Band has not confirmed it yet.
    public func isUnderway(_ coalesceKey: String) -> Bool { pipe.isUnderway(coalesceKey) }
    /// True when a message with this key was still waiting. The Band will never get it.
    @discardableResult public func takeBack(_ coalesceKey: String) -> Bool {
        let before = held.count
        held.removeAll { $0.coalesceKey == coalesceKey }
        return pipe.takeBack(coalesceKey) || held.count < before
    }
    /// Forgets the pieces of pictures that have not left yet: the map they are for is out of date.
    public func dropPictures() {
        held.removeAll { $0.kind == RideLink.picture }
        pipe.dropWaiting { $0.kind == RideLink.picture }
    }
    /// Tells the app on the Band whether its phone app is there.
    public func tellPresence(_ package: String, here: Bool) {
        guard let app = reference(package) else { return }
        command(20, 7, urgent: true) { $0.message(22) { $0.message(8) { $0.message(1, app); $0.int(2, here ? 1 : 2) } } }
    }

    /// What the page says about its drawing, for the trace.
    public func recordRenderer(draw: Int, total: Int, queueDepth: Int = 0,
                               watchSequence: Int? = nil, stale: Int = 0, sourceAge: Int = 0) {
        linkStats.renderer(draw: draw, total: total)
        record(sequence: watchSequence, kind: "renderer", stage: "receipt", bytes: 0, queueDepth: queueDepth,
               detail: "draw=\(draw),total=\(total),stale=\(stale),age=\(sourceAge)")
    }

    /// Sets the observed GATT write size. iOS chooses the connection interval separately.
    public func setMTU(_ value: Int) {
        linkStats.setMTU(value)
        record(kind: "link", stage: "mtu", detail: String(value))
    }

    public func install(package: String, version: Int, bytes: Bytes) {
        guard isReady, upload == nil else { return }
        // Quick apps are zip archives.
        guard bytes.starts(with: [0x50, 0x4b]), bytes.count < 2_000_000 else { return event(.installFailed(.badPackage)) }
        upload = Upload(bytes: bytes, movedAt: now)
        command(20, 1) { $0.message(22) { $0.message(2) {
            $0.text(1, package)
            $0.int(2, version)
            $0.int(3, bytes.count)
        } } }
    }
    private func installAnswer(_ status: Int) {
        guard let upload, upload.parts == 0 else { return }
        guard status == 0 else {
            self.upload = nil
            return event(.installFailed(.installRejected(status)))
        }
        command(22, 0) { $0.message(24) { $0.message(1) {
            $0.int(1, 64)
            $0.data(2, BandCrypto.md5(upload.bytes))
            $0.int(3, upload.bytes.count)
        } } }
    }
    private func uploadAnswer(_ message: ProtoReader) {
        guard let current = upload, current.parts == 0, let answer = message.message(24)?.message(2) else { return }
        let status = answer.int(2) ?? 0
        let resume = answer.int(4) ?? 0
        guard status == 0, (0...current.bytes.count).contains(resume) else {
            upload = nil
            return event(.installFailed(.installRejected(status)))
        }
        func little(_ value: Int, _ count: Int) -> Bytes { (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        var body: Bytes = [0, 64] + BandCrypto.md5(current.bytes) + little(current.bytes.count, 4) + Bytes(current.bytes[resume...])
        body += little(Int(Frame.crc32(body)), 4)
        // Room for the part header, the channel header and the frame header inside one Band packet.
        let size = max(min(answer.int(5) ?? 2048, maxPacket - 16), 64) - 4
        let parts = (body.count + size - 1) / size
        upload?.parts = parts
        upload?.movedAt = now
        for part in 1...parts {
            let slice = body[((part - 1) * size)..<min(part * size, body.count)]
            carry(pipe.add(BandPipe.Packet(channel: .bulk, body: little(parts, 2) + little(part, 2) + Bytes(slice),
                                           part: part, kind: "install"), now))
        }
    }

    private func makeTraceID() -> String {
        nextTraceID += 1
        return "\(trace?.sessionID ?? "session")-\(nextTraceID)"
    }

    private func record(packet: BandPipe.Packet, stage: String, sequence: UInt8? = nil,
                        bytes: Int = 0, rtt: TimeInterval? = nil, retry: Int = 0,
                        detail: String? = nil) {
        record(traceID: packet.traceID, sequence: sequence.map(Int.init), kind: packet.kind ?? "packet",
               stage: stage, bytes: bytes, queueDepth: backlog,
               rttMilliseconds: rtt.map { $0 * 1000 }, retry: retry, detail: detail)
    }

    private func record(traceID: String? = nil, sequence: Int? = nil, kind: String, stage: String,
                        bytes: Int = 0, queueDepth: Int = 0, rttMilliseconds: Double? = nil,
                        retry: Int = 0, detail: String? = nil) {
        trace?.record(traceID: traceID ?? UUID().uuidString, sequence: sequence, kind: kind,
                      stage: stage, bytes: bytes, queueDepth: queueDepth,
                      rttMilliseconds: rttMilliseconds, retry: retry, detail: detail)
    }
}
