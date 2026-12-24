import Foundation
import XCTest
@testable import BandLink

final class RideLinkTests: XCTestCase {
    /// Two pieces of a picture, a place on the map and the words: as much as may be under way at once. Then nothing moves for 3 s.
    private func jammed() -> SlowLink {
        let l = SlowLink()
        l.face(["turn": "left", "kph": 0])
        l.pass(1)
        l.stalledUntil = l.now + 3
        l.piece()
        l.piece()
        l.link.map(["k": "pos", "x": 1], urgent: true)
        l.face(["turn": "left", "kph": 1])
        l.pass(0.3)
        return l
    }
    func testANewLayoutSurvivesAJam() {
        let l = jammed()
        l.face(["turn": "right", "kph": 1], atOnce: true)
        // The rider stands: the words do not change any more.
        for _ in 0..<8 { l.pass(1); l.face(["turn": "right", "kph": 1]) }
        XCTAssertEqual(l.page.shown["turn"], "right" as NSString)
    }
    func testTheEndOfARideSurvivesAJam() {
        let l = jammed()
        l.link.send(.ended)
        l.pass(8)
        XCTAssertEqual(l.page.phase, "end")
    }
    func testPicturesToHangUpSurviveAJam() {
        let l = jammed()
        l.link.map(["k": "set", "cells": .list([1, 2, 3])], urgent: true)
        l.pass(8)
        XCTAssertEqual(l.page.cells, 3)
    }
    func testAWarningThatComesTooLateStaysAway() {
        let l = jammed()
        l.stalledUntil = l.now + 5
        l.link.send(.alert, ["title": "Rẽ phải"])
        l.pass(8)
        XCTAssertEqual(l.page.alerts, 0)
    }
    func testWaitingForItsTurnIsNotARepeat() {
        let l = SlowLink()
        let before = l.session.linkStats.retries
        for _ in 0..<8 { l.piece() }
        l.pass(8)
        XCTAssertEqual(l.page.pieces, 8)
        XCTAssertEqual(l.session.linkStats.retries, before)
    }
    /// Words go as soon as the last ones have arrived, whatever else is under way.
    func testWordsDoNotWaitForThePlace() {
        let l = SlowLink()
        l.pass(5) { t in
            guard Int(t * 100) % 100 == 0 else { return }
            l.link.map(["k": "pos", "x": .int(Int(t))], urgent: true)
            l.face(["fix": .int(Int(t))])
        }
        XCTAssertEqual(l.page.updates, 4, "the fifth has just left")
    }
    /// A new arrow every ten seconds or so, over a link that loses frames, stands still now and then, and a Band that swallows messages
    /// it has confirmed. LINK_BENCH makes it three hours.
    func testNoArrowIsLost() {
        let seconds = ProcessInfo.processInfo.environment["LINK_BENCH"] == nil ? 1000.0 : 10_000
        let l = SlowLink(grain: 0.02)
        l.loss = 0.02
        l.swallowed = 0.005
        l.page.pace = 0.03
        var arrow = 0, changedAt = 0.0, nextChange = 5.0, nextFix = 0.0, nextJam = 60.0, late = 0, seen = true, slowest = 0.0
        l.pass(seconds) { t in
            if t >= nextJam { l.stalledUntil = l.now + 3 * l.random.next(); nextJam = t + 60 + 60 * l.random.next() }
            if t >= nextChange {
                if !seen { late += 1 }
                (arrow, changedAt, seen, nextChange, nextFix) = (arrow + 1, t, false, t + 6 + 8 * l.random.next(), t)
            }
            if t >= nextFix {
                nextFix = t + 1
                l.link.map(["k": "pos", "x": .int(Int(t * 100))], urgent: true)
                l.face(["turn": .int(arrow), "kph": .int(Int(t) % 50), "dist": .text("\(Int(t) % 300) m")])
            }
            if l.session.hasRoom, Int(t) % 3 == 0 { l.piece() }
            if !seen, l.page.shown["turn"] as? Int == arrow { seen = true; slowest = max(slowest, t - changedAt) }
        }
        XCTAssertGreaterThan(Double(l.page.updates), 0.9 * seconds)
        XCTAssertEqual(late, 0, "\(arrow) arrows")
        XCTAssertLessThan(slowest, 6)
        print("arrows \(arrow), updates \(l.page.updates), slowest \(slowest) s, repeats \(l.session.linkStats.retries)")
    }
}
