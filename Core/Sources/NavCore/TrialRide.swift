import Foundation

/// A ride along a route without moving, to see beforehand what the phone and the Band will show.
public struct TrialRide: Sendable {
    /// 30 km/h, in metres per second.
    public static let speed = 30 / 3.6

    private let route: Route
    private var along = 0.0
    private var last: Date?
    /// `along`: metres from the start of the route, when the ride goes on over it.
    public init(_ route: Route, from along: Double = 0) { self.route = route; self.along = along }

    /// Where the rider has got to by `now`. At the end of the route the ride stays.
    public mutating func fix(_ now: Date) -> Fix {
        // The app may have slept in the meantime; the ride waits for it.
        if let last { along = min(along + min(max(now.timeIntervalSince(last), 0), 2) * Self.speed, route.length) }
        last = now
        let here = route.position(at: along).0, behind = min(along, max(route.length - 5, 0))
        return Fix(coord: here, accuracy: 5, speed: Self.speed, course: Geo.bearing(route.position(at: behind).0, route.position(at: behind + 5).0), time: now)
    }
}
