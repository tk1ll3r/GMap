import Foundation

/// Where to draw the rider at any moment.
///
/// The GPS speaks once a second, late, and never quite right. In between the rider goes on along the road as fast as at the last fix.
/// What a new fix says is followed like something on a soft spring: no jumps, no standing still while riding, never backwards on a route.
public struct RideMotion: Sendable {
    public struct Moment: Equatable, Sendable {
        public var coord: Coord
        /// Degrees clockwise from north.
        public var heading: Double
        /// Metres per second, evened out over some seconds.
        public var speed: Double
        /// Degrees per second, either way.
        public var turning: Double
    }
    /// What the last fix says. `along`: metres from the start of the route; nil away from it.
    public struct Place: Equatable, Sendable {
        public var coord: Coord, heading: Double, speed: Double, along: Double?, time: Date
        public init(coord: Coord, heading: Double, speed: Double, along: Double? = nil, time: Date) {
            self.coord = coord; self.heading = heading; self.speed = speed; self.along = along; self.time = time
        }
    }

    /// How hard the spring pulls. Tried on MotionBench: a harder one passes the wavering of the GPS on, a softer one cuts corners.
    var pull = 1.5, turnPull = (route: 8.0, course: 4.0)
    /// Without a new fix the rider goes on for `patience` seconds, and then rolls to a halt within `halt`.
    static let patience = 1.5, halt = 2.0
    /// Slower than this they stand, and the GPS wanders around them: it has to stray this far to be believed.
    static let least = 1.0, stray = 15.0
    /// Farther than this is no movement but another place.
    static let jump = 80.0

    private var route: Route?
    private var target: Place?
    private var now = Date.distantPast
    /// Where the rider is drawn, in metres per second to the east and north.
    private var shown = Coord(0, 0), velocity = Vector.zero
    /// On a route: how far along, how fast, and how far beside the line, which fades away.
    private var along = 0.0, pace = 0.0, aside = Vector.zero
    private var heading = 0.0, turning = 0.0
    private var even = 0.0
    /// How much faster they get each second, as far as two fixes tell.
    private var push = 0.0

    public init() {}

    /// A new fix, or the same one seen differently, for instance on a new route.
    public mutating func follow(_ place: Place, on route: Route? = nil) {
        guard let last = target else { return start(place, route) }
        // Where the old target had got to by now is where the spring is to go on from.
        _ = moment(at: max(place.time, now))
        let along = place.along, isOther = route != self.route || (along == nil) != (last.along == nil)
        var next = place
        if place.speed < Self.least, last.speed < Self.least, !isOther, Geo.distance(shown, place.coord) < Self.stray {
            // Standing: only the direction may change.
            next.coord = last.coord
            next.along = last.along
        }
        self.route = along == nil ? nil : route
        target = next
        let since = place.time.timeIntervalSince(last.time)
        push = since > 0.2 && since < 2.5 ? min(max((place.speed - last.speed) / since, -4), 3) : 0
        guard isOther else { return }
        if Geo.distance(shown, place.coord) > Self.jump { return start(place, route) }
        guard let along, let route else { return }
        // On to the line: the place on it next to where the rider is drawn, and the rest fades away.
        self.along = Track(route.points(from: along - Self.jump, to: along + Self.jump)).nearest(shown).map { max(along - Self.jump, 0) + $0.along } ?? along
        aside = Vector(from: route.position(at: self.along).0, to: shown)
        pace = max(velocity.dot(Vector(heading: route.way(at: self.along))), 0)
    }
    private mutating func start(_ place: Place, _ route: Route?) {
        self.route = place.along == nil ? nil : route
        target = place
        now = place.time
        push = 0
        (along, pace, aside) = (place.along ?? 0, place.speed, .zero)
        shown = place.coord
        heading = place.along.flatMap { a in self.route.map { $0.way(at: a, speed: place.speed) } } ?? place.heading
        turning = 0
        velocity = Vector(heading: heading) * place.speed
        even = place.speed
    }
    public mutating func stop() { (target, route) = (nil, nil) }

    /// Metres that the rider goes on in so many seconds after the last fix, and the speed left then.
    private func reach(_ seconds: Double) -> (way: Double, speed: Double) {
        guard let target, target.speed >= Self.least else { return (0, 0) }
        // As they brake or speed up now, but not beyond a standstill.
        let known = min(max(seconds, 0), Self.patience, push < 0 ? target.speed / -push : .infinity)
        let speed = target.speed + push * known, late = min(max(seconds - Self.patience, 0), Self.halt)
        return (target.speed * known + push * known * known / 2 + speed * (late - late * late / (2 * Self.halt)), speed * (1 - late / Self.halt))
    }
    /// Nothing will move before the next fix.
    public func isStill(at time: Date) -> Bool {
        guard let target else { return true }
        return reach(time.timeIntervalSince(target.time)).speed == 0 && velocity.length < 0.05 && turning.magnitude < 0.5 && even < 0.1
    }

