import XCTest
@testable import BandLink

final class PageTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// Runs the clock and lists what the page keeper asks for, and when.
    private func steps(_ page: inout BandPage, from: Double, to: Double) -> [(Double, BandPage.Step)] {
        stride(from: from, through: to, by: 1).compactMap { s in page.tick(t0 + s).map { (s, $0) } }
    }

    func testSilentPageRegistersOnceThenOpensAgain() {
        var page = BandPage()
        XCTAssertEqual(page.start(t0), .launch)
        var got = steps(&page, from: 1, to: 20)
        XCTAssertEqual(got.map(\.0), [7])
        XCTAssertEqual(got.map(\.1), [.register])
        XCTAssertEqual(page.registrationDone(t0 + 20), .launch)
        // It has never spoken: give it 30 s before trying again.
        got = steps(&page, from: 21, to: 60)
        XCTAssertEqual(got.map(\.0), [50])
        XCTAssertEqual(got.map(\.1), [.launch])
    }
    /// The double login of a registration has silenced a Band for a quarter of an hour. One that has opened the page before does not need it.
    func testAKnownBandIsNotRegistered() {
        var page = BandPage()
        XCTAssertEqual(page.start(t0, known: true), .launch)
        let got = steps(&page, from: 1, to: 55)
        XCTAssertEqual(got.map(\.0), [10, 20, 30, 40, 50])
        XCTAssertEqual(got.map(\.1), [.launch, .reconnect, .launch, .launch, .reconnect])
        page.heard(t0 + 56)
        XCTAssertTrue(page.isOpen)
        XCTAssertNil(page.tick(t0 + 57))
    }
    func testAPageThatGoesQuietGetsANewLink() {
        var page = BandPage()
        _ = page.start(t0)
        page.heard(t0 + 1)
        let got = steps(&page, from: 2, to: 30)
        XCTAssertEqual(got.map(\.0), [7, 9, 13, 23])
        XCTAssertEqual(got.map(\.1), [.ask, .knock, .launch, .reconnect])
        // Closed by the rider, and it does not come back for the turn.
        page = BandPage()
        _ = page.start(t0)
        page.heard(t0 + 1)
        page.left(t0 + 5)
        XCTAssertEqual(page.needed(t0 + 60), .launch)
        let later = steps(&page, from: 61, to: 85)
        XCTAssertEqual(later.map(\.0), [70, 80])
        XCTAssertEqual(later.map(\.1), [.launch, .reconnect])
    }
    func testQuietPageIsAskedThenKnockedForThenOpened() {
        var page = BandPage()
        _ = page.start(t0)
        page.heard(t0 + 1)
        XCTAssertTrue(page.isOpen)
        let got = steps(&page, from: 2, to: 18)
        XCTAssertEqual(got.map(\.0), [7, 9, 13])
        XCTAssertEqual(got.map(\.1), [.ask, .knock, .launch])
        XCTAssertFalse(page.isOpen)
        // One that answers when it is knocked for starts from the beginning.
        page.heard(t0 + 20)
        XCTAssertEqual(steps(&page, from: 21, to: 28).map(\.1), [.ask, .knock])
        page.heard(t0 + 29)
        XCTAssertEqual(steps(&page, from: 30, to: 38).map(\.0), [35, 37])
    }
    func testAPageTheRiderClosedIsNotWanted() {
        var page = BandPage()
        XCTAssertFalse(page.isWanted)
        _ = page.start(t0)
        XCTAssertTrue(page.isWanted)
        page.heard(t0 + 1)
        page.left(t0 + 5)
        XCTAssertFalse(page.isWanted)
        _ = page.needed(t0 + 60)
        XCTAssertTrue(page.isWanted)
        page.stop()
        XCTAssertFalse(page.isWanted)
    }
    func testTalkingPageIsLeftAlone() {
        var page = BandPage()
        _ = page.start(t0)
        for s in stride(from: 1.0, through: 60, by: 5) {
            page.heard(t0 + s)
            XCTAssertNil(page.tick(t0 + s + 4))
        }
    }
    func testClosedPageComesBackForTheNextTurn() {
        var page = BandPage()
        _ = page.start(t0)
        page.heard(t0 + 1)
        page.left(t0 + 1)
        XCTAssertTrue(steps(&page, from: 2, to: 100).isEmpty)
        XCTAssertEqual(page.needed(t0 + 101), .launch)
        XCTAssertNil(page.needed(t0 + 102))
    }
    func testLateWordsAfterTheGoodbye() {
        var page = BandPage()
        _ = page.start(t0)
        page.heard(t0 + 1)
        XCTAssertFalse(page.isLeaving(t0 + 2))
        page.left(t0 + 10)
        XCTAssertTrue(page.isLeaving(t0 + 12))
        // Much later a word means that it is there after all, though its greeting got lost.
        XCTAssertFalse(page.isLeaving(t0 + 16))
        // The rider has opened it again.
        page.left(t0 + 20)
        page.heard(t0 + 21)
        XCTAssertFalse(page.isLeaving(t0 + 22))
    }
    func testClosedPageComesBackWhenTheRideGoesOn() {
        var page = BandPage()
        _ = page.start(t0)
        page.heard(t0 + 1)
        // As long as the page is there, riding means nothing to it.
        for i in 2..<20 { XCTAssertNil(page.rides(t0 + Double(i), speed: 9)) }
        page.left(t0 + 20)
        // Waiting at the lights, creeping forward once.
        for i in 21..<40 { XCTAssertNil(page.rides(t0 + Double(i), speed: i == 30 ? 1.6 : 0.3)) }
        XCTAssertNil(page.rides(t0 + 40, speed: 2))
        XCTAssertEqual(page.rides(t0 + 41, speed: 4), .launch)
        XCTAssertNil(page.rides(t0 + 42, speed: 5), "once is enough")
        // Swiped away at full speed: a few seconds for whatever the rider wanted to see.
        page.heard(t0 + 43)
        page.left(t0 + 50)
        for i in 51..<58 { XCTAssertNil(page.rides(t0 + Double(i), speed: 9)) }
        XCTAssertEqual(page.rides(t0 + 58, speed: 9), .launch)
    }
    func testPageOpenedByTheRiderIsNotOpenedAgain() {
        var page = BandPage()
        page.heard(t0)
        XCTAssertTrue(steps(&page, from: 1, to: 5).isEmpty)
        XCTAssertNil(page.start(t0 + 5))
        XCTAssertTrue(page.isOpen)
        XCTAssertEqual(page.tick(t0 + 6), .ask)
        // Opened long ago and silent since: open it properly.
        page.stop()
        page.heard(t0)
        XCTAssertEqual(page.start(t0 + 60), .launch)
        XCTAssertFalse(page.isOpen)
    }
    func testFullPageClosesAndComesBack() {
        var page = BandPage()
        _ = page.start(t0)
        page.heard(t0 + 1)
        page.close(t0 + 10)
        XCTAssertTrue(page.isClosing)
        XCTAssertFalse(page.isOpen)
        // Something it said before it closed.
        page.heard(t0 + 10.1)
        XCTAssertFalse(page.isOpen)
        page.left(t0 + 10.2)
        XCTAssertNil(page.needed(t0 + 10.5))
        XCTAssertNil(page.tick(t0 + 11))
        XCTAssertEqual(page.tick(t0 + 12), .launch)
        XCTAssertNil(page.tick(t0 + 13))
        page.heard(t0 + 13)
        XCTAssertTrue(page.isOpen)
        // Without a goodbye it takes a little longer.
        page.close(t0 + 20)
        XCTAssertEqual(steps(&page, from: 21, to: 26).map(\.0), [24])
        // Outside a ride nobody opens it again.
        page.stop()
        page.close(t0 + 30)
        XCTAssertFalse(page.isClosing)
    }
    func testWhenThePageIsFull() {
        func full(_ kilo: Int, _ speed: Double = 9, _ toNext: Double? = 200) -> Bool { BandPage.isFull(kilo, speed: speed, toNext: toNext) }
        XCTAssertFalse(full(800, 0, nil))
        XCTAssertTrue(full(900, 0, 50))
        XCTAssertFalse(full(1100, 9, 2000))
        XCTAssertTrue(full(1200, 9, 301))
        XCTAssertTrue(full(1200, 9, nil))
        XCTAssertFalse(full(1400, 9, 300))
        XCTAssertTrue(full(1500, 9, 10))
    }
    func testNothingHappensOutsideARide() {
        var page = BandPage()
        _ = page.start(t0)
        page.stop()
        XCTAssertTrue(steps(&page, from: 1, to: 60).isEmpty)
        XCTAssertNil(page.needed(t0 + 61))
    }

    private func object(_ bytes: Bytes?) -> [String: Any]? {
        bytes.flatMap { try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
    }
    func testOnlyChangesAreSent() {
        var wire = RideWire()
        let first = object(wire.update(["street": "Lê Lợi", "kph": 30]))
        XCTAssertEqual(first?["t"] as? String, "NAVIGATION_UPDATE")
        XCTAssertEqual((first?["p"] as? [String: Any])?.count, 2)
        XCTAssertNil(wire.update(["street": "Lê Lợi", "kph": 30]))
        let second = object(wire.update(["street": "Lê Lợi", "kph": 31]))
        XCTAssertEqual(second?["n"] as? Int, 2)
        XCTAssertEqual((second?["p"] as? [String: Any])?.keys.sorted(), ["kph"])
        wire.forget()
        XCTAssertEqual((object(wire.update(["street": "Lê Lợi", "kph": 31]))?["p"] as? [String: Any])?.count, 2)
    }
    func testReadsThePage() {
        func read(_ s: String) -> RideWire.Word? { RideWire.read(Bytes(s.utf8)) }
        XCTAssertEqual(read(#"{"t":"HELLO","p":{"v":3}}"#), .hello(version: 3, .init()))
        XCTAssertEqual(read(#"{"t":"HELLO","p":{"v":3,"have":["a"],"load":812}}"#), .hello(version: 3, .init(have: ["a"], load: 812)))
        var slipped = RideWire.Receipt()
        slipped.slips = ["c1006@17", "s1006x3@12"]
        XCTAssertEqual(read(#"{"t":"HELLO","p":{"v":8,"err":["c1006@17","s1006x3@12"]}}"#), .hello(version: 8, slipped))
        XCTAssertEqual(read(#"{"t":"HELLO","p":{"v":8,"err":[]}}"#), .hello(version: 8, .init()))
        var shaken = RideWire.Receipt()
        shaken.jolt = 23
        XCTAssertEqual(read(#"{"t":"HELLO","p":{"v":9,"g":23}}"#), .hello(version: 9, shaken))
        XCTAssertEqual(read(#"{"t":"WATCH_COMMAND","p":{"do":"shake","g":17}}"#), .shaken(jolt: 17, isHidden: false))
        XCTAssertEqual(read(#"{"t":"WATCH_COMMAND","p":{"do":"shake","g":9,"z":1}}"#), .shaken(jolt: 9, isHidden: true))
        XCTAssertEqual(read(#"{"t":"WATCH_COMMAND","p":{"do":"shake","g":9,"k":81234}}"#), .shaken(jolt: 9, isHidden: false, number: 81234))
        XCTAssertEqual(read(#"{"t":"WATCH_COMMAND","p":{"do":"hud"}}"#), .shaken(jolt: 0, isHidden: false), "version 10")
        XCTAssertEqual(read(#"{"t":"WATCH_COMMAND","p":{"do":"call"}}"#), .shaken(jolt: 0, isHidden: true), "version 10")
        XCTAssertNil(read(#"{"t":"WATCH_COMMAND"}"#))
        XCTAssertEqual(read(#"{"t":"PONG"}"#), .pong)
        XCTAssertEqual(read(#"{"t":"WATCH_COMMAND","p":{"do":"stop"}}"#), .command("stop"))
        XCTAssertEqual(read(#"{"t":"RASTER_RECEIPT","p":{"have":["1","2"]}}"#), .receipt(.init(have: ["1", "2"])))
        var receipt = RideWire.Receipt(have: ["1"], look: [3, -20, 140, 355], load: 40)
        receipt.plain = true
        (receipt.ms, receipt.most, receipt.draw, receipt.hang) = (104, 450, 61, 7)
        (receipt.got, receipt.read, receipt.write) = (9, 80, 900)
        XCTAssertEqual(read(#"{"t":"RASTER_RECEIPT","p":{"have":["1"],"look":[3,-20,140,355],"load":40,"plain":1,"ms":104,"most":450,"draw":61,"hang":7,"got":9,"read":80,"write":900}}"#),
                       .receipt(receipt))
        // Some versions wrap the message, or send it as text.
        XCTAssertEqual(read(#"{"data":{"t":"PONG"}}"#), .pong)
        XCTAssertEqual(read(#"{"data":"{\"t\":\"PONG\"}"}"#), .pong)
        XCTAssertEqual(read(#""{\"t\":\"PONG\"}""#), .pong)
        XCTAssertNil(read("nonsense"))
        XCTAssertNil(read(#"{"t":"NEW"}"#))
    }
}
