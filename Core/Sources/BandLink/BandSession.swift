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
    case apps([BandApp])
    /// The app on the Band asks for its phone app; it has been told we are here.
    case appOpened(String)
    case appMessage(String, Bytes)
    /// Another app, most likely Mi Fitness, has logged in on this link. Our messages are unreadable until `reclaim`.
    case taken
    case reclaimed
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
    private static let loginLimit = 3.0
    private static let loginTries = 5
    private enum Phase { case idle, opening, open, closed }
    private struct Upload { let bytes: Bytes; var parts = 0; var movedAt: Date }
    /// Seconds without any sign of life from an installation.
    private static let installLimit = 30.0

    private let write: (Data) -> Void
    private let event: (BandEvent) -> Void
    private let log: (String) -> Void
    private let candidates: [Bytes]
    private let newNonce: () -> Bytes
    private let clock: () -> Date
    private var policy: TransportPolicy
    public let trace: LatencyTrace?
    private var now: Date { clock() }
    /// True while the phone still has bytes waiting for the radio; the Band cannot have answered them.
    public var radioBusy: () -> Bool = { false }

    private var phase = Phase.idle
    private var openedAt = Date.distantPast
    private var openTries = 0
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

    public private(set) var isReady = false
    public private(set) var linkStats = LinkStats()
    /// The pairing key this Band accepted.
    public private(set) var key: Bytes?
    /// Logging in, or shut out by another app. Commands wait until that is over.
    public var isHeld: Bool { login != nil || isTaken }
    /// Messages still on their way.
    public var backlog: Int { pipe.backlog + held.count }
    public var backlogBytes: Int { pipe.backlogBytes }
    /// Current deadline for a position update after renderer feedback.
    public var positionDeadline: TimeInterval { policy.positionDeadline }
    /// The same without what can wait, such as map pictures.
    public var urgentBacklog: Int { pipe.urgentBacklog + held.filter(\.urgent).count }
    /// Called when the Band has confirmed something and the link can carry more.
    public var onRoom: () -> Void = {}
    public var hasRoom: Bool { isReady && !isHeld && upload == nil && backlog < 2 }

    /// `keys`: every pairing key that might fit. The Band's answer shows which one does.
    public init?(keys: [Bytes], nonce: (() -> Bytes)? = nil, clock: @escaping () -> Date = Date.init, write: @escaping (Data) -> Void,
                 event: @escaping (BandEvent) -> Void, log: @escaping (String) -> Void = { _ in },
                 policy: TransportPolicy = .default, trace: LatencyTrace? = nil) {
        candidates = keys.filter { $0.count == 16 }
        guard !candidates.isEmpty else { return nil }
        self.clock = clock
        self.policy = policy
        self.trace = trace
        self.pipe = BandPipe(policy: policy)
        self.write = write
        self.event = event
        self.log = log
        newNonce = nonce ?? { (0..<16).map { _ in UInt8.random(in: 0...255) } }
    }

    public func start() {
        guard phase == .idle else { return }
        phase = .opening
        openedAt = now
        openTries = 1
        record(kind: "session", stage: "start")
        sendOpen()
    }
    private func sendOpen() {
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
        log("Hỏng: \(reason), vòng đã gửi \(received) byte")
        event(.failed(reason))
    }

    public func tick() {
        switch phase {
        case .idle, .closed: return
        case .opening:
            guard now.timeIntervalSince(openedAt) >= 2.5 else { return }
            guard openTries < 4 else { return fail(.noAnswer) }
            openTries += 1
            openedAt = now
            sendOpen()
        case .open:
            tickLogin()
            guard phase == .open else { return }
            guard let result = pipe.tick(now, radioBusy: radioBusy()) else { return fail(.lost) }
            carry(result)
            tickApps()
        }
    }

    // MARK: Sending

    private func command(_ type: Int, _ subtype: Int, urgent: Bool = false, traceID: String? = nil,
                         kind: String = "command", coalesceKey: String? = nil,
                         deadline: TimeInterval? = nil, usesUrgentReserve: Bool = false,
                         _ body: ((inout Proto) -> Void)? = nil) {
        let message = Proto.build {
            $0.int(1, type)
            $0.int(2, subtype)
            body?(&$0)
        }
        // Everything after the login is encrypted; the login itself cannot be.
        let packet = BandPipe.Packet(channel: .command, body: message, encrypted: type != 1, urgent: urgent,
                                     coalesceKey: coalesceKey,
                                     expiresAt: deadline.map { now.addingTimeInterval($0) },
                                     usesUrgentReserve: usesUrgentReserve,
                                     traceID: traceID, kind: kind)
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
            let repeated = packet.sentAt != packet.queuedAt && packet.sentAt != nil
            linkStats.sent(bytes: packet.body.count, at: now, queuedAt: packet.queuedAt)
            if repeated { linkStats.retried() }
            record(packet: packet, stage: repeated ? "retry" : "ble_write", sequence: sequence,
                   bytes: packet.body.count, retry: repeated ? 1 : 0)
        }
        for packet in r.arrived {
            let rtt = packet.sentAt.map { now.timeIntervalSince($0) }
            linkStats.acknowledged(bytes: packet.body.count, rtt: rtt ?? 0, at: now,
                                   sentAt: packet.sentAt, queuedAt: packet.queuedAt)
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
        for frame in decoder.push(Bytes(data)) where phase == .opening || phase == .open {
            switch frame.kind {
            case .ack:
                if phase == .open { carry(pipe.confirmed(frame.sequence, now)) }
                if hasRoom { onRoom() }
            case .nack: if phase == .open { carry(pipe.wanted(frame.sequence, now)) }
            case .session: opened(frame.payload)
            case .data:
                send(Frame(kind: .ack, sequence: frame.sequence, payload: []))
                // A lost confirmation makes the Band repeat itself; do not act on the same message twice.
                if let last = lastReceived, last &- frame.sequence < 32 { continue }
                lastReceived = frame.sequence
                deliver(frame.payload)
            }
        }
    }

    private func opened(_ payload: Bytes) {
        guard payload.first == 2 else { return }
        lastReceived = nil
        if phase == .open {
            log("App khác mở lại phiên")
            return carry(pipe.restarted(now))
        }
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
        logIn(.first, [1])
    }

    private func deliver(_ payload: Bytes) {
        guard payload.count >= 2, payload[0] & 15 == BandPipe.Packet.Channel.command.rawValue else { return }
        let body = Bytes(payload[2...])
        guard let message = read(body, encrypted: payload[1] == 2), let type = message.int(1) else {
            // Sealed with a key we do not have: another app has logged in.
            unreadable += 1
            if unreadable == 3, login == nil { lose() }
            return
        }
        unreadable = 0
        let subtype = message.int(2) ?? 0
        if type == 1 {
            if login != nil { authenticate(subtype, message) } else if subtype == 27 { lose() }
            return
        }
        switch (type, subtype) {
        case (2, 1):
            guard let battery = message.message(4)?.message(2)?.message(1) else { return }
            if let level = battery.int(1) { event(.battery(level)) }
            if let state = battery.int(2) { event(.charging(state == 1)) }
        // On and off the charger, unasked.
        case (2, 79):
            if let state = message.message(4)?.message(49)?.int(1) { event(.charging(state == 1)) }
            if isReady { command(2, 1) }
        case (2, 2):
            guard let device = message.message(4)?.message(3) else { return }
            if let model = device.text(4) { event(.model(model)) }
            if let firmware = device.text(2) { event(.firmware(firmware)) }
        case (2, 62):
            if let s = message.message(4)?.message(44), let used = s.int(1), let total = s.int(2), total > 0, used <= total { event(.storage(used: used, total: total)) }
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
        guard isReady, login == nil else { return }
        logIn(.register, [0, 1])
    }
    /// Takes the link back after `taken`.
    public func reclaim() {
        guard phase == .open, isTaken, login == nil else { return }
        logIn(.reclaim, [1])
    }
    private func lose() {
        guard isReady, !isTaken else { return }
        isTaken = true
        log("App khác đã đăng nhập trên kết nối này")
        event(.taken)
    }

    private func logIn(_ reason: Login.Reason, _ kinds: [Int]) {
        login = Login(reason: reason, kinds: kinds, tries: Self.loginTries, since: now)
        sendNonce()
    }
    private func sendNonce() {
        let nonce = newNonce()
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

    private func authenticate(_ subtype: Int, _ message: ProtoReader) {
        guard let l = login, l.pauseUntil == nil else { return }
        switch subtype {
        case 26:
            guard l.keys == nil, let proof = message.message(3)?.message(31), let bandNonce = proof.data(1), bandNonce.count == 16,
                  let mac = proof.data(2) else { return }
            let match = (key.map { [$0] } ?? candidates).lazy
                .map { (key: $0, keys: BandKeys(pairingKey: $0, phoneNonce: l.nonce, bandNonce: bandNonce)) }
                .first { BandCrypto.hmac($0.keys.fromBand, bandNonce + l.nonce) == mac }
            guard let match else {
                // Either no key fits, or this answers another app that is logging in right now
                // and ours is about to follow.
                login?.wrongProof = true
                login?.since = min(l.since, now.addingTimeInterval(0.7 - Self.loginLimit))
                return
            }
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
                    $0.data(1, BandCrypto.hmac(keys.toBand, l.nonce + bandNonce))
                    $0.data(2, sealed)
                } }
            }
        case 27:
            guard let new = l.keys else { return }
            guard (message.int(100) ?? 0) == 0 else {
                login?.wrongProof = true
                return loginMissed()
            }
            keys = new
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
                // The Band could not read the question while the link was another app's.
                if listing != nil {
                    listing = (now, 1)
                    refreshApps()
                }
            }
        default: break
        }
    }
    private func release() {
        isTaken = false
        unreadable = 0
        let waiting = held
        held = []
        for packet in waiting { carry(pipe.add(packet, now)) }
    }

    // MARK: Features

    /// A normal notification. Works on every Band without installing anything.
    public func notify(id: Int, title: String, body: String, appName: String, package: String, timestamp: String) {
        guard isReady else { return }
        command(7, 0, urgent: true) { $0.message(9) { $0.message(3) { $0.message(1) {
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

    public func refreshApps() { if isReady { command(20, 0) } }
    /// Battery and storage.
    public func refreshStatus() {
        guard isReady else { return }
        command(2, 1)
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
    /// `urgent` messages overtake map pictures that are still waiting.
    @discardableResult
    public func message(_ package: String, _ payload: Bytes, urgent: Bool = true,
                        kind: String = "app", coalesceKey: String? = nil,
                        deadline: TimeInterval? = nil) -> String? {
        guard let app = reference(package) else { return nil }
        let traceID = makeTraceID()
        let key = kind == "position" && !policy.coalescePosition ? nil : coalesceKey
        command(20, 8, urgent: urgent, traceID: traceID, kind: kind,
                coalesceKey: key,
                deadline: deadline,
                usesUrgentReserve: !urgent) {
            $0.message(22) { $0.message(9) { $0.message(1, app); $0.data(2, payload) } }
        }
        record(traceID: traceID, kind: kind, stage: "app_enqueue", bytes: payload.count,
               queueDepth: backlog)
        return traceID
    }
    /// Forgets messages that have not left yet and can wait, for example an outdated map.
    public func dropWaiting() { pipe.dropWaiting { !$0.urgent && $0.channel == .command } }
    /// Tells the app on the Band whether its phone app is there.
    public func tellPresence(_ package: String, here: Bool) {
        guard let app = reference(package) else { return }
        command(20, 7, urgent: true) { $0.message(22) { $0.message(8) { $0.message(1, app); $0.int(2, here ? 1 : 2) } } }
    }

    /// Feeds renderer measurements back into the transport trace without coupling BandLink to the UI.
    public func recordRenderer(draw: Int, total: Int, queueDepth: Int = 0,
                               watchSequence: Int? = nil, stale: Int = 0, sourceAge: Int = 0) {
        linkStats.renderer(draw: draw, total: total)
        var adjusted = policy
        // A slow renderer benefits from a second reserved slot. A fast renderer
        // returns to the default map throughput on the next receipt.
        adjusted.urgentReserve = draw >= 200 ? min(adjusted.window - 1, 2) : min(adjusted.urgentReserve, 1)
        adjusted.positionDeadline = min(max((Double(max(draw, 80)) * 2.0) / 1000.0, 0.4), 1.2)
        policy = adjusted
        pipe.update(policy: adjusted)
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