    /// Moments are asked for in their order. nil before the first fix.
    public mutating func moment(at time: Date) -> Moment? {
        guard let target else { return nil }
        let step = max(time.timeIntervalSince(now), 0)
        // The app has slept: where the rider was drawn before is long past.
        if step > 3, Geo.distance(shown, target.coord) > Self.stray { start(target, route) }
        let from = reach(now.timeIntervalSince(target.time)), to = reach(max(time, now).timeIntervalSince(target.time))
        if step > 0 {
            if let route, let goal = target.along {
                let before = along
                var gap = Spring(place: along - goal - from.way, speed: pace - from.speed)
                gap.pass(step, pull)
                let real = goal + to.way, next = min(real + gap.place, route.length)
                // Ahead of the fix the rider waits for it: nobody rides backwards. Unless they have been put in the wrong place.
                let waits = next < before && before - real < Self.stray
                along = waits ? before : next
                pace = waits ? 0 : to.speed + gap.speed
                aside.fade(step, pull * 2)
                let place = aside.isZero ? route.position(at: along).0 : route.position(at: along).0.moved(aside)
                velocity = Vector(from: shown, to: place) * (1 / step)
                shown = place
                turn(to: route.way(at: along + pace * 2 / turnPull.route, speed: even), step, turnPull.route)
            } else {
                let way = Vector(heading: target.heading)
                let offset = Vector(from: target.coord.moved(way * from.way), to: shown), slip = velocity - way * from.speed
                var x = Spring(place: offset.x, speed: slip.x), y = Spring(place: offset.y, speed: slip.y)
                x.pass(step, pull)
                y.pass(step, pull)
                shown = target.coord.moved(way * to.way + Vector(x: x.place, y: y.place))
                velocity = way * to.speed + Vector(x: x.speed, y: y.speed)
                turn(to: target.heading, step, turnPull.course)
            }
            even += (to.speed - even) * (1 - exp(-step / 3))
            now = time
        }
        return Moment(coord: shown, heading: heading, speed: even, turning: turning.magnitude)
    }
    private mutating func turn(to goal: Double, _ step: Double, _ pull: Double) {
        // The short way round.
        var gap = Spring(place: Geo.normalize(heading - goal + 180) - 180, speed: turning)
        gap.pass(step, pull)
        heading = Geo.normalize(goal + gap.place)
        turning = gap.speed
    }

    /// Something that is pulled to 0 as fast as it goes without swinging.
    private struct Spring {
        var place: Double, speed: Double
        mutating func pass(_ seconds: Double, _ pull: Double) {
            let push = speed + pull * place, left = exp(-pull * seconds)
            (place, speed) = ((place + push * seconds) * left, (speed - pull * push * seconds) * left)
        }
    }
}

/// Metres to the east and north.
struct Vector: Equatable, Sendable {
    var x: Double, y: Double
    static let zero = Vector(x: 0, y: 0)
    init(x: Double, y: Double) { self.x = x; self.y = y }
    init(from a: Coord, to b: Coord) { let o = Geo.offset(a, b); (x, y) = (o.x, o.y) }
    init(heading: Double) { (x, y) = (sin(heading * .pi / 180), cos(heading * .pi / 180)) }
    var length: Double { (x * x + y * y).squareRoot() }
    var isZero: Bool { self == .zero }
    func dot(_ o: Vector) -> Double { x * o.x + y * o.y }
    mutating func fade(_ seconds: Double, _ pull: Double) {
        self = length < 0.05 ? .zero : self * exp(-pull * seconds)
    }
    static func + (a: Vector, b: Vector) -> Vector { Vector(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: Vector, b: Vector) -> Vector { Vector(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: Vector, f: Double) -> Vector { Vector(x: a.x * f, y: a.y * f) }
}
extension Coord {
    func moved(_ v: Vector) -> Coord {
        Coord(lat + v.y / Geo.metersPerDegree, lon + v.x / (Geo.metersPerDegree * cos(lat * .pi / 180)))
    }
}

extension Route {
    /// Which way a map that turns with the ride points at `meters`: a little ahead, and further the faster it goes.
    /// The stretch also evens out the jitter of single points.
    public func way(at meters: Double, speed: Double = 0) -> Double {
        let span = min(min(max(speed * 1.5, 12), 36), length)
        let from = min(max(meters - span / 3, 0), length - span)
        return Geo.bearing(position(at: from).0, position(at: from + span).0)
    }
    func points(from: Double, to: Double) -> [Coord] {
        let from = max(from, 0), to = min(to, length)
        return [position(at: from).0] + zip(points, along).filter { $0.1 > from && $0.1 < to }.map(\.0) + [position(at: to).0]
    }
}
