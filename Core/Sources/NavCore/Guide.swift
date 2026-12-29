import Foundation

public struct Fix: Equatable, Sendable {
    public let coord: Coord
    public let accuracy: Double
    /// Metres per second; nil when unknown.
    public let speed: Double?
    public let course: Double?
    public let time: Date
    public init(coord: Coord, accuracy: Double, speed: Double?, course: Double?, time: Date = Date()) {
        self.coord = coord; self.accuracy = accuracy; self.speed = speed; self.course = course; self.time = time
    }
}

public struct RideProgress: Equatable, Sendable {
    public let along: Double
    public let coord: Coord
    public let heading: Double
    public let next: Maneuver
    public let nextIndex: Int
    public let then: Maneuver?
    public let toNext: Double
    public let left: Double
    public let secondsLeft: Double
}

public enum GuideState: Equatable, Sendable {
    /// GPS too vague to place on the route.
    case weak
    case onRoute(RideProgress)
    /// Away from the route, not yet long enough to look for a new one.
    case drifting
    case offRoute
    case arrived
}

public enum Prompt: Equatable, Sendable {
    case far(String), near(String), now(String)
    public var text: String {
        switch self { case .far(let t), .near(let t), .now(let t): return t }
    }
    public var urgent: Bool { if case .now = self { return true } else { return false } }
}

/// Matches GPS fixes to a route and decides when to speak. One instance per route.
public struct Guide: Sendable {
    public let route: Route
    /// How many of the route's stops are behind the rider.
    public private(set) var stopsPassed = 0
    public var wrongWay: Bool { wrong.active }
    /// The rider has been on the line at least once.
    public private(set) var isJoined = false
    /// Metres from the line at the last fix that was good enough to tell.
    public private(set) var away: Double?
    private var segment = 0
    private(set) var along = 0.0
    /// The furthest point reached: whoever turns round leaves the route there.
    public private(set) var furthest = 0.0
    private var off = OffRouteWatch()
    private var wrong = WrongWayWatch()
    private var spokenIndex = -1
    private var spokenLevel = 0
    /// The rider has not heard yet where this route leads.
    private var isUntold: Bool

    /// `isNew`: found on the way, so that the first turn is told at once, however far it is. `from`: the place it was asked for;
    /// a rider who is somewhere else by now needs another route, not the way to the start of this one.
    public init(_ route: Route, isNew: Bool = false, from: Coord? = nil) {
        self.route = route
        isUntold = isNew
        if let from { off = OffRouteWatch(least: Geo.distance(from, route.points[0])) }
    }

    private struct Match { var distance: Double; var along: Double; var segment: Int }

    /// The street the route runs along where the rider is, or was last.
    public var street: String { route.maneuvers.last { $0.at <= along + 5 }?.street ?? "" }

    /// Where a rider who is not following the route has left it. `times`: how often in a row they have gone against a way back.
    public func leaving(times: Int = 0) -> Leaving {
        let at = wrongWay ? furthest : along
        return Leaving(place: route.position(at: at).0, refused: route.position(at: at + 20).0, times: times)
    }

    private func match(_ fix: Fix, _ range: Range<Int>) -> Match? {
        var best: Match?
        var bestScore = Double.infinity
        for i in range {
            let a = Geo.offset(fix.coord, route.points[i]), b = Geo.offset(fix.coord, route.points[i + 1])
            let dx = b.x - a.x, dy = b.y - a.y
            let square = dx * dx + dy * dy
            let t = square > 0 ? min(max(-(a.x * dx + a.y * dy) / square, 0), 1) : 0
            let x = a.x + t * dx, y = a.y + t * dy
            let distance = (x * x + y * y).squareRoot()
            var score = distance
            // Prefer the carriageway in the direction of travel where the route passes the same place twice.
            if let course = fix.course, (fix.speed ?? 0) > 3, square > 0,
               Geo.headingGap(course, Geo.bearing(route.points[i], route.points[i + 1])) > 100 {
                score += 30
            }
            if score < bestScore {
                bestScore = score
                best = Match(distance: distance, along: route.along[i] + t * (route.along[i + 1] - route.along[i]), segment: i)
            }
        }
        return best
    }

