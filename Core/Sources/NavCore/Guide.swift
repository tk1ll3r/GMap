import Foundation

public struct Fix: Sendable {
    public let coord: Coord
    public let accuracy: Double
    /// Metres per second; nil when unknown.
    public let speed: Double?
    public let course: Double?
    public init(coord: Coord, accuracy: Double, speed: Double?, course: Double?) {
        self.coord = coord; self.accuracy = accuracy; self.speed = speed; self.course = course
    }
}

public struct Progress: Equatable, Sendable {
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
    case onRoute(Progress)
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
public struct Guide {
    public let route: Route
    private var segment = 0
    private var along = 0.0
    private var misses = 0
    private var spokenIndex = -1
    private var spokenLevel = 0

    public init(_ route: Route) { self.route = route }

    private struct Match { var distance: Double; var along: Double; var segment: Int }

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

    public mutating func update(_ fix: Fix) -> (GuideState, Prompt?) {
        guard fix.coord.isValid, fix.accuracy >= 0, fix.accuracy <= 65 else { return (.weak, nil) }
        let limit = max(35, fix.accuracy * 1.5)
        let last = route.points.count - 1
        var ahead = segment
        while ahead < last, route.along[ahead] < along + 1500 { ahead += 1 }
        var found = match(fix, max(0, segment - 3)..<max(ahead, segment + 1))
        if found.map({ $0.distance > limit }) ?? true { found = match(fix, 0..<last) }
        guard let hit = found, hit.distance <= limit else {
            misses += 1
            return (misses >= 4 ? .offRoute : .drifting, nil)
        }
        misses = 0
        // Standing GPS noise must not move the rider backwards.
        along = hit.along < along && along - hit.along < 25 ? along : hit.along
        let (coord, index) = route.position(at: along)
        segment = index
        let left = route.length - along
        if left < 30, Geo.distance(fix.coord, route.points[last]) < 40 { return (.arrived, nil) }

        let nextIndex = route.maneuvers.firstIndex { $0.at > along + 5 && $0.turn != .depart } ?? route.maneuvers.count - 1
        let next = route.maneuvers[nextIndex]
        let toNext = max(0, next.at - along)
        let progress = Progress(
            along: along, coord: coord, heading: Geo.bearing(route.points[index], route.points[index + 1]),
            next: next, nextIndex: nextIndex,
            then: nextIndex + 1 < route.maneuvers.count ? route.maneuvers[nextIndex + 1] : nil,
            toNext: toNext, left: left, secondsLeft: route.secondsLeft(from: along))
        return (.onRoute(progress), prompt(progress, speed: fix.speed ?? 0))
    }

    private mutating func prompt(_ p: Progress, speed: Double) -> Prompt? {
        let v = min(max(speed, 0), 40)
        let nowAt = min(max(v * 4, 35), 120), nearAt = min(max(v * 16, 180), 500), farAt = 1000.0
        let level = p.toNext <= nowAt ? 3 : p.toNext <= nearAt ? 2 : p.toNext <= farAt ? 1 : 0
        if p.nextIndex != spokenIndex {
            spokenIndex = p.nextIndex
            // A turn that appears already inside the "far" band goes straight to the nearer prompts.
            spokenLevel = p.toNext < farAt - 100 ? 1 : 0
        }
        guard level > spokenLevel else { return nil }
        spokenLevel = level
        var text = p.next.text
        if level == 3 {
            if let then = p.then, then.at - p.next.at < 80, p.next.turn != .arrive { text += ", rồi \(Say.lower(then.text))" }
            return .now(text)
        }
        text = "Sau \(Say.distance(p.toNext)), \(Say.lower(text))"
        return level == 2 ? .near(text) : .far(text)
    }
}

public enum Say {
    static func lower(_ s: String) -> String { s.prefix(1).lowercased() + s.dropFirst() }

    /// For speech: "250 mét", "1,2 ki lô mét".
    public static func distance(_ m: Double) -> String {
        if m >= 1000 { return number(m) + " ki lô mét" }
        return "\(rounded(m)) mét"
    }
    /// For screens: "250 m", "1,2 km".
    public static func short(_ m: Double) -> String {
        m >= 1000 ? number(m) + " km" : "\(rounded(m)) m"
    }
    public static func duration(_ s: Double) -> String {
        let minutes = Int((s / 60).rounded())
        if minutes < 1 { return "1 phút" }
        return minutes < 60 ? "\(minutes) phút" : "\(minutes / 60) giờ \(minutes % 60) phút"
    }
    private static func number(_ m: Double) -> String {
        let tenths = Int((m / 100).rounded())
        if tenths >= 1000 || tenths % 10 == 0 { return "\((tenths + 5) / 10)" }
        return "\(tenths / 10),\(tenths % 10)"
    }
    private static func rounded(_ m: Double) -> Int {
        let step = m >= 100 ? 50.0 : 10.0
        return min(Int((m / step).rounded() * step), 950)
    }
}
