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
        /// Only with a greeting: how the page has lost the phone since the last one. "s1006x3@12": c closed, e error, s not sent, a no sensor
        /// for shakes, the Band's code,
        /// how often in a row and how many seconds ago.
        public var slips: [String] = []
        /// Only with a greeting: the strongest jolt of the wrist since the last one, in tenths of a g.
        public var jolt = 0
        /// Only with a greeting: the seconds the page was hidden or behind the dark glass, and for how many of them it still felt the wrist.
        public var hidden: [Int] = []
        public init(have: [String] = [], look: [Int] = [], load: Int = 0,
                    sequence: Int = 0, stale: Int = 0, age: Int = 0) {
            self.have = have; self.look = look; self.load = load
            self.sequence = sequence; self.stale = stale; self.age = age
        }
    }
    /// What the page says.
    public enum Word: Equatable, Sendable {
        /// The page has just opened. It knows nothing of the ride, but may still have map pictures.
        case hello(version: Int, Receipt)
        case pong
        /// The page is closing or the glass has gone dark.
        case bye
        /// From the Band: "stop" is a button, "again" a message that never came.
        case command(String)
        /// Two shakes of the wrist. `jolt`: the strongest, in tenths of a g. `isHidden`: the page is behind another app or the dark glass.
        /// `number`: from version 13 on the page says it again until it is answered.
        case shaken(jolt: Int, isHidden: Bool, number: Int? = nil)
        case receipt(Receipt)
        /// The rider's choices have arrived.
        case settled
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
        case "WATCH_COMMAND":
            switch p["do"] as? String {
            case "shake": return .shaken(jolt: p["g"] as? Int ?? 0, isHidden: p["z"] as? Int == 1, number: p["k"] as? Int)
            // Pages before version 11 have a word for each.
            case "hud": return .shaken(jolt: 0, isHidden: false)
            case "call": return .shaken(jolt: 0, isHidden: true)
            case let word: return word.map { .command($0) }
            }
        case "RASTER_RECEIPT": return .receipt(receipt(p))
        case "SETTINGS_ACK": return .settled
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
        r.jolt = number("g")
        if let z = p["z"] as? [Int], z.count == 2 { r.hidden = z }
        r.slips = (p["err"] as? [String] ?? []).prefix(8).map { String($0.prefix(24)) }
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
