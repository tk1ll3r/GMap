import Foundation
import NavCore
import XCTest
@testable import BandLink
@testable import BandMap

/// A ride over a made-up link: how old are the words on the glass, and how long does a new arrow take?
/// LINK_BENCH=<file.csv> goes through all conditions and writes them down.
/// LINK_BENCH_CUTS="1500,6,2,3;…": characters in a piece, pieces in a picture, pieces under way, pictures not yet reported.
final class LinkBench: XCTestCase {
    struct Case { var rate = 7000.0, busy = 0.1, loss = 0.0, every = 2.0, size = 3000, pieces = 3, atOnce = TransportPolicy().pictures, unread = 3 }
    struct Score {
        var repeats = 0
        /// Seconds since the fix the words belong to, twenty times a second.
        var ages: [Double] = []
        /// Seconds from a new arrow on the phone to the same on the glass; those that never came count as the whole time they were wanted.
        var arrows: [Double] = []
        var pictures = 0, updates = 0, seconds = 0.0
        static func at(_ share: Double, _ all: [Double]) -> Double { all.isEmpty ? 0 : all.sorted()[min(Int(Double(all.count) * share), all.count - 1)] }
        static func + (a: Self, b: Self) -> Self {
            Score(repeats: a.repeats + b.repeats, ages: a.ages + b.ages, arrows: a.arrows + b.arrows, pictures: a.pictures + b.pictures, updates: a.updates + b.updates, seconds: a.seconds + b.seconds)
        }
    }
    /// The app's own order: a fix brings the place on the map, then the words. A timer of its own tries the words again every second.
    /// `every`: seconds from one new picture to the next. The page reports a picture once it is stored; `unread` may be on their way.
    static func ride(_ c: Case, seconds: Double = 120, seed: UInt64 = 1) -> Score {
        var policy = TransportPolicy()
        policy.pictures = c.atOnce
        let l = SlowLink(seed: seed, policy: policy)
        l.rate = c.rate
        l.loss = c.loss
        l.page.pace = 0.03
        l.page.busy = c.busy
        var score = Score(), fix = 0, arrow = 0, wantedAt = l.now, start = l.now
        var wanted = 0, sent = 0, piece = 0, fixAt = 0.0, tickAt = l.random.next(), turnAt = 5.0, sampleAt = 0.0
        func words() -> [String: WireValue] {
            ["fix": .int(fix), "turn": .int(arrow), "dist": .text("\(300 - fix % 300) m"), "kph": .int(30 + fix % 7), "trip": .text("\(fix % 60) phút · 12:30")]
        }
        start = l.now
        l.pass(seconds) { t in
            if t >= turnAt {
                turnAt += 6 + 6 * l.random.next()
                if (l.page.shown["turn"] as? Int ?? 0) != arrow { score.arrows.append(l.now.timeIntervalSince(wantedAt)) }
                arrow += 1
                wantedAt = l.now
                fixAt = t
            }
            if t >= fixAt {
                fixAt += 1
                fix = Int((t * 100).rounded())
                l.link.map(["k": "pos", "x": .int(fix), "y": 100, "a": 45, "to": .list([.list([1100, 1200, 45]), .list([1130, 1200, 45]), .list([1160, 1210, 50])])], urgent: true)
                l.face(words())
            }
            // The app looks four times a second whether a second has passed: half the time it has not quite.
            if t >= tickAt { tickAt += l.random.next() < 0.5 ? 1 : 1.25; l.face(words()) }
            wanted = Int(t / c.every) + 1
            while l.session.hasRoom, sent < wanted, sent - l.page.stored < c.unread {
                l.piece(piece, of: c.pieces, size: c.size)
                piece += 1
                if piece == c.pieces { piece = 0; sent += 1 }
            }
            if t >= sampleAt {
                sampleAt += 0.05
                if t > 3 { score.ages.append(l.now.timeIntervalSince(start) - Double(l.page.shown["fix"] as? Int ?? 0) / 100) }
            }
            if wantedAt != .distantFuture, arrow > 0, l.page.shown["turn"] as? Int == arrow {
                score.arrows.append(l.now.timeIntervalSince(wantedAt))
                wantedAt = .distantFuture
            }
        }
        score.pictures = l.page.pictures
        score.updates = l.page.updates
        score.seconds = seconds
        score.repeats = l.session.linkStats.retries
        return score
    }
    static func line(_ name: String, _ c: Case, _ s: Score) -> String {
        func n(_ v: Double) -> String { String(format: "%.2f", v) }
        return [name, "\(Int(c.rate))", n(c.busy), n(c.loss), n(c.every), "\(c.size)", n(Score.at(0.5, s.ages)), n(Score.at(0.95, s.ages)), n(Score.at(0.99, s.ages)),
                n(Score.at(0.5, s.arrows)), n(Score.at(0.95, s.arrows)), n(s.arrows.max() ?? 0), "\(s.arrows.count)", n(Double(s.pictures) * 60 / s.seconds), n(Double(s.repeats) * 60 / s.seconds)].joined(separator: ",")
    }
    static let head = "name,bytes/s,busy,loss,picture every,piece,age p50,age p95,age p99,arrow p50,arrow p95,arrow max,arrows,pictures/min,repeats/min"

