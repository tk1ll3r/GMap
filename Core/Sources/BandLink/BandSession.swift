import Foundation

public enum BandFailure: Error, Equatable, Sendable {
    case noAnswer, keyRejected, lost, installRejected(Int), badPackage
}

public struct BandApp: Equatable, Sendable {
    public let package: String
    public let fingerprint: Bytes
    public let version: Int
}

public enum BandEvent: Equatable, Sendable {
    case ready
    case battery(Int)
    case model(String)
    case apps([BandApp])
    /// The app on the Band is open and takes messages.
    case appOpened(String)
    case installProgress(Double)
    case installed
    case installFailed(BandFailure)
    case failed(BandFailure)
}

/// One authenticated conversation with a Xiaomi Band over GATT protocol V2.
///
/// Independent of Bluetooth: bytes go out through `write`, come in through `receive`, and `tick`
/// must run about twice a second for retries. Use from one queue only.
///
/// Wire format per the Gadgetbridge project's public documentation of the protocol.
public final class BandSession {
    public struct Phone {
        public var name: String
        public var system: Float
        public var region: String
        /// 0 Android, 1 iOS.
        public var kind: Int
        public init(name: String, system: Float, region: String, kind: Int) {
            self.name = name; self.system = system; self.region = region; self.kind = kind
        }
    }
    private enum Phase { case idle, opening, proving, confirming, ready, closed }
    private enum Channel: UInt8 { case command = 1, bulk = 2 }
    private struct Packet { let payload: Bytes; var part: Int? }
    private struct Flight { let sequence: UInt8; let packet: Packet; var sentAt: Date; var tries: Int }
    private struct Upload { let bytes: Bytes; var parts = 0 }

    private let write: (Data) -> Void
    private let event: (BandEvent) -> Void
    private let key: Bytes
    private let phone: Phone
    private let phoneNonce: Bytes
    private var phase = Phase.idle
    private var decoder = FrameDecoder()
    private var keys: BandKeys?
    private var phaseSince = Date.distantPast
    private var openTries = 0

    private var nextSequence: UInt8 = 0
    private var queue: [Packet] = []
    private var flights: [Flight] = []
    private var window = 4
    private var maxPacket = 4096
    private var lastReceived: UInt8?

    private var fingerprints: [String: Bytes] = [:]
    private var upload: Upload?

    public var isReady: Bool { phase == .ready }
    /// Messages still on their way. Callers sending live positions skip one while this is not 0.
    public var backlog: Int { queue.count + flights.count }

    public init?(key: Bytes, phone: Phone, nonce: Bytes? = nil, write: @escaping (Data) -> Void,
                 event: @escaping (BandEvent) -> Void) {
        guard key.count == 16 else { return nil }
        self.key = key
        self.phone = phone
        self.write = write
        self.event = event
        phoneNonce = nonce ?? (0..<16).map { _ in UInt8.random(in: 0...255) }
    }

    public func start(now: Date = Date()) {
        guard phase == .idle else { return }
        enter(.opening, now)
        openTries = 1
        sendOpen()
    }

    private func sendOpen() {
        // Request, version 1.0.0, max packet 64512, window 32, timeout 10 s.
        send(Frame(kind: .session, sequence: 0, payload: [
            1, 1, 3, 0, 1, 0, 0, 2, 2, 0, 0x00, 0xfc, 3, 2, 0, 0x20, 0, 4, 2, 0, 0x10, 0x27,
        ]))
    }
    private func enter(_ next: Phase, _ now: Date) { phase = next; phaseSince = now }
    private func send(_ frame: Frame) { write(Data(frame.encoded)) }

    private func fail(_ reason: BandFailure) {
        guard phase != .closed else { return }
        phase = .closed
        queue = []
        flights = []
        event(.failed(reason))
    }

    public func tick(now: Date = Date()) {
        switch phase {
        case .idle, .closed: return
        case .opening where now.timeIntervalSince(phaseSince) >= 2.5:
            guard openTries < 4 else { return fail(.noAnswer) }
            openTries += 1
            phaseSince = now
            sendOpen()
        case .proving, .confirming:
            if now.timeIntervalSince(phaseSince) > 12 { return fail(.noAnswer) }
        default: break
        }
        if let first = flights.first, now.timeIntervalSince(first.sentAt) >= 4 {
            guard first.tries < 4 else { return fail(.lost) }
            resend(now)
        }
    }

