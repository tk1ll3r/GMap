import Foundation

/// Drops positions that cannot be right: older than the last one, or a jump no vehicle can make.
public struct FixFilter: Sendable {
    private var last: Fix?
    public init() {}

    public mutating func accept(_ fix: Fix) -> Bool {
        guard fix.coord.isValid, fix.accuracy >= 0, fix.accuracy.isFinite else { return false }
        if let last {
            let gap = fix.time.timeIntervalSince(last.time)
            guard gap >= 0 else { return false }
            let sharper = fix.accuracy * 2 < last.accuracy
            if gap <= 5, fix.accuracy > 20, !sharper {
                let speed = ((last.speed ?? 0) + (fix.speed ?? last.speed ?? 0)) / 2
                guard Geo.distance(last.coord, fix.coord) <= fix.accuracy + gap * max(5, speed) else { return false }
            }
        }
        last = fix
        return true
    }
}

/// Decides when a rider has really left the route, so that one bad fix or a stop at a shop starts nothing. The numbers were chosen
/// on simulated rides over 1200 km of real routes, with GPS as in the open, in town and between tall houses.
struct OffRouteWatch: Sendable {
    enum Verdict: Equatable { case onRoute, waiting, left }
    /// Which way the rider goes, seen from the route: the same way, where none of its roads goes, or nobody can tell.
    enum Way: Equatable { case along, parting, unclear }
    private var evidence = 0
    private var lastEvidence: Date?
    /// The fix before: metres from the line, and when.
    private var last = 0.0, lastFix = Date.distantPast
    /// The nearest so far on the way to the start of the route.
    private var least: Double
    init(least: Double = .infinity) { self.least = least }

    /// How far from the line still counts as being on it. Where the GPS wavers, whoever goes the same way as the route is given more room.
    static func corridor(_ accuracy: Double, isAlong: Bool = false) -> Double { max(35, accuracy * (isAlong ? 2.2 : 1.5)) }

    /// `distance` nil: nowhere near the route. `isJoined`: the rider has been on it before.
    mutating func judge(_ fix: Fix, distance: Double?, isJoined: Bool = true, way: Way = .unclear) -> Verdict {
        let distance = distance ?? .infinity, seconds = min(max(fix.time.timeIntervalSince(lastFix), 0.5), 2)
        let farther = distance - last
        defer { (last, lastFix) = (distance, fix.time) }
        if distance <= Self.corridor(fix.accuracy, isAlong: way == .along) {
            // Straight on where the route turns off: no need to wait for the end of the corridor.
            guard way == .parting, isJoined, distance >= max(20, fix.accuracy * 1.2), farther > max(2, (fix.speed ?? 0) * seconds / 2) else {
                self = OffRouteWatch()
                return .onRoute
            }
        } else {
            guard fix.accuracy <= 40 || distance > fix.accuracy * 3 else { return .waiting }
            // Standing next to the road: fuel, a shop, a parking place.
            if isJoined, let speed = fix.speed, speed < 1.5, distance <= 100 { return .waiting }
            // Out of a house or an alley to where the route begins.
            least = min(least, distance)
            if !isJoined, distance <= least + 40 || farther < -max(2, (fix.speed ?? 0) * seconds / 2) { return .waiting }
        }
        if let lastEvidence, fix.time.timeIntervalSince(lastEvidence) < 0.8 { return .waiting }
        lastEvidence = fix.time
        evidence += 1
        return evidence >= 2 ? .left : .waiting
    }
}

/// Notices riding against the route, once per time it happens.
struct WrongWayWatch: Sendable {
    private var evidence = 0
    private var lastEvidence: Date?
    private(set) var active = false

    /// `headings`: every stretch of the route the rider may be on here. A road travelled both ways has two.
    mutating func judge(_ fix: Fix, headings: [Double]) {
        guard let course = fix.course, let speed = fix.speed, speed >= 2, fix.accuracy <= 30, !headings.isEmpty else {
            evidence = 0
            lastEvidence = nil
            return
        }
        let gap = headings.map { Geo.headingGap($0, course) }.min()!
        if gap < 135 {
            evidence = 0
            lastEvidence = nil
            if gap <= 45 { active = false }
            return
        }
        if let lastEvidence, fix.time.timeIntervalSince(lastEvidence) < 0.8 { return }
        lastEvidence = fix.time
        evidence += 1
        if evidence >= 2 { active = true }
    }
}

/// Spaces out requests for a new route: 4 seconds, 8, then every 15 until the rider is back on one.
public struct RerouteClock: Sendable {
    private var asked: Date?
    private var attempts = 0
    public init() {}

    public mutating func mayAsk(_ now: Date) -> Bool {
        let waits = [4.0, 8, 15]
        if let asked, now.timeIntervalSince(asked) < waits[min(max(attempts - 1, 0), 2)] { return false }
        asked = now
        attempts += 1
        return true
    }
    public mutating func onRoute() { attempts = 0 }
}