    func testRides() throws {
        guard let file = ProcessInfo.processInfo.environment["LINK_BENCH"] else { throw XCTSkip("LINK_BENCH=<file.csv>") }
        let prefix = ProcessInfo.processInfo.environment["LINK_BENCH_NAME"] ?? "now"
        // 9 KB of text for each picture, however it is cut.
        let cuts = (ProcessInfo.processInfo.environment["LINK_BENCH_CUTS"] ?? "1500,6,2,3").split(separator: ";").map { $0.split(separator: ",").compactMap { Int($0) } }
        var cases: [(name: String, c: Case)] = []
        for cut in cuts { for every in [2.0, 0.5] { for rate in [3500.0, 7000, 14000] { for busy in [0.1, 0.6, 0.9] { for loss in [0.0, 0.02] {
            cases.append(("\(prefix) \(cut[0])x\(cut[2])/\(cut[3])", Case(rate: rate, busy: busy, loss: loss, every: every, size: cut[0], pieces: cut[1], atOnce: cut[2], unread: cut[3])))
        } } } } }
        let seeds = 3, lock = NSLock()
        var scores = Array(repeating: Score(), count: cases.count)
        DispatchQueue.concurrentPerform(iterations: cases.count * seeds) { i in
            let s = Self.ride(cases[i / seeds].c, seed: UInt64(i % seeds + 1))
            lock.lock()
            scores[i / seeds] = scores[i / seeds] + s
            lock.unlock()
        }
        let table = ([Self.head] + zip(cases, scores).map { Self.line($0.name, $0.c, $1) }).joined(separator: "\n") + "\n"
        try Data(table.utf8).write(to: URL(fileURLWithPath: file))
    }

    // MARK: Another route on the way

