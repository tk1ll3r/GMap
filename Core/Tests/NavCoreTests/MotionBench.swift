import Foundation
import XCTest
@testable import NavCore

/// A made-up ride along a real route: it speeds up, slows down for turns and waits at lights. The GPS sees it once a second, late,
/// some metres off, and sometimes not at all.
struct MadeUpRide {
    let route: Route
    /// Metres along the route, every hundredth of a second.
    private(set) var along: [Double] = []
    struct Seen { let at: Double; let fix: Fix }
    private(set) var seen: [Seen] = []
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    var seconds: Double { Double(along.count) / 100 }

    static func route(_ name: String = "route") throws -> Route {
        try Route.parse(Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))))[0]
    }
    /// `noise`: metres; 0 for a perfect GPS. `to`: metres; the ride ends there.
    init(_ route: Route, kph: Double = 30, noise: Double = 4, seed: UInt64 = 1, to end: Double = .infinity) {
        self.route = route
        let end = min(end, route.length - 1), stops = Array(stride(from: 600.0, to: end - 50, by: 900))
        let most = kph / 3.6
        // As fast as each metre allows: braking with 2 m/s², speeding up with 1.5.
        var limit = (0...Int(route.length)).map { m -> Double in
            let bend = Geo.headingGap(Geo.bearing(route.position(at: Double(m) - 6).0, route.position(at: Double(m)).0),
                                      Geo.bearing(route.position(at: Double(m)).0, route.position(at: Double(m) + 6).0))
            return bend > 40 ? min(4, most) : most
        }
        for i in limit.indices.dropLast().reversed() { limit[i] = min(limit[i], (limit[i + 1] * limit[i + 1] + 4).squareRoot()) }
        for stop in stops { for m in 0...Int(stop) { limit[m] = min(limit[m], (4 * (stop - Double(m))).squareRoot()) } }
        var m = 0.0, v = 0.0, waits = stops.map { _ in 12.0 }
        while m < end {
            along.append(m)
            if let i = stops.firstIndex(where: { abs($0 - m) < 1.2 }), waits[i] > 0 {
                v = 0
                waits[i] -= 0.01
                continue
            }
            v = min(v + 0.015, max(limit[Int(m)], 0.5))
            m += v * 0.01
        }
        look(noise, seed)
    }
    func position(at t: Double) -> Coord { route.position(at: along[min(max(Int(t * 100), 0), along.count - 1)]).0 }
    func speed(at t: Double) -> Double {
        let i = min(max(Int(t * 100), 0), along.count - 1), j = max(i - 20, 0)
        return i > j ? (along[i] - along[j]) / Double(i - j) * 100 : 0
    }
    private mutating func look(_ noise: Double, _ seed: UInt64) {
        var random = Dice(seed), off = Vector(x: noise * random.normal(), y: noise * random.normal())
        for second in 1..<Int(seconds) {
            let t = Double(second)
            // The error wanders over some twenty seconds.
            let keep = exp(-1.0 / 20), fresh = noise * (1 - keep * keep).squareRoot()
            off = off * keep + Vector(x: random.normal(), y: random.normal()) * fresh
            if noise > 0, random.next() < 0.02 { continue }
            let shake = noise > 0 ? 0.7 : 0
            let late = noise > 0 ? 0.5 : 0, speed = max(speed(at: t - late) + (noise > 0 ? 0.25 * random.normal() : 0), 0)
            let coord = position(at: t).moved(off + Vector(x: random.normal(), y: random.normal()) * shake)
            let course = Geo.bearing(position(at: t - late - 0.4), position(at: t - late + 0.4)) + (noise > 0 ? 3 * random.normal() : 0)
            seen.append(Seen(at: t + (noise > 0 ? 0.05 + 0.3 * random.next() : 0),
                             fix: Fix(coord: coord, accuracy: 5, speed: speed, course: speed > 1.5 ? Geo.normalize(course) : nil, time: Self.start + t)))
        }
    }
}
struct Dice {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x2545_f491_4f6c_dd1d }
    mutating func next() -> Double {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
    mutating func normal() -> Double { (-2 * log(max(next(), 1e-12))).squareRoot() * cos(2 * .pi * next()) }
}