    /// Directions of the route within reach of the fix, near where the rider is on it.
    private func headings(_ fix: Fix, _ range: Range<Int>, nearest: Double) -> [Double] {
        range.compactMap { i in
            guard route.along[i + 1] > route.along[i],
                  let m = match(fix, i..<(i + 1)), m.distance <= nearest + 25 else { return nil }
            return Geo.bearing(route.points[i], route.points[i + 1])
        }
    }

    /// Which way the rider goes, seen from the route: `ahead` is the stretch of it around them.
    private func way(_ fix: Fix, _ ahead: Range<Int>) -> OffRouteWatch.Way {
        guard let course = fix.course, let speed = fix.speed, speed >= 3 else { return .unclear }
        /// Whether a piece of the route is near and goes the rider's way, give or take so many degrees.
        func runs(_ i: Int, within reach: Double, _ most: Double, bothWays: Bool = false) -> Bool {
            let a = route.points[i], b = route.points[i + 1]
            guard route.along[i + 1] > route.along[i], Geo.away(fix.coord, from: a, to: b) <= reach else { return false }
            let gap = Geo.headingGap(course, Geo.bearing(a, b))
            return gap <= most || bothWays && gap >= 180 - most
        }
        /// The road before a turn ends at the junction: it no longer counts for a rider who is past it.
        func isBeside(_ i: Int) -> Bool {
            let p = Geo.offset(route.points[i], fix.coord), d = Geo.offset(route.points[i], route.points[i + 1])
            let length = (d.x * d.x + d.y * d.y).squareRoot(), along = (p.x * d.x + p.y * d.y) / length
            return along >= -10 && along <= length + 10
        }
        if ahead.contains(where: { runs($0, within: OffRouteWatch.corridor(fix.accuracy, isAlong: true), 30) && isBeside($0) }) { return .along }
        let reach = OffRouteWatch.corridor(fix.accuracy)
        let fits = (0..<route.points.count - 1).contains { runs($0, within: reach, 60, bothWays: true) && isBeside($0) }
        return fits || fix.accuracy > 25 ? .unclear : .parting
    }

    public mutating func update(_ fix: Fix) -> (GuideState, Prompt?) {
        guard fix.coord.isValid, fix.accuracy >= 0, fix.accuracy <= 65 else { return (.weak, nil) }
        let last = route.points.count - 1
        var ahead = segment
        while ahead < last, route.along[ahead] < along + 1500 { ahead += 1 }
        let window = max(0, segment - 3)..<max(ahead, segment + 1)
        let way = way(fix, window), reach = OffRouteWatch.corridor(fix.accuracy, isAlong: way == .along)
        var found = match(fix, window)
        if found.map({ $0.distance > reach }) ?? true { found = match(fix, 0..<last) }

        away = found?.distance
        passStops(fix, along: nil)
        switch off.judge(fix, distance: found?.distance, isJoined: isJoined, way: way) {
        case .waiting: return (.drifting, nil)
        case .left: return (.offRoute, nil)
        case .onRoute: break
        }
        guard let hit = found else { return (.drifting, nil) }
        isJoined = true
        wrong.judge(fix, headings: headings(fix, window, nearest: hit.distance))

        // Standing GPS noise must not move the rider backwards.
        along = hit.along < along && along - hit.along < 25 ? along : hit.along
        furthest = max(furthest, along)
        passStops(fix, along: along)
        let (coord, index) = route.position(at: along)
        segment = index
        let left = route.length - along
        if left < 30, Geo.distance(fix.coord, route.points[last]) < 40 { return (.arrived, nil) }

        let nextIndex = route.maneuvers.firstIndex { $0.at > along + 5 && $0.turn != .depart } ?? route.maneuvers.count - 1
        let next = route.maneuvers[nextIndex]
        let progress = RideProgress(
            along: along, coord: coord, heading: Geo.bearing(route.points[index], route.points[index + 1]),
            next: next, nextIndex: nextIndex,
            then: nextIndex + 1 < route.maneuvers.count ? route.maneuvers[nextIndex + 1] : nil,
            toNext: max(0, next.at - along), left: left, secondsLeft: route.secondsLeft(from: along))
        // Directions make no sense while riding away from the turn.
        return (.onRoute(progress), wrongWay ? nil : prompt(progress, speed: fix.speed ?? 0))
    }

