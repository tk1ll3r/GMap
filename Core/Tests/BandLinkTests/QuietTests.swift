import XCTest
@testable import BandLink

/// Do-not-disturb on the Band while our page is on its glass.
final class QuietTests: XCTestCase {
    /// A Band's setting, and what goes back and forth.
    private final class Desk {
        var quiet: BandQuiet
        /// nil: the Band says nothing.
        var band: Bytes?
        /// It takes a change only from this one on.
        var stubborn = 0
        var isAway = false
        private(set) var asked = 0, changes: [Bytes] = []
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        init(_ band: Bytes?, kept: Bytes? = nil) { (self.band, quiet) = (band, BandQuiet(kept: kept)) }

        func want(_ wanted: Bool, for seconds: Int = 1) {
            for _ in 0..<seconds {
                run(quiet.update(now, wanted: wanted))
                now += 1
            }
        }
        private func run(_ steps: [BandQuiet.Step]) {
            for step in steps {
                switch step {
                case .ask:
                    asked += 1
                    if !isAway, let band { run(quiet.heard(band, now)) }
                case .set(let setting):
                    changes.append(setting)
                    if !isAway, band != nil, changes.count > stubborn { band = setting }
                }
            }
        }
    }
    private let off: Bytes = [8, 2], on: Bytes = [8, 0]
    /// By the clock, 22:00 to 07:00, last changed at some time.
    private let nights: Bytes = [8, 1, 0x12, 4, 8, 22, 16, 0, 0x1a, 4, 8, 7, 16, 0, 40, 9]

