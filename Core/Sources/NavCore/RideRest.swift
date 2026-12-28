import Foundation

/// Notices a ride that nobody has ended: the bike stands at home, and the GPS would run all night.
public struct RideRest: Equatable, Sendable {
    /// It has really been a ride: worth offering to go on.
    public private(set) var hasMoved = false
    /// The arm may have set it off, and nobody knows of it.
    private let isDoubtful: Bool
    private var movedAt: Date
    private var place: Fix?
    /// Exact places in a row at more than a walk.
    private var moves = 0
    /// Seconds: longer than a meal on the way, and than it takes to get to the bike.
    static let patience = 3600.0, doubt = 600.0
    /// Metres that are a way and no error of the GPS.
    private static let far = 200.0

    public init(_ now: Date, isDoubtful: Bool = false) { (movedAt, self.isDoubtful) = (now, isDoubtful) }

    public mutating func update(_ fix: Fix) {
        guard fix.accuracy <= 100 else { return }
        moves = fix.accuracy <= 65 && fix.speed ?? 0 >= 2 ? moves + 1 : 0
        let from = place ?? fix
        let isAway = Geo.distance(from.coord, fix.coord) > Self.far + from.accuracy + fix.accuracy
        if place == nil || isAway { place = fix }
        guard isAway || moves >= 3 else { return }
        (hasMoved, movedAt) = (true, fix.time)
    }
    public func isOver(_ now: Date) -> Bool { now.timeIntervalSince(movedAt) >= (isDoubtful && !hasMoved ? Self.doubt : Self.patience) }
}