    // MARK: Sending

    private func command(_ type: Int, _ subtype: Int, _ body: ((inout Proto) -> Void)? = nil, now: Date = Date()) {
        let message = Proto.build {
            $0.int(1, type)
            $0.int(2, subtype)
            body?(&$0)
        }
        // Everything after the handshake is encrypted; the handshake itself cannot be.
        let encrypted = type != 1
        guard let data = encrypted ? keys?.seal(message) : message else { return }
        enqueue(Packet(payload: [Channel.command.rawValue, encrypted ? 2 : 1] + data), now)
    }
    private func enqueue(_ packet: Packet, _ now: Date) {
        queue.append(packet)
        pump(now)
    }
    private func pump(_ now: Date) {
        while flights.count < window, !queue.isEmpty {
            let flight = Flight(sequence: nextSequence, packet: queue.removeFirst(), sentAt: now, tries: 1)
            nextSequence &+= 1
            flights.append(flight)
            send(Frame(kind: .data, sequence: flight.sequence, payload: flight.packet.payload))
        }
    }
    private func resend(_ now: Date) {
        for i in flights.indices {
            flights[i].sentAt = now
            flights[i].tries += 1
            send(Frame(kind: .data, sequence: flights[i].sequence, payload: flights[i].packet.payload))
        }
    }
    /// Everything before `sequence` has arrived.
    private func settle(before sequence: UInt8) {
        while let first = flights.first, Int8(bitPattern: sequence &- first.sequence) > 0 {
            flights.removeFirst()
            if let part = first.packet.part, let upload, upload.parts > 0 {
                event(.installProgress(Double(part) / Double(upload.parts)))
            }
        }
    }

    // MARK: Receiving

    public func receive(_ data: Data, now: Date = Date()) {
        for frame in decoder.push(Bytes(data)) where phase != .closed && phase != .idle {
            switch frame.kind {
            case .ack:
                settle(before: frame.sequence &+ 1)
                pump(now)
            case .nack:
                settle(before: frame.sequence)
                if !flights.isEmpty, flights[0].tries < 4 { resend(now) }
                pump(now)
            case .session: opened(frame.payload, now)
            case .data:
                send(Frame(kind: .ack, sequence: frame.sequence, payload: []))
                // A lost ACK makes the Band repeat itself; do not act on the same message twice.
                if let last = lastReceived, (0..<32).contains(last &- frame.sequence) { continue }
                lastReceived = frame.sequence
                deliver(frame.payload, now)
            }
        }
    }

    private func opened(_ payload: Bytes, _ now: Date) {
        guard phase == .opening, payload.first == 2 else { return }
        var i = 1
        while i + 3 <= payload.count {
            let size = Int(payload[i + 1]) | Int(payload[i + 2]) << 8
            let start = i + 3
            guard start + size <= payload.count else { break }
            if size == 2 {
                let value = Int(payload[start]) | Int(payload[start + 1]) << 8
                if payload[i] == 2, value >= 256 { maxPacket = value }
                if payload[i] == 3 { window = min(max(value, 1), 8) }
            }
            i = start + size
        }
        enter(.proving, now)
        command(1, 26, { $0.message(3) { $0.message(30) { $0.data(1, self.phoneNonce) } } }, now: now)
    }

    private func deliver(_ payload: Bytes, _ now: Date) {
        guard payload.count >= 2, payload[0] & 15 == Channel.command.rawValue else { return }
        let body = Bytes(payload[2...])
        guard let plain = payload[1] == 2 ? keys?.open(body) : body, let message = ProtoReader(plain),
              let type = message.int(1) else { return }
        let subtype = message.int(2) ?? 0
        if type == 1 { return authenticate(subtype, message, now) }
        guard phase == .ready else { return }
        switch (type, subtype) {
        case (2, 1):
            if let level = message.message(4)?.message(2)?.message(1)?.int(1) { event(.battery(level)) }
        case (2, 2):
            if let model = message.message(4)?.message(3)?.text(4) { event(.model(model)) }
        case (20, 0): listApps(message)
        case (20, 1): installAnswer(message.message(22)?.message(3)?.int(1) ?? 0, now)
        case (20, 2):
            if upload != nil { upload = nil; event(.installed) }
            refreshApps()
        case (20, 6):
            guard let app = message.message(22)?.message(5), let package = app.text(1) else { return }
            if let sha = app.data(2), !sha.isEmpty { fingerprints[package] = sha }
            event(.appOpened(package))
        case (22, 0): uploadAnswer(message, now)
        default: break
        }
    }

