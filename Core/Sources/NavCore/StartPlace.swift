import Foundation

/// From which place to look for a route when the wrist has asked for one: at once if the place at hand will do, for the rider is watching the
/// Band. A phone that lies still may get no other place for ten seconds and more.
public struct StartPlace: Equatable, Sendable {
    public let since: Date
    /// The place the route was asked for.
    private var asked: Fix?
    private var isSecond = false
    /// Metres of doubt that are good enough after so many seconds. Wi-Fi alone gives 65 to 80.
    private static let doubts: [(after: Double, meters: Double)] = [(0, 30), (3, 80), (6, 100), (10, 150)]
    /// Seconds a place may be old. After `patience` without a new one the phone has not moved, and an older one will do.
    private static let fresh = 10.0, old = 120.0, patience = 2.0

    private static func doubt(after waited: Double) -> Double { doubts.last { waited >= $0.after }?.meters ?? 0 }

    public init(_ now: Date) { since = now }

    public var isAsked: Bool { asked != nil }

    /// Whether to ask now, from this place. Says so once.
    public mutating func takes(_ fix: Fix, _ now: Date) -> Bool {
        let waited = now.timeIntervalSince(since), age = since.timeIntervalSince(fix.time)
        guard asked == nil, age <= (waited >= Self.patience ? Self.old : Self.fresh),
              fix.accuracy <= Self.doubt(after: waited) else { return false }
        asked = fix
        return true
    }
    /// The answer is there. True: the rider turned out to be somewhere else, ask once more from `fix`.
    public mutating func isWrong(_ fix: Fix) -> Bool {
        guard let asked, !isSecond, fix.time > asked.time, fix.accuracy <= 30 || fix.accuracy < asked.accuracy / 2,
              Geo.distance(asked.coord, fix.coord) > max(40, asked.accuracy + fix.accuracy) else { return false }
        (self.asked, isSecond) = (fix, true)
        return true
    }
}
