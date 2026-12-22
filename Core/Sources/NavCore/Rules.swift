import Foundation

/// Drops positions that cannot be right: older than the last one, or a jump no vehicle can make.
public struct FixFilter {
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

/// Decides when a rider has really left the route, so that one bad fix or a stop at a shop starts nothing.
struct OffRouteWatch {
    enum Verdict: Equatable { case onRoute, waiting, left }
    private var evidence = 0
    private var lastEvidence: Date?

    /// How far from the line still counts as being on it.
    static func corridor(_ accuracy: Double) -> Double { max(35, accuracy * 1.5) }

    /// `distance` nil: nowhere near the route.
    mutating func judge(_ fix: Fix, distance: Double?) -> Verdict {
        if let distance, distance <= Self.corridor(fix.accuracy) {
            self = OffRouteWatch()
            return .onRoute
        }
        guard fix.accuracy <= 40 else { return .waiting }
        // Standing next to the road: fuel, a shop, a parking place.
        if let speed = fix.speed, speed < 1.5, distance.map({ $0 <= 100 }) ?? false { return .waiting }
        if let lastEvidence, fix.time.timeIntervalSince(lastEvidence) < 0.8 { return .waiting }
        lastEvidence = fix.time
        evidence += 1
        return evidence >= 2 ? .left : .waiting
    }
}

/// Notices riding against the route, once per time it happens.
struct WrongWayWatch {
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

/// Spaces out requests for a new route: 6, then 15, then every 30 seconds until the rider is back on one.
public struct RerouteClock {
    private var asked: Date?
    private var attempts = 0
    public init() {}

    public mutating func mayAsk(_ now: Date) -> Bool {
        let waits = [6.0, 15, 30]
        if let asked, now.timeIntervalSince(asked) < waits[min(max(attempts - 1, 0), 2)] { return false }
        asked = now
        attempts += 1
        return true
    }
    public mutating func onRoute() { attempts = 0 }
}
