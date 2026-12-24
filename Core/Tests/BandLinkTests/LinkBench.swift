import Foundation
import XCTest
@testable import BandLink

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
}
