import Foundation

/// Notices a ride that stands still: first the GPS may rest, and after a while nobody is riding any more. Otherwise it would run all night.
public struct RideRest: Equatable, Sendable {
    /// It has really been a ride: worth offering to go on.
    public private(set) var hasMoved = false
    /// Seconds without a move until it is over, as long as it has never moved.
    private let doubt: Double
    private var movedAt: Date
    private var place: Fix?
    /// Where the phone has started to go faster than a walk.
    private var run: (from: Fix, count: Int)?
    /// Where it stands, and since when.
    private var spot: Fix?, stoodAt: Date
    /// Seconds: longer than a meal on the way, and than it takes to get to the bike.
    public static let patience = 3600.0
    /// The same when the arm may have set it off, and when there is nowhere to go.
    public static let doubt = 600.0, glance = 180.0
    /// Seconds at one place until the GPS rests: no red light takes as long.
    static let nap = 300.0
    /// Metres that are a way and no error of the GPS: to have moved, and to have left the place where it stands.
    private static let far = 200.0, step = 30.0

    /// `doubt`: seconds until a ride that never moves is over.
    public init(_ now: Date, doubt: Double = patience) { (movedAt, stoodAt, self.doubt) = (now, now, doubt) }

    public mutating func update(_ fix: Fix) {
        guard fix.accuracy <= 100 else { return }
        // Indoors the GPS makes up speeds of 2 and more for many seconds, but it does not get anywhere with them.
        if fix.accuracy <= 65, fix.speed ?? 0 >= 2 { run = (run?.from ?? fix, (run?.count ?? 0) + 1) } else { run = nil }
        let runs = run.map { $0.count >= 3 && Self.isApart($0.from, fix, by: 0) } ?? false
        let isAway = place.map { Self.isApart($0, fix, by: Self.far) } ?? false
        if place == nil || isAway { place = fix }
        if spot.map({ Self.isApart($0, fix, by: Self.step) }) ?? true { (spot, stoodAt) = (fix, fix.time) } else if runs { stoodAt = fix.time }
        if let known = spot, fix.accuracy < known.accuracy { spot = fix }
        guard isAway || runs else { return }
        (hasMoved, movedAt) = (true, fix.time)
    }
    private static func isApart(_ a: Fix, _ b: Fix, by meters: Double) -> Bool { Geo.distance(a.coord, b.coord) > max(meters + a.accuracy + b.accuracy, 15) }

    /// The exact places may stop. They go on when a rough one lies elsewhere.
    public func isStill(_ now: Date) -> Bool { now.timeIntervalSince(stoodAt) >= Self.nap }
    /// The rider has the phone in hand.
    public mutating func wake(_ now: Date) { stoodAt = now }
    public func isOver(_ now: Date) -> Bool { now.timeIntervalSince(movedAt) >= (hasMoved ? Self.patience : doubt) }

    public static func == (a: RideRest, b: RideRest) -> Bool { (a.hasMoved, a.movedAt, a.stoodAt) == (b.hasMoved, b.movedAt, b.stoodAt) }
}
