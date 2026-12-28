import XCTest
@testable import NavCore

final class RideRestTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000), home = Coord(10.85, 106.77)
    /// Seconds after which the ride is taken for over, nil when it never is. `path`: metres from home and speed at each second.
    private func ends(doubt: Double = RideRest.patience, hours: Double = 3, _ path: (Int) -> (meters: Double, speed: Double?, accuracy: Double)?) -> (after: Int?, hasMoved: Bool) {
        var rest = RideRest(start, doubt: doubt)
        for s in 0..<Int(hours * 3600) {
            let now = start + Double(s)
            if let p = path(s) { rest.update(Fix(coord: Geo.move(home, bearing: 40, meters: p.meters), accuracy: p.accuracy, speed: p.speed, course: nil, time: now)) }
            if rest.isOver(now) { return (s, rest.hasMoved) }
        }
        return (nil, rest.hasMoved)
    }
    func testABikeThatStandsForAnHour() {
        // Ten minutes of riding, then parked where the GPS wanders about.
        let end = ends { s in s < 600 ? (Double(s) * 8, 8, 10) : (4800 + Double(s % 90), s % 40 == 0 ? 2.5 : 0.3, 35) }
        // The last bit of the way may still count while the GPS settles.
        XCTAssertTrue((69...71).contains((end.after ?? 0) / 60), "\(end)")
        XCTAssertTrue(end.hasMoved)
    }
    func testAParkingGarageWithoutGPS() {
        XCTAssertEqual(ends { s in s < 600 ? (Double(s) * 8, 8, 10) : nil }.after.map { $0 / 60 }, 69)
        XCTAssertEqual(ends { _ in nil }.after, 3600)
    }
    func testSetOffByTheArmAndNeverRidden() {
        let end = ends(doubt: RideRest.doubt) { _ in (3, 0.4, 14) }
        XCTAssertEqual(end.after, 600)
        XCTAssertFalse(end.hasMoved)
        XCTAssertEqual(ends { _ in (3, 0.4, 14) }.after, 3600, "started by hand")
    }
    func testRidesGoOn() {
        XCTAssertNil(ends { s in (Double(s) * 9, 9, 8) }.after)
        // A shake that was meant: off after five minutes.
        XCTAssertNil(ends(doubt: RideRest.doubt) { s in s < 300 ? (0, 0, 14) : (Double(s - 300) * 8, 8, 10) }.after)
        // On foot, and a jam in which it crawls.
        XCTAssertNil(ends { s in (Double(s) * 1.1, 1.1, 12) }.after)
        XCTAssertNil(ends { s in (Double(s) * 0.3, 0.3, 20) }.after)
        // Forty minutes for lunch.
        XCTAssertNil(ends { s in s % 3000 < 600 ? (Double(s / 3000 * 600 + s % 3000) * 8, 8, 10) : (Double(s / 3000 * 600 + 600) * 8, 0, 15) }.after)
    }

    /// As in the evening of 28/12/2026: a phone that lay indoors, where the GPS made up speeds of up to 4 m/s for a quarter of an hour.
    func testSpeedsWithoutAWay() {
        let end = ends(doubt: RideRest.doubt) { s in (Double(s % 12) * 2, s % 200 < 30 ? 3 : 0.2, 14) }
        XCTAssertEqual(end.after, 600)
        XCTAssertFalse(end.hasMoved)
        XCTAssertEqual(ends(doubt: RideRest.glance) { _ in (3, 0, 14) }.after, 180)
    }
    /// Seconds at which the GPS goes to rest, up to three hours.
    private func naps(_ path: (Int) -> (meters: Double, speed: Double, accuracy: Double)) -> Int? {
        var rest = RideRest(start)
        for s in 0..<10_800 {
            let now = start + Double(s), p = path(s)
            rest.update(Fix(coord: Geo.move(home, bearing: 40, meters: p.meters), accuracy: p.accuracy, speed: p.speed, course: nil, time: now))
            if rest.isStill(now) { return s }
        }
        return nil
    }
    func testTheGPSRestsWhereTheBikeStands() {
        XCTAssertEqual(naps { s in s < 600 ? (Double(s) * 8, 8, 10) : (4792, 0, 15) }.map { ($0 - 890) / 20 }, 0)
        XCTAssertNil(naps { s in (Double(s) * 9, 9, 8) })
        // Four minutes at a level crossing, again and again; and a jam in which it crawls.
        XCTAssertNil(naps { s in (Double(s / 300 * 60 + min(s % 300, 60)) * 8, s % 300 < 60 ? 8 : 0, 12) })
        XCTAssertNil(naps { s in (Double(s) * 0.3, 0.3, 15) })
        // A rough place far away wakes it.
        var rest = RideRest(start)
        rest.update(Fix(coord: home, accuracy: 10, speed: 0, course: nil, time: start))
        XCTAssertTrue(rest.isStill(start + 400))
        rest.update(Fix(coord: Geo.move(home, bearing: 10, meters: 60), accuracy: 65, speed: nil, course: nil, time: start + 401))
        XCTAssertTrue(rest.isStill(start + 401))
        rest.update(Fix(coord: Geo.move(home, bearing: 10, meters: 160), accuracy: 65, speed: nil, course: nil, time: start + 410))
        XCTAssertFalse(rest.isStill(start + 410))
        rest.wake(start + 900)
        XCTAssertFalse(rest.isStill(start + 1100))
    }
}