/// Ways to draw a ride between two fixes.
protocol Drawer {
    mutating func follow(_ p: RideMotion.Place, on route: Route?, seenAt: Double)
    /// Where the rider and the middle of the map are drawn, and which way is up.
    mutating func draw(_ t: Double) -> (rider: Coord, map: Coord, heading: Double)?
}
/// Version 1.3: the arrow jumps to the fix, the map follows within 0.9 seconds.
struct Jumping: Drawer {
    private var place: RideMotion.Place?, from: (Coord, Double)?, at = 0.0
    mutating func follow(_ p: RideMotion.Place, on route: Route?, seenAt: Double) {
        let now = draw(seenAt)
        from = now.map { ($0.map, $0.heading) }
        (place, at) = (p, seenAt)
    }
    func draw(_ t: Double) -> (rider: Coord, map: Coord, heading: Double)? {
        guard let place else { return nil }
        guard let from else { return (place.coord, place.coord, place.heading) }
        let part = min(max((t - at) / 0.9, 0), 1)
        return (place.coord, from.0.moved(Vector(from: from.0, to: place.coord) * part), from.1 + (Geo.normalize(place.heading - from.1 + 180) - 180) * part)
    }
}
/// Evenly to where the rider will be when the next fix is due; there it waits.
struct Gliding: Drawer {
    private var from: (Coord, Double)?, to: (Coord, Double)?, at = 0.0, takes = 1.0, last: Double?
    mutating func follow(_ p: RideMotion.Place, on route: Route?, seenAt: Double) {
        let now = draw(seenAt)
        takes = min(max(last.map { seenAt - $0 } ?? 1, 0.2), 1.5)
        last = seenAt
        let ahead = p.speed >= 1.5 ? p.speed * takes : 0
        let goal = p.along.flatMap { a in route.map { $0.position(at: a + ahead).0 } } ?? Geo.move(p.coord, bearing: p.heading, meters: ahead)
        let way = p.along.flatMap { a in route.map { $0.way(at: a + ahead, speed: p.speed) } } ?? p.heading
        let isFar = now.map { Geo.distance($0.rider, goal) > 30 } ?? true
        from = isFar ? (goal, way) : now.map { ($0.rider, $0.heading) }
        (to, at) = ((goal, way), seenAt)
    }
    func draw(_ t: Double) -> (rider: Coord, map: Coord, heading: Double)? {
        guard let from, let to else { return nil }
        let part = min(max((t - at) / takes, 0), 1), c = from.0.moved(Vector(from: from.0, to: to.0) * part)
        return (c, c, from.1 + (Geo.normalize(to.1 - from.1 + 180) - 180) * part)
    }
}
/// Goes on along the road; what the new fix says otherwise fades in within half a second.
struct Fading: Drawer {
    var takes = 0.5
    private var place: RideMotion.Place?, route: Route?, error = 0.0, at = 0.0
    init(takes: Double = 0.5) { self.takes = takes }
    private func along(_ p: RideMotion.Place, _ t: Double) -> Double {
        (p.along ?? 0) + p.speed * min(max(t - p.time.timeIntervalSince(MadeUpRide.start), 0), 1.5)
    }
    private func shown(_ t: Double) -> Double? { place.map { along($0, t) + error * max(1 - (t - at) / takes, 0) } }
    mutating func follow(_ p: RideMotion.Place, on route: Route?, seenAt: Double) {
        error = shown(seenAt).map { $0 - along(p, seenAt) } ?? 0
        (place, self.route, at) = (p, route, seenAt)
    }
    func draw(_ t: Double) -> (rider: Coord, map: Coord, heading: Double)? {
        guard let route, let place, let m = shown(t) else { return nil }
        let c = route.position(at: m).0
        return (c, c, route.way(at: m, speed: place.speed))
    }
}
struct Springing: Drawer {
    var motion = RideMotion()
    mutating func follow(_ p: RideMotion.Place, on route: Route?, seenAt: Double) { motion.follow(p, on: route) }
    mutating func draw(_ t: Double) -> (rider: Coord, map: Coord, heading: Double)? {
        motion.moment(at: MadeUpRide.start + t).map { ($0.coord, $0.coord, $0.heading) }
    }
}

struct MotionResult {
    var score = MotionScore([])
    /// Metres between the drawn and the real place; degrees between the drawn and the real direction.
    var errors: [Double] = [], angles: [Double] = []
    /// By how much the speed of turning changes from frame to frame, in degrees a second.
    var jerks: [Double] = []

