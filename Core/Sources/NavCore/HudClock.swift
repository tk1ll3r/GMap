import Foundation

/// When the face for riding without a route is up. It goes with the ride: after a while at a standstill it rests, and it comes back
/// by itself when the rider sets off again.
public struct HudClock: Equatable, Sendable {
    public enum State: String, Sendable {
        /// Switched off.
        case off
        /// On the Band, and read out.
        case on
        /// Something may be moving: exact places have to tell whether it is a ride.
        case looking
        /// Nothing moves. The phone only has to notice that it is somewhere else.
        case resting
        /// Nothing has moved for hours. It goes on when the app is opened again.
        case asleep
    }
    public private(set) var state = State.off
    private var since = Date.distantPast
    /// When somebody was last seen riding, and how many exact places in a row are those of a ride.
    private var rodeAt = Date.distantPast, moves = 0
    /// Where the phone rests, and how many metres it may wander from there.
    private var place: Fix?, leash = Self.shortest
    private var trail = Trail()

    /// Seconds at a standstill until it rests, more than any red light takes, and until it sleeps.
    static let patience = 300.0, night = 7200.0
    /// Seconds of exact places before it gives up again.
    static let glance = 60.0
    /// Metres per second: nobody walks as fast.
    static let pace = Trail.pace
    /// A walk wakes the GPS for nothing. After each time it has to lead further to do so again.
    private static let shortest = 120.0, longest = 500.0
    public init() {}

    /// The switch: at once, also at a standstill.
    public mutating func start(_ now: Date) {
        rodeAt = now
        go(.on, now)
    }
    /// The app has been opened, or a ride with a route is over: as soon as the rider moves.
    public mutating func wait(_ now: Date) {
        rodeAt = now
        leash = Self.shortest
        go(.looking, now)
    }
    public mutating func stop() { self = HudClock() }

    /// To be told of every place while no other ride is on.
    public mutating func update(_ fix: Fix) {
        switch state {
        case .off, .asleep: return
        case .on: if fix.accuracy <= 65, fix.speed ?? 0 >= 2 { rodeAt = fix.time }
        case .looking, .resting:
            if fix.accuracy <= 50, let speed = fix.speed { moves = speed >= Self.pace ? moves + 1 : 0 }
            if moves >= 3 {
                leash = Self.shortest
                return start(fix.time)
            }
            if state == .resting, moves > 0 || hasLeft(fix) || trail.isCarried(to: fix) {
                let known = moves
                go(.looking, fix.time)
                moves = known
            }
        }
        tick(fix.time)
    }
    /// Also when no place comes.
    public mutating func tick(_ now: Date) {
        switch state {
        case .on: if now.timeIntervalSince(rodeAt) >= Self.patience { go(.resting, now) }
        case .looking:
            guard now.timeIntervalSince(since) >= Self.glance else { return }
            leash = min(leash * 2, Self.longest)
            go(.resting, now)
        case .resting: if now.timeIntervalSince(rodeAt) >= Self.night { go(.asleep, now) }
        case .off, .asleep: return
        }
    }
    private mutating func go(_ next: State, _ now: Date) {
        state = next
        since = now
        moves = 0
        place = nil
        trail = Trail()
    }
    private mutating func hasLeft(_ fix: Fix) -> Bool {
        guard fix.accuracy <= 200 else { return false }
        guard let place else { self.place = fix; return false }
        if Geo.distance(place.coord, fix.coord) > leash + place.accuracy + fix.accuracy { return true }
        if fix.accuracy < place.accuracy { self.place = fix }
        return false
    }
}

/// The rough places of the last minute, which tell a ride from a walk.
public struct Trail: Equatable, Sendable {
    /// Oldest first.
    private var fixes: [Fix] = []
    /// Metres per second: nobody walks as fast.
    static let pace = 3.0
    public init() {}

    /// Faster than anybody walks, going by rough places alone: who has walked back to the bike rides off.
    /// A rough place may jump by itself, so the way has to be spread over the time.
    public mutating func isCarried(to fix: Fix) -> Bool {
        guard fix.accuracy <= 100 else { return false }
        fixes.removeAll { fix.time.timeIntervalSince($0.time) > 60 }
        defer { fixes.append(fix) }
        return fixes.contains { first in
            let seconds = fix.time.timeIntervalSince(first.time), way = Geo.distance(first.coord, fix.coord)
            guard seconds >= 10, way > first.accuracy + fix.accuracy + Self.pace * seconds else { return false }
            return fixes.contains { min(Geo.distance(first.coord, $0.coord), Geo.distance($0.coord, fix.coord)) > way * 0.25 }
        }
    }
}
