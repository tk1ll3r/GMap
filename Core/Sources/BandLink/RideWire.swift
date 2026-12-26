import Foundation

/// The messages between this app and its page on the Band: JSON with a type `t`, a number `n` and a payload `p`.
public enum WireValue: Equatable, Sendable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral {
    case text(String), int(Int), list([WireValue]), table([String: WireValue])
    public init(stringLiteral value: String) { self = .text(value) }
    public init(integerLiteral value: Int) { self = .int(value) }

    var plain: Any {
        switch self {
        case .text(let s): return s
        case .int(let i): return i
        case .list(let l): return l.map(\.plain)
        case .table(let t): return t.mapValues(\.plain)
        }
    }
}

public struct RideWire: Sendable {
    /// Message types from the phone.
    public enum Kind: String, Sendable {
        case helloAck = "HELLO_ACK", ping = "PING", started = "SESSION_STARTED", update = "NAVIGATION_UPDATE"
        case alert = "ALERT", arrived = "ARRIVED", ended = "SESSION_ENDED", settings = "SETTINGS_UPDATE", map = "MAP_TILE"
        /// The page closes; the phone opens it again.
        case restart = "RESTART"
        /// Enables or disables the Band-side shake listener.
        case shakeConfig = "SHAKE_CONFIG"
    }
    /// What the page says about its map.
    public struct Receipt: Equatable, Sendable {
        /// The pictures it has.
        public var have: [String] = []
        /// Where a finger has pulled the map to: frame, x, y and direction. Empty while the map follows the ride.
        public var look: [Int] = []
        /// Thousands of bytes of text with pictures the page has taken in since it was opened.
        public var load = 0
        /// Pictures came damaged: only base64 will do.
        public var plain = false
        /// Milliseconds from one move to the next, the longest wait since the last receipt, for drawing once, and for turning all the pictures.
        public var ms = 0, most = 0, draw = 0, hang = 0
        /// Pictures since the page was opened, and the milliseconds for reading and storing all of them.
        public var got = 0, read = 0, write = 0
        /// Transport telemetry from the page. `sequence` is the last accepted phone message.
        public var sequence = 0, stale = 0, age = 0
        public init(have: [String] = [], look: [Int] = [], load: Int = 0,
                    sequence: Int = 0, stale: Int = 0, age: Int = 0) {
            self.have = have; self.look = look; self.load = load
            self.sequence = sequence; self.stale = stale; self.age = age
        }
    }
    /// A gesture detected by the Quick App on the Band.
    /// `timestamp` is milliseconds on the Band's clock when it is available.
    public struct Shake: Equatable, Sendable {
        public let id: String
        public let timestamp: Int64
        public init(id: String, timestamp: Int64 = 0) {
            self.id = id
            self.timestamp = timestamp
        }
    }
    /// What the page says.
    public enum Word: Equatable, Sendable {
        /// The page has just opened. It knows nothing of the ride, but may still have map pictures.
        case hello(version: Int, Receipt)
        case pong
        /// The page is closing or the glass has gone dark.
        case bye
        /// A button on the Band: "stop".
        case command(String)
        case receipt(Receipt)
        /// The rider's choices have arrived.
        case settled
        /// The Band detected the configured shake gesture.
        case shake(Shake)
    }

    private var number = 0
    /// What the page shows, and the number of the update that told it so.
    private var shown: [String: WireValue] = [:], told = 0
    /// The same before the last update.
    private var before: (shown: [String: WireValue], told: Int) = ([:], 0)
    private let sessionID: String
    private let clock: @Sendable () -> Date
    private let metadata: Bool
    public init(sessionID: String = String(UUID().uuidString.prefix(8)), clock: @escaping @Sendable () -> Date = { Date() }, metadata: Bool = false) {
        self.sessionID = sessionID
        self.clock = clock
        self.metadata = metadata
    }

    /// The page starts from nothing: the next update carries everything.
    public mutating func forget() { (shown, told) = ([:], 0) }
    /// The last update never left the phone.
    public mutating func undo() { (shown, told) = before }

    /// `s` names the ride: a page that has been open since the last one starts counting anew. `ts`: milliseconds on this phone's clock,
    /// which need not be the Band's. `b`: the update that this one builds on, so that the page notices when it has missed one.
    public mutating func message(_ kind: Kind, _ payload: [String: WireValue] = [:], envelope: Bool? = nil, on base: Int = 0) -> Bytes {
        number += 1
        var m: [String: Any] = ["t": kind.rawValue, "n": number]
        if envelope ?? metadata {
            m["v"] = 2
            m["s"] = sessionID
            m["ts"] = Int(clock().timeIntervalSince1970 * 1000)
        }
        if base > 0 { m["b"] = base }
        if !payload.isEmpty { m["p"] = payload.mapValues(\.plain) }
        return (try? JSONSerialization.data(withJSONObject: m, options: [.sortedKeys, .withoutEscapingSlashes])).map(Bytes.init) ?? []
    }

    /// Only what differs from the last update; nil when nothing does.
    public mutating func update(_ face: [String: WireValue]) -> Bytes? {
        let news = face.filter { shown[$0.key] != $0.value }
        guard !news.isEmpty else { return nil }
        before = (shown, told)
        shown.merge(news) { $1 }
        defer { told = number }
        return message(.update, news, on: told)
    }

    public static func read(_ bytes: Bytes) -> Word? {
        guard let m = open(bytes, depth: 0), let type = m["t"] as? String else { return nil }
        let p = m["p"] as? [String: Any] ?? [:]
        switch type {
        case "HELLO": return .hello(version: p["v"] as? Int ?? 0, receipt(p))
        case "PONG": return .pong
        case "BYE": return .bye
        case "WATCH_COMMAND": return (p["do"] as? String).map { .command($0) }
        case "RASTER_RECEIPT": return .receipt(receipt(p))
        case "SETTINGS_ACK": return .settled
        case "BAND_SHAKE":
            guard let id = p["id"] as? String, !id.isEmpty, id.count <= 64 else { return nil }
            let timestamp = (p["ts"] as? NSNumber)?.int64Value ?? 0
            return .shake(.init(id: id, timestamp: timestamp))
        default: return nil
        }
    }
    private static func receipt(_ p: [String: Any]) -> Receipt {
        func number(_ key: String) -> Int { p[key] as? Int ?? 0 }
        var r = Receipt(have: p["have"] as? [String] ?? [], look: p["look"] as? [Int] ?? [], load: number("load"),
                        sequence: number("seq"), stale: number("stale"), age: number("age"))
        r.plain = number("plain") == 1
        (r.ms, r.most, r.draw, r.hang) = (number("ms"), number("most"), number("draw"), number("hang"))
        (r.got, r.read, r.write) = (number("got"), number("read"), number("write"))
        return r
    }
    /// The Band may hand over the object itself, the object as text, or either inside `data`.
    private static func open(_ bytes: Bytes, depth: Int) -> [String: Any]? {
        guard depth < 3, let value = try? JSONSerialization.jsonObject(with: Data(bytes), options: .fragmentsAllowed) else { return nil }
        let inner = (value as? [String: Any]).map { $0["t"] == nil ? $0["data"] ?? $0 : $0 } ?? value
        if let text = inner as? String { return open(Bytes(text.utf8), depth: depth + 1) }
        return inner as? [String: Any]
    }
}
