import Foundation

/// How messages compete for the small application channel on the Band.
///
/// The defaults leave two link slots available for a control or alert message while
/// map pictures are being uploaded. Values are deliberately conservative because
/// the actual connection interval is chosen by iOS and the Band.
public struct TransportPolicy: Codable, Equatable, Sendable {
    public var window: Int
    public var urgentReserve: Int
    public var controlDeadline: TimeInterval
    public var positionDeadline: TimeInterval
    public var mapDeadline: TimeInterval
    public var coalescePosition: Bool

    public init(window: Int = 4, urgentReserve: Int = 2,
                controlDeadline: TimeInterval = 1.0,
                positionDeadline: TimeInterval = 0.9,
                mapDeadline: TimeInterval = 4.0,
                coalescePosition: Bool = true) {
        self.window = max(window, 1)
        self.urgentReserve = min(max(urgentReserve, 0), self.window - 1)
        self.controlDeadline = max(controlDeadline, 0.05)
        self.positionDeadline = max(positionDeadline, 0.05)
        self.mapDeadline = max(mapDeadline, 0.1)
        self.coalescePosition = coalescePosition
    }

    public static let `default` = Self()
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

    mutating func acknowledged(bytes: Int, rtt: TimeInterval, at: Date, sentAt: Date?, queuedAt: Date?) {
        samples += 1
        bytesAcknowledged += bytes
        let rttMs = max(0, rtt * 1000)
        rttMilliseconds = Self.ewma(rttMilliseconds, rttMs, samples == 1 ? 1 : 0.2)
        if let sentAt {
            let elapsed = max(0.001, at.timeIntervalSince(sentAt))
            throughputBytesPerSecond = Self.ewma(throughputBytesPerSecond, Double(bytes) / elapsed, samples == 1 ? 1 : 0.2)
        }
        if let queuedAt {
            let age = max(0, at.timeIntervalSince(queuedAt) * 1000)
            queueAgeMilliseconds = Self.ewma(queueAgeMilliseconds, age, samples == 1 ? 1 : 0.2)
        }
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
        lock.unlock()
        return event
    }

    public var events: [TraceEvent] {
        lock.lock(); defer { lock.unlock() }
        return values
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
