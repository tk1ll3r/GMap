import Foundation

/// A rider who has left the route: maybe by mistake, maybe to go their own way.
public struct Leaving: Equatable, Sendable {
    /// Where they left the old line.
    public let place: Coord
    /// A little further on along it: the road they did not take.
    public let refused: Coord
    /// How often in a row they have not followed a route that led back.
    public let times: Int
    public init(place: Coord, refused: Coord, times: Int = 0) { self.place = place; self.refused = refused; self.times = times }
}

/// Chooses a new route for a rider who has left the old one. The quickest is often to turn round, in one case out of three;
/// whoever has just ridden past a turn wants to go on if that costs little.
public enum Onward {
    /// Whether a route brings the rider back to where they left the old one.
    public static func returns(_ route: Route, to leaving: Leaving) -> Bool {
        var i = 0
        while i < route.points.count - 1, route.along[i] < 2500 {
            // The first metres may still lie next to that place.
            if route.along[i + 1] > 60, Geo.away(leaving.place, from: route.points[i], to: route.points[i + 1]) < 22 { return true }
            i += 1
        }
        return false
    }
    /// Seconds that going on may cost more than turning back. Whoever turns down the way back again and again means it.
    static func patience(_ seconds: Double, _ leaving: Leaving) -> Double { max(120, seconds * 0.2) * Double(1 + leaving.times) }

    /// The route to take; nil without any.
    public static func best(_ routes: [Route], _ leaving: Leaving) -> Route? {
        guard let quickest = routes.first else { return nil }
        guard returns(quickest, to: leaving) else { return quickest }
        let on = routes.filter { !returns($0, to: leaving) }.min { $0.seconds < $1.seconds }
        guard let on, on.seconds - quickest.seconds <= patience(quickest.seconds, leaving) else { return quickest }
        return on
    }
    /// The answers so far only lead back: worth asking once more, without the road the rider did not take.
    public static func shouldAskAgain(_ routes: [Route], _ leaving: Leaving) -> Bool { best(routes, leaving).map { returns($0, to: leaving) } ?? false }
}