    /// The rider has gone straight on where the old route turned, 806 m from its start.
    final class Change {
        let old: Route, new: Route, tiles: [VectorTile.Place: VectorTile], painter = MapPainter()
        private var drawn: [String: Bytes] = [:]
        init() throws {
            let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../BandMapTests/Fixtures")
            func data(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }
            old = try Route.parse(data("sample.json"))[0]
            new = try Route.parse(data("turned-off.json"))[0]
            tiles = [VectorTile.Place(zoom: 14, x: 13047, y: 7698): try XCTUnwrap(VectorTile(Bytes(data("sample.pbf"))))]
        }
        /// One name always means the same picture, on every ride.
        func picture(_ cell: MapCell, _ name: String, _ route: MapRoute) -> Bytes? {
            if drawn[name] == nil { drawn[name] = painter.paint(cell, tiles: tiles, route: route, isSketch: MapFeed.isSketch(name)) }
            return drawn[name]
        }
    }
    /// Seconds until every square of the glass that the new route runs through shows it, and until all of them hang there in full.
    /// `isWhole`: wait for the second too.
    static func change(_ t: Change, _ c: Case, sketches: Bool, isWhole: Bool, seed: UInt64 = 1) -> (seen: Double, whole: Double) {
        let l = SlowLink(seed: seed)
        l.rate = c.rate
        l.loss = c.loss
        l.page.pace = 0.04
        l.page.busy = c.busy
        var planner = MapPlanner(), feed = MapFeed(), route = MapRoute(t.old), plan: MapPlan?, names: [MapCell: String] = [:]
        feed.sketches = sketches
        func name(_ cell: MapCell) -> String {
            let name = names[cell] ?? t.painter.name(cell, tiles: t.tiles, route: route)
            names[cell] = name
            return name
        }
        func ride(_ seconds: Double, from start: Double, isOver: (Double) -> Bool = { _ in false }) {
            var isDone = false, stored = l.page.stored, reports: [(at: Double, files: [String])] = [], drawnAt = 0.0, fixAt = 0.0
            names = [:]
            func rider(_ s: Double) -> MapRider {
                let meters = start + s * 8, next = route.route.maneuvers.first { $0.at > meters }
                return MapRider(coord: route.route.position(at: meters).0, heading: route.route.way(at: meters), speed: 8, along: meters, toNext: next.map { $0.at - meters })
            }
            func show(_ s: Double) {
                if let message = feed.show(rider(s), route: route, now: l.now) ?? feed.pos(rider(s), route: route) { l.link.map(message, urgent: true) }
            }
            l.pass(seconds) { s in
                guard !isDone else { return }
                if s >= fixAt {
                    fixAt += 1
                    plan = planner.plan(rider(s), route: route)
                    feed.update(plan!, name: name)
                    show(s)
                    l.face(["dist": .text("\(Int(s)) m"), "kph": .int(28 + Int(s) % 5)])
                }
                // The page tells what it has a moment after it has stored a picture.
                if l.page.stored != stored { stored = l.page.stored; reports.append((s + 0.06, l.page.files)) }
                while let first = reports.first, first.at <= s { reports.removeFirst(); feed.receipt(first.files); show(s) }
                // Drawing one takes the iPhone a moment.
                if s >= drawnAt, let (cell, name) = feed.missing() {
                    drawnAt = s + 0.025
                    if let png = t.picture(cell, name, route) { feed.drawn(name, png) }
                }
                while l.session.hasRoom, let piece = feed.next(l.now) { l.link.map(piece, urgent: false) }
                isDone = isOver(s)
            }
        }
        ride(15, from: 680)
        route = MapRoute(t.new, after: route)
        var seen: Double?, whole: Double?
        ride(25, from: 8) { s in
            let there = Set(l.page.hung).intersection(l.page.files), now = plan!.now, way = now.filter { !route.lines(in: $0).isEmpty }
            if seen == nil, way.allSatisfy({ there.contains(name($0)) || there.contains(MapFeed.sketch(name($0))) }) { seen = s }
            if whole == nil, now.allSatisfy({ there.contains(name($0)) }) { whole = s }
            return (isWhole ? whole : seen) != nil
        }
        return (seen ?? 99, whole ?? 99)
    }
    /// With LINK_BENCH it goes through all conditions as well.
    func testANewRouteIsSeenSoon() throws {
        let trip = try Change(), now = Self.change(trip, Case(), sketches: true, isWhole: false), before = Self.change(trip, Case(), sketches: false, isWhole: false)
        XCTAssertLessThan(now.seen, 2)
        XCTAssertGreaterThan(before.seen, now.seen * 1.5)
        guard ProcessInfo.processInfo.environment["LINK_BENCH"] != nil else { return }
        print("bytes/s  busy  loss  route seen, whole glass (s)  without sketches")
        for rate in [3500.0, 7000, 14000] { for busy in [0.1, 0.6] { for loss in [0.0, 0.02] {
            let c = Case(rate: rate, busy: busy, loss: loss)
            let a = Self.change(trip, c, sketches: true, isWhole: true), b = Self.change(trip, c, sketches: false, isWhole: true)
            print(String(format: "%7.0f  %4.1f  %4.2f  %4.1f %4.1f  %4.1f %4.1f", rate, busy, loss, a.seen, a.whole, b.seen, b.whole))
        } } }
    }
}
