import XCTest
@testable import NavCore

final class StartPlaceTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000), here = Coord(10.85, 106.77)
    private func fix(_ accuracy: Double, at seconds: Double, off meters: Double = 0) -> Fix {
        Fix(coord: Geo.move(here, bearing: 90, meters: meters), accuracy: accuracy, speed: nil, course: nil, time: start + seconds)
    }
    /// Seconds until a route is asked for when these places come in; nil when it is not within 40 s.
    private func wait(_ fixes: [Fix]) -> Double? {
        var place = StartPlace(start)
        for half in 0...80 {
            let now = start + Double(half) / 2
            if let last = fixes.last(where: { $0.time <= now }), place.takes(last, now) { return Double(half) / 2 }
        }
        return nil
    }
    func testAPhoneThatLiesStill() {
        // As at 15:45 on 28/12/2026: a good place with the shake and none for twelve seconds after it.
        XCTAssertEqual(wait([fix(7, at: 0), fix(16, at: 12.5)]), 0)
        XCTAssertEqual(wait([fix(14, at: -8)]), 0)
        // Nothing new for a minute: it lies where it lay.
        XCTAssertEqual(wait([fix(14, at: -60)]), 2)
        XCTAssertNil(wait([fix(14, at: -600)]))
    }
    func testRoughPlaces() {
        // As at 15:22, indoors.
        XCTAssertEqual(wait([fix(78, at: 0), fix(76, at: 6.5), fix(62, at: 10)]), 3)
        XCTAssertEqual(wait([fix(95, at: 0)]), 6)
        XCTAssertEqual(wait([fix(50, at: 0)]), 3)
        XCTAssertEqual(wait([fix(140, at: 0)]), 10)
        XCTAssertEqual(wait([fix(80, at: 0), fix(12, at: 1)]), 1)
        XCTAssertNil(wait([fix(400, at: 0)]))
        XCTAssertNil(wait([]))
    }
    func testAsksOnceAndOnceMore() {
        var place = StartPlace(start)
        XCTAssertFalse(place.isWrong(fix(5, at: 1)))
        XCTAssertTrue(place.takes(fix(20, at: 0), start))
        XCTAssertFalse(place.takes(fix(5, at: 1), start + 1))
        XCTAssertTrue(place.isAsked)
        XCTAssertFalse(place.isWrong(fix(20, at: 0)), "the same place")
        XCTAssertFalse(place.isWrong(fix(10, at: 1, off: 35)), "within the doubt")
        XCTAssertFalse(place.isWrong(fix(90, at: 1, off: 150)), "a worse place says nothing")
        XCTAssertTrue(place.isWrong(fix(10, at: 1, off: 150)))
        XCTAssertFalse(place.isWrong(fix(10, at: 3, off: 400)), "the ride has to begin some time")
    }
}
