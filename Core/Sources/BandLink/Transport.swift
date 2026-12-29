import Foundation

/// How messages compete for the narrow link to the Band.
public struct TransportPolicy: Codable, Equatable, Sendable {
    /// Frames that may wait for their confirmation at the same time.
    public var window = 4
    /// Pieces of map pictures among them. The words of the ride have to wait behind these.
    public var pictures = 2
    /// Seconds after which a buzz would be for a turn already taken.
    public var alertDeadline = 3.0
    public init() {}
}

/// Running link measurements exposed to the app and written into latency traces.
public struct LinkStats: Codable, Equatable, Sendable {
    public private(set) var samples = 0
    public private(set) var retries = 0
    public private(set) var dropped = 0
    public private(set) var bytesSent = 0
    public private(set) var bytesAcknowledged = 0
    public private(set) var rttMilliseconds = 0.0
    public private(set) var throughputBytesPerSecond = 0.0
    public private(set) var queueAgeMilliseconds = 0.0
    public private(set) var renderMilliseconds = 0.0
    public private(set) var drawMilliseconds = 0.0
    public private(set) var mtu = 0

    public init() {}

    mutating func sent(bytes: Int, at: Date, queuedAt: Date?) {
        bytesSent += bytes
        if let queuedAt {
            let age = max(0, at.timeIntervalSince(queuedAt) * 1000)
            queueAgeMilliseconds = Self.ewma(queueAgeMilliseconds, age, samples == 0 ? 1 : 0.2)
        }
    }

    mutating func acknowledged(bytes: Int, rtt: TimeInterval) {
        samples += 1
        bytesAcknowledged += bytes
        let rttMs = max(0, rtt * 1000)
        rttMilliseconds = Self.ewma(rttMilliseconds, rttMs, samples == 1 ? 1 : 0.2)
        throughputBytesPerSecond = Self.ewma(throughputBytesPerSecond, Double(bytes) / max(0.001, rtt), samples == 1 ? 1 : 0.2)
    }

    mutating func retried() { retries += 1 }
    mutating func removed() { dropped += 1 }
    mutating func setMTU(_ value: Int) { mtu = max(0, value) }
    mutating func renderer(draw: Int, total: Int) {
        if draw > 0 { drawMilliseconds = Self.ewma(drawMilliseconds, Double(draw), drawMilliseconds == 0 ? 1 : 0.2) }
        if total > 0 { renderMilliseconds = Self.ewma(renderMilliseconds, Double(total), renderMilliseconds == 0 ? 1 : 0.2) }
    }

    private static func ewma(_ old: Double, _ value: Double, _ alpha: Double) -> Double {
        old == 0 ? value : old + min(max(alpha, 0), 1) * (value - old)
    }
}

/// What has come from the Band on one link, and who else was there. For the journal: a Band that goes mute looks well from the outside.
public struct LinkTally: Equatable, Sendable {
    public var frames = 0, unreadable = 0, repeats = 0
    /// Sessions opened and logins begun by other apps.
    public var openings = 0, logins = 0
    /// Times the Band confirmed a question and did not answer.
    public var mutes = 0
    public init() {}
    public var text: String {
        "nhận \(frames) khung, \(unreadable) không đọc được, \(repeats) trùng; app khác mở phiên \(openings) lần, đăng nhập \(logins) lần; vòng câm \(mutes) lần"
    }
}

/// A compact event that can be serialized as NDJSON for a benchmark run.
public struct TraceEvent: Codable, Equatable, Sendable {
    public let traceID: String
    public let sessionID: String
    public let sequence: Int?
    public let kind: String
    public let stage: String
    public let timestampMilliseconds: Int64
    public let bytes: Int
    public let queueDepth: Int
    public let rttMilliseconds: Double?
    public let retry: Int
    public let detail: String?

    public init(traceID: String = UUID().uuidString, sessionID: String, sequence: Int? = nil,
                kind: String, stage: String, at: Date = Date(), bytes: Int = 0,
                queueDepth: Int = 0, rttMilliseconds: Double? = nil, retry: Int = 0,
                detail: String? = nil) {
        self.traceID = traceID
        self.sessionID = sessionID
        self.sequence = sequence
        self.kind = kind
        self.stage = stage
        self.timestampMilliseconds = Int64(at.timeIntervalSince1970 * 1000)
        self.bytes = bytes
        self.queueDepth = queueDepth
        self.rttMilliseconds = rttMilliseconds
        self.retry = retry
        self.detail = detail
    }
}

/// Thread-safe in-memory trace collector. The app can export `ndjson` to a file or a
/// GitHub Actions artifact without changing the transport implementation.
public final class LatencyTrace: @unchecked Sendable {
    /// A ride makes some twenty events a second: older ones than these are dropped.
    static let limit = 5000
    private let lock = NSLock()
    private var values: [TraceEvent] = []
    public let sessionID: String
    public var clock: () -> Date

    public init(sessionID: String = UUID().uuidString, clock: @escaping () -> Date = Date.init) {
        self.sessionID = sessionID
        self.clock = clock
    }

    @discardableResult
    public func record(traceID: String = UUID().uuidString, sequence: Int? = nil,
                       kind: String, stage: String, bytes: Int = 0, queueDepth: Int = 0,
                       rttMilliseconds: Double? = nil, retry: Int = 0, detail: String? = nil) -> TraceEvent {
        let event = TraceEvent(traceID: traceID, sessionID: sessionID, sequence: sequence,
                               kind: kind, stage: stage, at: clock(), bytes: bytes,
                               queueDepth: queueDepth, rttMilliseconds: rttMilliseconds,
                               retry: retry, detail: detail)
        lock.lock()
        values.append(event)
        // Not one by one: each cut moves all the others.
        if values.count >= Self.limit * 5 / 4 { values.removeFirst(values.count - Self.limit) }
        lock.unlock()
        return event
    }

    public var events: [TraceEvent] {
        lock.lock(); defer { lock.unlock() }
        return values.suffix(Self.limit)
    }

    public var ndjson: Data {
        let encoder = JSONEncoder()
        return events.compactMap { try? encoder.encode($0) }
            .reduce(into: Data()) { output, line in output.append(line); output.append(0x0a) }
    }

    public func clear() {
        lock.lock(); values.removeAll(keepingCapacity: true); lock.unlock()
    }
}