    // MARK: Pairing key check

    private func authenticate(_ subtype: Int, _ message: ProtoReader, _ now: Date) {
        switch (phase, subtype) {
        case (.proving, 26):
            guard let proof = message.message(3)?.message(31), let bandNonce = proof.data(1), bandNonce.count == 16,
                  let mac = proof.data(2) else { return fail(.keyRejected) }
            let keys = BandKeys(pairingKey: key, phoneNonce: phoneNonce, bandNonce: bandNonce)
            guard BandCrypto.hmac(keys.fromBand, bandNonce + phoneNonce) == mac else { return fail(.keyRejected) }
            self.keys = keys
            let device = Proto.build {
                $0.int(1, phone.kind)
                $0.float(2, phone.system)
                $0.text(3, phone.name)
                $0.int(4, 224)
                $0.text(5, phone.region)
            }
            let sealed = BandCrypto.ccmSeal(key: keys.toBand, nonce: keys.toBandNonce + Bytes(repeating: 0, count: 8), device)
            enter(.confirming, now)
            command(1, 27, {
                $0.message(3) { $0.message(32) {
                    $0.data(1, BandCrypto.hmac(keys.toBand, self.phoneNonce + bandNonce))
                    $0.data(2, sealed)
                } }
            }, now: now)
        case (.confirming, 27):
            guard (message.int(100) ?? 0) == 0 else { return fail(.keyRejected) }
            enter(.ready, now)
            event(.ready)
            command(2, 1, now: now)
            command(2, 2, now: now)
            refreshApps()
        default: break
        }
    }

    // MARK: Features