    func testQuietForTheRideAndBackAfterwards() {
        for before in [off, nights, [8, 3]] {
            let d = Desk(before)
            d.want(true)
            XCTAssertEqual(d.band, on)
            XCTAssertEqual(d.quiet.state, .quiet)
            XCTAssertEqual(d.quiet.kept, before)
            d.want(true, for: 600)
            XCTAssertEqual(d.asked, 2, "asked before and after, then left in peace")
            d.want(false)
            XCTAssertEqual(d.band, before, "to the byte")
            XCTAssertNil(d.quiet.kept)
            d.want(false, for: 60)
            XCTAssertEqual(d.changes, [on, before])
        }
    }
    func testABandThatIsQuietAlreadyIsLeftAlone() {
        for setting in [on, []] {
            let d = Desk(setting)
            d.want(true, for: 10)
            d.want(false, for: 10)
            XCTAssertEqual(d.changes, [])
            XCTAssertEqual(d.band, setting)
        }
    }
    func testNothingIsAskedWithoutNeed() {
        let d = Desk(off)
        d.want(false, for: 60)
        XCTAssertEqual(d.asked, 0)
    }
    func testABandThatDoesNotKnowIt() {
        let d = Desk(nil)
        d.want(true, for: 60)
        XCTAssertEqual(d.quiet.state, .refused)
        XCTAssertEqual(d.asked, 3)
        XCTAssertEqual(d.changes, [], "nothing is changed that cannot be given back")
        d.want(false, for: 60)
        XCTAssertEqual(d.asked, 3)
    }
    func testABandThatDoesNotDoIt() {
        let d = Desk(off)
        d.stubborn = 100
        d.want(true, for: 60)
        XCTAssertEqual(d.quiet.state, .refused)
        XCTAssertEqual(d.changes.count, 3)
        XCTAssertNil(d.quiet.kept, "it has said that it is off")
    }
    func testTheRiderSwitchesItOffOnTheBand() {
        let d = Desk(off)
        d.want(true, for: 5)
        // Our own change comes back as news as well.
        d.quiet.reported(on)
        XCTAssertEqual(d.quiet.state, .quiet)
        d.band = [8, 3]
        d.quiet.reported([8, 3])
        XCTAssertEqual(d.quiet.state, .overruled)
        d.want(true, for: 60)
        d.want(false, for: 60)
        XCTAssertEqual(d.band, [8, 3])
        XCTAssertEqual(d.changes, [on])
    }
    func testTheRiderSwitchesItOffWhileTheLinkIsDown() {
        let d = Desk(off)
        d.want(true, for: 5)
        d.band = off
        d.quiet.linked()
        d.want(true, for: 5)
        XCTAssertEqual(d.quiet.state, .overruled)
        XCTAssertEqual(d.changes, [on])
    }
    func testTheLinkBreaksBeforeTheChangeArrives() {
        let e = Desk(off)
        _ = e.quiet.update(e.now, wanted: true)
        let steps = e.quiet.heard(off, e.now)
        XCTAssertEqual(steps, [.set(on), .ask])
        e.quiet.linked()
        e.want(true, for: 5)
        XCTAssertEqual(e.quiet.state, .quiet)
        XCTAssertEqual(e.quiet.kept, off)
        XCTAssertEqual(e.band, on)
    }
    /// The phone has died on the way: what is kept in a file has to be enough.
    func testANewStartOfTheAppGivesItBack() {
        let d = Desk(on, kept: nights)
        d.want(false)
        XCTAssertEqual(d.band, nights)
        XCTAssertNil(d.quiet.kept)
        // The rider has been quicker.
        let e = Desk(off, kept: nights)
        e.want(false, for: 60)
        XCTAssertEqual(e.band, off)
        XCTAssertEqual(e.changes, [])
        XCTAssertNil(e.quiet.kept)
        // Or the next ride has begun: the old setting still counts.
        let f = Desk(on, kept: nights)
        f.want(true, for: 5)
        XCTAssertEqual(f.quiet.kept, nights)
        f.want(false)
        XCTAssertEqual(f.band, nights)
    }
    func testGivingBackIsTriedInOtherWordsAndAgainLater() {
        let d = Desk(nights)
        d.want(true, for: 5)
        d.stubborn = 3
        d.want(false)
        XCTAssertEqual(d.changes.dropFirst(), [nights, Bytes(nights.dropLast(2)), [8, 1]])
        XCTAssertEqual(d.band, [8, 1])
        XCTAssertNil(d.quiet.kept)
        let e = Desk(off)
        e.want(true, for: 5)
        e.isAway = true
        e.want(false, for: 15)
        XCTAssertEqual(e.quiet.kept, off)
        e.isAway = false
        e.want(false, for: 25)
        XCTAssertNil(e.quiet.kept)
        XCTAssertEqual(e.band, off)
    }
    /// Leaving and coming back within the same second: no answer may be taken for the rider's word.
    func testLeavingAndComingBackAtOnce() {
        let d = Desk(nil)
        XCTAssertEqual(d.quiet.update(d.now, wanted: true), [.ask])
        XCTAssertEqual(d.quiet.heard(off, d.now), [.set(on), .ask])
        XCTAssertEqual(d.quiet.update(d.now, wanted: false), [.set(off), .ask])
        XCTAssertEqual(d.quiet.update(d.now, wanted: true), [.ask])
        // The Band goes through all this in the same order.
        d.quiet.reported(on)
        XCTAssertEqual(d.quiet.heard(on, d.now), [], "after the first change")
        d.quiet.reported(off)
        XCTAssertEqual(d.quiet.heard(off, d.now), [], "after the second")
        XCTAssertEqual(d.quiet.heard(off, d.now), [.set(on), .ask], "to the last question")
        d.quiet.reported(on)
        XCTAssertEqual(d.quiet.heard(on, d.now), [])
        XCTAssertEqual(d.quiet.state, .quiet)
        XCTAssertEqual(d.quiet.kept, off)
    }
    func testOnTheWire() {
        let p = Pair([Bytes(repeating: 5, count: 16)], band: Bytes(repeating: 5, count: 16))
        p.session.start()
        let before = p.band.quiet!
        var quiet = BandQuiet()
        var done = 0
        func run(_ steps: [BandQuiet.Step]) {
            steps.forEach(p.session.perform)
            while done < p.events.count {
                done += 1
                if case .quiet(let setting) = p.events[done - 1] { run(quiet.heard(setting, p.now)) }
            }
        }
        run(quiet.update(p.now, wanted: true))
        XCTAssertEqual(p.band.quiet, [8, 0])
        XCTAssertEqual(quiet.state, .quiet)
        run(quiet.update(p.now, wanted: false))
        XCTAssertEqual(p.band.quiet, before)
        p.band.send(2, 23) { $0.message(4) { $0.data(11, [8, 3]) } }
        XCTAssertEqual(p.events.last, .quietChanged([8, 3]))
        // Only a word that it was done, without the setting.
        p.band.send(2, 23) { $0.int(100, 0) }
        XCTAssertEqual(p.events.last, .quietChanged([8, 3]))
    }
}
