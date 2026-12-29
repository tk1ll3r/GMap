import XCTest
@testable import BandLink

/// The page that waits on the Band for a shake.
final class StandbyTests: XCTestCase {
    private final class Desk {
        var standby = BandStandby(), now = Date(timeIntervalSince1970: 1_800_000_000)
        /// The page answers an opening.
        var answers = true
        private(set) var openings: [Double] = []
        private let start = Date(timeIntervalSince1970: 1_800_000_000)
        func wait(_ seconds: Int, wanted: Bool = true, isOpen: Bool = false, moving: Bool = false, speaks: Bool = false) {
            for _ in 0..<seconds {
                if standby.update(now, wanted: wanted, isOpen: isOpen, isMoving: moving) {
                    openings.append(now.timeIntervalSince(start))
                    if answers { standby.heard(now) }
                }
                if speaks { standby.heard(now) }
                now += 1
            }
        }
    }

    func testOpensByItselfOnce() {
        let d = Desk()
        d.wait(30, wanted: false)
        XCTAssertEqual(d.openings, [])
        d.wait(3600, speaks: true)
        XCTAssertEqual(d.openings, [30])
        XCTAssertTrue(d.standby.isThere)
    }
    func testAPageThatIsOpenAlreadyIsNotOpenedAgain() {
        let d = Desk()
        d.wait(60, isOpen: true, moving: true, speaks: true)
        XCTAssertEqual(d.openings, [])
        XCTAssertTrue(d.standby.isThere)
    }
    func testAFreshPageInThePlaceOfTheOldOne() {
        let d = Desk()
        d.wait(5)
        d.standby.close(d.now)
        // What the old one still says does not mean that it stays.
        d.standby.heard(d.now)
        d.standby.left(d.now)
        d.wait(60, speaks: true)
        XCTAssertEqual(d.openings, [0, 7])
        d.standby.close(d.now)
        d.wait(60)
        XCTAssertEqual(d.openings, [0, 7, 69], "it went without a goodbye")
    }
    func testPutAwayByTheRiderItStaysAwayAtRest() {
        let d = Desk()
        d.wait(5)
        d.standby.left(d.now)
        d.wait(7200)
        XCTAssertEqual(d.openings, [0])
        d.standby.renew()
        d.wait(1)
        XCTAssertEqual(d.openings.count, 2, "until the app is opened on the phone")
    }
    func testComesBackOnTheWayLessAndLessOften() {
        let d = Desk()
        d.wait(1)
        var gaps: [Double] = []
        for _ in 0..<5 {
            d.standby.left(d.now)
            let left = d.now
            let before = d.openings.count
            while d.openings.count == before { d.wait(1, moving: true) }
            gaps.append(d.now.timeIntervalSince(left) - 1)
        }
        XCTAssertEqual(gaps, [20, 120, 300, 600, 600])
        // The HUD has been on in between.
        d.wait(1, wanted: false)
        d.wait(1)
        d.standby.left(d.now)
        let before = d.openings.count
        d.wait(21, moving: true)
        XCTAssertEqual(d.openings.count, before + 1)
    }
    /// The glass goes dark, and the page says nothing any more.
    func testSilenceIsNoReasonToLightTheGlassAtRest() {
        let d = Desk()
        d.wait(1)
        d.wait(7200)
        XCTAssertEqual(d.openings, [0])
        d.wait(1, moving: true)
        XCTAssertEqual(d.openings.count, 2)
        d.wait(119, moving: true)
        XCTAssertEqual(d.openings.count, 2)
    }
    func testABandThatDoesNotOpenIt() {
        let d = Desk()
        d.answers = false
        d.wait(3600)
        XCTAssertEqual(d.openings, [0, 8, 16])
        XCTAssertFalse(d.standby.isThere)
        d.answers = true
        d.wait(1, moving: true)
        XCTAssertTrue(d.standby.isThere)
    }
    func testALateWordAfterTheEndDoesNotCount() {
        var s = BandStandby()
        s.heard(Date())
        XCTAssertFalse(s.isThere)
    }
}