    /// A stop counts once the rider reaches it on the route, or stands within 40 m of it.
    private mutating func passStops(_ fix: Fix, along: Double?) {
        while stopsPassed < route.stops.count {
            let stop = route.stops[stopsPassed]
            let beyond = along.map { $0 > stop - 25 } ?? false
            let standing = (fix.speed ?? 0) < 1.5 && Geo.distance(fix.coord, route.position(at: stop).0) < 40
            guard beyond || standing else { return }
            stopsPassed += 1
        }
    }

    private mutating func prompt(_ p: RideProgress, speed: Double) -> Prompt? {
        let v = min(max(speed, 0), 40)
        let nowAt = min(max(v * 2.5, 20), 60), nearAt = min(max(v * 12, 100), 300), farAt = min(max(v * 30, 400), 1200)
        let level = p.toNext <= nowAt ? 3 : p.toNext <= nearAt ? 2 : p.toNext <= farAt ? 1 : 0
        if p.nextIndex != spokenIndex {
            spokenIndex = p.nextIndex
            // A turn that appears already inside the "far" band goes straight to the nearer prompts.
            spokenLevel = p.toNext < farAt - 100 ? 1 : 0
        }
        if isUntold {
            isUntold = false
            // The nearer word would follow while this one is still in the air: it counts for both.
            spokenLevel = max(p.toNext - nearAt < max(v, 5) * 8 ? 2 : 1, level)
            return level == 3 ? .now(p.next.text) : .near("Đường mới. Sau \(Say.distance(p.toNext)), \(Say.lower(p.next.text))")
        }
        // Arriving has its own message.
        guard level > spokenLevel, !(level == 3 && p.next.turn == .arrive) else { return nil }
        spokenLevel = level
        var text = p.next.text
        if level == 3 {
            if let then = p.then, then.at - p.next.at < 80 { text += ", rồi \(Say.lower(then.text))" }
            return .now(text)
        }
        text = "Sau \(Say.distance(p.toNext)), \(Say.lower(text))"
        return level == 2 ? .near(text) : .far(text)
    }
}

public enum Say {
    public static func lower(_ s: String) -> String { s.prefix(1).lowercased() + s.dropFirst() }
    /// "a", "a và b", "a, b và c".
    static func list(_ words: [String]) -> String {
        words.count < 2 ? words.joined() : words.dropLast().joined(separator: ", ") + " và " + words[words.count - 1]
    }

    /// For speech: "250 mét", "1,2 ki lô mét". Rounded down: better early than late.
    public static func distance(_ m: Double) -> String {
        if m >= 1000 { return number(m) + " ki lô mét" }
        let step = m >= 100 ? 50.0 : 10.0
        return "\(max(Int((m / step).rounded(.down) * step), 10)) mét"
    }
    /// For screens: "250 m", "1,2 km".
    public static func short(_ m: Double) -> String {
        guard m < 1000 else { return number(m) + " km" }
        let step = m >= 100 ? 50.0 : 10.0
        return "\(min(Int((m / step).rounded() * step), 950)) m"
    }
    public static func duration(_ s: Double) -> String {
        let minutes = Int((s / 60).rounded())
        if minutes < 1 { return "1 phút" }
        return minutes < 60 ? "\(minutes) phút" : "\(minutes / 60) giờ \(minutes % 60) phút"
    }
    /// The whole minutes that `duration` shows, in seconds: 22 beside 21 minutes has to be "+1 phút", whatever the seconds say.
    public static func minutes(_ s: Double) -> Double { (s / 60).rounded() * 60 }
    /// How much longer or shorter one way takes than another: "+5 phút", "−1 giờ 10 phút".
    public static func gap(_ s: Double) -> String {
        abs(s) < 30 ? "như nhau" : (s > 0 ? "+" : "−") + duration(abs(s))
    }
    /// For small screens: "12 phút", "1:05 giờ".
    public static func brief(_ s: Double) -> String {
        let minutes = max(1, Int((s / 60).rounded()))
        return minutes < 60 ? "\(minutes) phút" : String(format: "%d:%02d giờ", minutes / 60, minutes % 60)
    }
    private static func number(_ m: Double) -> String {
        let tenths = Int((m / 100).rounded())
        if tenths >= 1000 || tenths % 10 == 0 { return "\((tenths + 5) / 10)" }
        return "\(tenths / 10),\(tenths % 10)"
    }
}