    /// A normal notification. Works on every Band without installing anything.
    public func notify(id: Int, title: String, body: String, appName: String, package: String, timestamp: String) {
        guard isReady else { return }
        command(7, 0) { $0.message(9) { $0.message(3) { $0.message(1) {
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
        command(7, 1) { $0.message(9) { $0.message(4) { $0.message(1) { $0.int(1, id); $0.text(2, package) } } } }
    }

    public func refreshApps() { if isReady { command(20, 0) } }

    private func listApps(_ message: ProtoReader) {
        let apps = (message.message(22)?.message(1)?.messages(1) ?? []).compactMap { a -> BandApp? in
            guard let package = a.text(1) else { return nil }
            return BandApp(package: package, fingerprint: a.data(2) ?? [], version: a.int(3) ?? 0)
        }
        fingerprints = Dictionary(apps.map { ($0.package, $0.fingerprint) }, uniquingKeysWith: { $1 })
        event(.apps(apps))
    }

    private func reference(_ package: String) -> ((inout Proto) -> Void)? {
        guard isReady, let sha = fingerprints[package] else { return nil }
        return { $0.text(1, package); $0.data(2, sha) }
    }
    /// false when the app is not installed on the Band.
    @discardableResult public func open(_ package: String) -> Bool {
        guard let app = reference(package) else { return false }
        command(20, 4) { $0.message(22) { $0.message(6) { $0.message(1, app); $0.text(2, package) } } }
        return true
    }
    public func message(_ package: String, _ payload: Bytes) {
        guard let app = reference(package) else { return }
        command(20, 8) { $0.message(22) { $0.message(9) { $0.message(1, app); $0.data(2, payload) } } }
    }
    public func endMessages(_ package: String) {
        guard let app = reference(package) else { return }
        command(20, 7) { $0.message(22) { $0.message(8) { $0.message(1, app); $0.int(2, 1) } } }
    }

    public func install(package: String, version: Int, bytes: Bytes) {
        guard isReady, upload == nil else { return }
        // Quick apps are zip archives.
        guard bytes.starts(with: [0x50, 0x4b]), bytes.count < 2_000_000 else { return event(.installFailed(.badPackage)) }
        upload = Upload(bytes: bytes)
        command(20, 1) { $0.message(22) { $0.message(2) {
            $0.text(1, package)
            $0.int(2, version)
            $0.int(3, bytes.count)
        } } }
    }
    private func installAnswer(_ status: Int, _ now: Date) {
        guard let upload, upload.parts == 0 else { return }
        guard status == 0 else {
            self.upload = nil
            return event(.installFailed(.installRejected(status)))
        }
        command(22, 0, { $0.message(24) { $0.message(1) {
            $0.int(1, 64)
            $0.data(2, BandCrypto.md5(upload.bytes))
            $0.int(3, upload.bytes.count)
        } } }, now: now)
    }
    private func uploadAnswer(_ message: ProtoReader, _ now: Date) {
        guard let current = upload, current.parts == 0, let answer = message.message(24)?.message(2) else { return }
        let status = answer.int(2) ?? 0
        let resume = answer.int(4) ?? 0
        guard status == 0, (0...current.bytes.count).contains(resume) else {
            upload = nil
            return event(.installFailed(.installRejected(status)))
        }
        func little(_ value: Int, _ count: Int) -> Bytes { (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        var body: Bytes = [0, 64] + BandCrypto.md5(current.bytes) + little(current.bytes.count, 4) + current.bytes[resume...]
        body += little(Int(Frame.crc32(body)), 4)
        // Room for the part header, the channel header and the frame header inside one Band packet.
        let size = max(min(answer.int(5) ?? 2048, maxPacket - 16), 64) - 4
        let parts = (body.count + size - 1) / size
        upload?.parts = parts
        for part in 1...parts {
            let slice = body[((part - 1) * size)..<min(part * size, body.count)]
            queue.append(Packet(payload: [Channel.bulk.rawValue, 1] + little(parts, 2) + little(part, 2) + slice, part: part))
        }
        pump(now)
    }
}

public enum PairingKey {
    /// 32 hex digits, with or without 0x and separators.
    public static func parse(_ text: String) -> Bytes? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.hasPrefix("0x") { t.removeFirst(2) }
        t.removeAll { " :-".contains($0) }
        guard t.count == 32, t.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        var out: Bytes = []
        var i = t.startIndex
        while i < t.endIndex {
            let next = t.index(i, offsetBy: 2)
            guard let byte = UInt8(t[i..<next], radix: 16) else { return nil }
            out.append(byte)
            i = next
        }
        return out.allSatisfy { $0 == 0 } ? nil : out
    }

    /// Keys in a file the user picked from Mi Fitness: a value labelled encryptKey, authKey or similar.
    public static func find(in data: Data) -> [String] {
        var found: [String] = []
        func add(_ s: String) { if parse(s) != nil, !found.contains(s.lowercased()) { found.append(s.lowercased()) } }
        // Text, JSON, XML and strings stored inside SQLite or binary property lists.
        let text = String(decoding: data.map { (32...126).contains($0) ? $0 : 32 }, as: UTF8.self)
        let pattern = #"(?i)(?:encrypt|auth)_?key[^0-9a-z]{1,40}(?:string[^0-9a-z]{1,4})?(?:0x)?([0-9a-f]{32})(?![0-9a-f])"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let r = Range(m.range(at: 1), in: text) { add(String(text[r])) }
            }
        }
        // Keyed archives store names and values apart, so walk the decoded tree.
        if let tree = try? PropertyListSerialization.propertyList(from: data, format: nil) {
            walk(tree, labelled: false, depth: 0, add)
        }
        return found
    }
    private static func walk(_ node: Any, labelled: Bool, depth: Int, _ add: (String) -> Void) {
        guard depth < 24 else { return }
        if let s = node as? String { if labelled { add(s) } }
        if let d = node as? Data, d.count < 4_000_000, depth < 6 { find(in: d).forEach(add) }
        if let list = node as? [Any] {
            let names = list.compactMap { $0 as? String }
            // In $objects of a keyed archive the label is just another entry of the list.
            let near = labelled || names.contains(where: isLabel)
            for item in list { walk(item, labelled: near && item is String, depth: depth + 1, add) }
        }
        if let map = node as? [String: Any] { for (k, v) in map { walk(v, labelled: isLabel(k), depth: depth + 1, add) } }
    }
    private static func isLabel(_ s: String) -> Bool {
        let l = s.lowercased().replacingOccurrences(of: "_", with: "")
        return l == "encryptkey" || l == "authkey"
    }
}