    /// 0.39 metres to a point: the map at 30 km/h, seen from straight above.
    static let point = 0.39
    init(_ ride: MadeUpRide, _ drawer: Drawer, onRoute: Bool = true, fps: Double = 60) {
        var drawer = drawer, guide = Guide(ride.route), frames: [MotionScore.Frame] = [], next = 0, course = 0.0, last: (heading: Double, turning: Double)?
        let origin = ride.route.points[0]
        for i in 0..<Int((ride.seconds - 2) * fps) {
            let t = Double(i) / fps
            while next < ride.seen.count, ride.seen[next].at <= t {
                let seen = ride.seen[next], fix = seen.fix
                next += 1
                if let c = fix.course { course = c }
                var place = RideMotion.Place(coord: fix.coord, heading: course, speed: fix.speed ?? 0, time: fix.time)
                if onRoute {
                    guard case .onRoute(let p) = guide.update(fix).0 else { continue }
                    (place.coord, place.heading, place.along) = (p.coord, p.heading, p.along)
                }
                drawer.follow(place, on: onRoute ? ride.route : nil, seenAt: seen.at)
            }
            guard let d = drawer.draw(t) else { continue }
            let map = Vector(from: origin, to: d.map), rider = Vector(from: d.map, to: d.rider)
            frames.append(.init(time: t, x: map.x / Self.point, y: map.y / Self.point, riderX: rider.x / Self.point, riderY: rider.y / Self.point))
            let m = ride.along[min(Int(t * 100), ride.along.count - 1)]
            errors.append(Geo.distance(d.rider, ride.position(at: t)))
            angles.append(Geo.headingGap(d.heading, ride.route.way(at: m, speed: ride.speed(at: t))))
            let turning = last.map { (Geo.normalize(d.heading - $0.heading + 180) - 180) * fps } ?? 0
            if let last { jerks.append(abs(turning - last.turning)) }
            last = (d.heading, turning)
        }
        score = MotionScore(frames)
    }
    static let head = "| | đứng yên | lùi | chòng chành | mũi tên lệch (điểm) | sai chỗ p50 | p95 (m) | sai hướng p95 (độ) | giật khi xoay p99 (độ/s mỗi khung) |"
    func line(_ name: String) -> String {
        func n(_ v: Double, _ digits: Int = 1) -> String { String(format: "%.\(digits)f", v) }
        return "| \(name) | \(n(score.still * 100))% | \(n(score.back * 100))% | \(n(score.waver, 2)) | \(n(score.stray)) | "
            + "\(n(MotionScore.at(0.5, errors))) | \(n(MotionScore.at(0.95, errors))) | \(n(MotionScore.at(0.95, angles), 0)) | \(n(MotionScore.at(0.99, jerks), 0)) |"
    }
}

final class MotionBench: XCTestCase {
    /// MOTION_BENCH=1 prints how the ways to draw a ride compare.
    func testCompare() throws {
        guard ProcessInfo.processInfo.environment["MOTION_BENCH"] != nil else { throw XCTSkip("MOTION_BENCH=1") }
        let route = try MadeUpRide.route(), town = try MadeUpRide.route("stops"), ways: [(String, Drawer)] = [("nhảy (1.3)", Jumping()), ("lướt đều", Gliding()), ("tan 0,5 s", Fading()), ("tan 1 s", Fading(takes: 1)), ("lò xo", Springing())]
        for (name, ride) in [("GPS hoàn hảo", MadeUpRide(route, noise: 0)), ("GPS lệch 4 m", MadeUpRide(route)), ("GPS lệch 4 m, 50 km/h", MadeUpRide(route, kph: 50, seed: 2)),
                             ("GPS lệch 4 m, nhiều chỗ rẽ", MadeUpRide(town, seed: 4)), ("GPS lệch 8 m, nhiều chỗ rẽ", MadeUpRide(town, noise: 8, seed: 5))] {
            print("SIM \(name)\nSIM \(MotionResult.head)")
            for (way, drawer) in ways { print("SIM " + MotionResult(ride, drawer).line(way)) }
        }
        // How hard the spring pulls: evenness against nearness.
        print("SIM Độ cứng, trung bình 6 chuyến GPS lệch 4 m\nSIM | kéo | đứng yên | chòng chành | sai chỗ p50 | p95 (m) | sai hướng p95 (độ) |")
        let rides = (1...3).flatMap { [MadeUpRide(route, seed: UInt64($0)), MadeUpRide(town, kph: 50, seed: UInt64($0))] }
        for pull in [1, 1.5, 2, 3] {
            let all = rides.map { ride -> MotionResult in
                var s = Springing()
                s.motion.pull = pull
                return MotionResult(ride, s)
            }
            func mean(_ f: (MotionResult) -> Double) -> String { String(format: "%.2f", all.reduce(0) { $0 + f($1) } / Double(all.count)) }
            print("SIM | \(pull) | \(mean { $0.score.still * 100 })% | \(mean { $0.score.waver }) | \(mean { MotionScore.at(0.5, $0.errors) }) | "
                + "\(mean { MotionScore.at(0.95, $0.errors) }) | \(mean { MotionScore.at(0.95, $0.angles) }) |")
        }
        let ride = MadeUpRide(route, seed: 3)
        print("SIM Không có tuyến\nSIM \(MotionResult.head)")
        for (way, drawer) in ways where !(drawer is Fading) { print("SIM " + MotionResult(ride, drawer, onRoute: false).line(way)) }
    }
}
