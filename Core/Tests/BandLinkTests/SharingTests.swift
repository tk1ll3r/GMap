import XCTest
@testable import BandLink

/// Two apps on one link. On real rides a lost link came back after three seconds, another app opened its session a third of a second after
/// ours, and our login ran right into it. From then on the Band confirmed everything and answered nothing.
final class SharingTests: XCTestCase {
    private let key = Bytes(0..<16)
    private func ready() -> Pair {
        let p = Pair([key], band: key)
        p.session.start()
        XCTAssertTrue(p.session.isReady)
        return p
    }
    private func say(_ p: Pair, _ text: String) { p.session.message("x.y", Bytes(text.utf8)) }
    private func count(_ p: Pair, _ event: BandEvent) -> Int { p.events.filter { $0 == event }.count }

    // MARK: Making way

    func testNothingIsSentWhileAnotherAppLogsIn() {
        let p = ready()
        p.other.stopsHalfway = true
        p.other.open()
        XCTAssertEqual(p.events.last, .taken)
        XCTAssertTrue(p.band.isUndecided)
        let before = p.sent
        p.session.reclaim()
        for i in 0..<5 { say(p, "\(i)"); p.pass(1) }
        XCTAssertEqual(p.sent, before)
        // It tries once more, without anybody in its way.
        p.other.stopsHalfway = false
        p.other.logIn()
        XCTAssertTrue(p.other.isIn)
        p.pass(1.25)
        XCTAssertEqual(p.sent, before)
        p.pass(0.5)
        XCTAssertEqual(count(p, .reclaimed), 1)
        XCTAssertEqual(p.said, ["0", "1", "2", "3", "4"], "nothing is lost, and nothing comes twice")
        XCTAssertEqual(p.band.swallowed, 0)
    }
    /// The other app was put to sleep in the middle of its login, or lost its last message.
    func testAnAppThatNeverFinishesGetsEightSeconds() {
        let p = ready()
        p.other.stopsHalfway = true
        p.other.logIn()
        XCTAssertEqual(p.events.last, .taken, "the question alone is enough: from there on the Band answers nobody else")
        p.session.reclaim()
        say(p, "a")
        p.pass(7.75)
        XCTAssertFalse(p.events.contains(.reclaimed))
        p.pass(0.5)
        XCTAssertEqual(p.said, ["a"])
        XCTAssertFalse(p.band.isUndecided)
    }
    func testAnAppThatComesInVainAgainAndAgainGetsLess() {
        let p = ready()
        p.other.stopsHalfway = true
        for wait in [8.0, 8, 3, 3] {
            p.other.logIn()
            p.session.reclaim()
            p.pass(wait - 0.25)
            XCTAssertTrue(p.session.isHeld)
            p.pass(0.5)
            XCTAssertFalse(p.session.isHeld)
            p.pass(10)
        }
        // Two minutes later it is a stranger again.
        p.pass(120)
        p.other.logIn()
        p.session.reclaim()
        p.pass(7.75)
        XCTAssertTrue(p.session.isHeld)
    }
    /// After its login Mi Fitness has a lot to ask. It may, but not for ever.
    func testABusyAppIsWaitedForButNotForEver() {
        let p = ready()
        p.other.open()
        XCTAssertTrue(p.other.isIn)
        p.session.reclaim()
        for _ in 0..<4 { p.pass(1); p.other.talk() }
        XCTAssertTrue(p.session.isHeld)
        p.pass(1.75)
        XCTAssertFalse(p.session.isHeld, "quiet since 1.5 s")
        p.band.mayMisread = true
        p.other.open()
        p.session.reclaim()
        for _ in 0..<8 { XCTAssertTrue(p.session.isHeld); p.pass(1); p.other.talk() }
        p.pass(0.25)
        XCTAssertFalse(p.session.isHeld)
    }
    /// The page on the Band goes on talking while the link is another app's. None of it can be read, and once we are back it does not mean
    /// that yet another app has come.
    func testWhatCouldNotBeReadBeforeTheReturnDoesNotCount() {
        let p = ready()
        func mumble(_ n: UInt8) { p.session.receive(Data(Frame(kind: .data, sequence: n, payload: [1, 2] + Bytes(repeating: 0xa5, count: 24)).encoded)) }
        p.other.open()
        for n: UInt8 in 0..<2 { p.pass(2); mumble(100 + n) }
        p.pass(2)
        // The third comes while the Band has not answered us yet.
        p.band.silent = true
        p.session.reclaim()
        mumble(102)
        p.band.silent = false
        for n: UInt8 in 0..<3 { p.pass(1); mumble(110 + n) }
        XCTAssertFalse(p.session.isHeld, "it does not make way for nobody")
        XCTAssertEqual(count(p, .taken), 1)
        XCTAssertEqual(count(p, .reclaimed), 1)
        for n: UInt8 in 0..<2 { mumble(200 + n) }
        XCTAssertEqual(count(p, .taken), 2, "three of them after the return do")
    }
    func testWithoutReclaimTheLinkIsLeftAlone() {
        let p = ready(), before = p.sent
        p.other.open()
        p.pass(60)
        XCTAssertEqual(p.sent, before)
        XCTAssertEqual(count(p, .taken), 1)
        p.session.reclaim()
        XCTAssertTrue(p.events.contains(.reclaimed), "it has been quiet long enough")
    }
    func testAnotherAppComesDuringOurReturn() {
        let p = ready()
        p.other.open()
        p.session.reclaim()
        p.band.ignoreLogins = 1
        p.pass(1.75)
        XCTAssertTrue(p.session.isHeld)
        p.other.open()
        XCTAssertEqual(count(p, .taken), 2)
        p.session.reclaim()
        p.pass(1.75)
        XCTAssertFalse(p.session.isHeld)
        XCTAssertEqual(p.other.logins, 2)
    }
    func testARegistrationMakesWayToo() {
        let p = ready()
        p.session.register()
        XCTAssertEqual(p.band.kinds, [1, 0])
        p.other.logIn()
        XCTAssertEqual(p.events.suffix(2), [.registered(false), .taken])
        p.session.reclaim()
        p.pass(1.75)
        XCTAssertFalse(p.session.isHeld)
        p.other.logIn()
        p.session.register()
        XCTAssertEqual(p.events.last, .registered(false), "not while the link is another app's")
    }

    // MARK: The first login

    func testAfterALostLinkTheOthersGoFirst() {
        let p = Pair([key], band: key)
        p.session.trustsKeys = true
        p.session.start(listening: 1)
        p.pass(0.25)
        p.other.open()
        XCTAssertTrue(p.other.isIn)
        p.pass(0.5)
        p.other.talk()
        XCTAssertEqual(p.sent, 0)
        p.pass(1.25)
        XCTAssertEqual(p.sent, 0)
        p.pass(0.5)
        XCTAssertTrue(p.session.isReady)
        XCTAssertFalse(p.events.contains(.taken), "there was nothing to take yet")
        XCTAssertEqual(p.band.swallowed, 0)
    }
    func testWhenNobodyComesASecondIsEnough() {
        let p = Pair([key], band: key)
        p.session.start(listening: 1)
        p.pass(0.75)
        XCTAssertEqual(p.sent, 0)
        p.pass(0.25)
        XCTAssertTrue(p.session.isReady)
    }
    /// It is in already and in the middle of its questions.
    func testABusyLinkIsJoinedWhenItIsQuiet() {
        let p = Pair([key], band: key)
        p.other.open()
        p.session.start(listening: 1)
        for _ in 0..<3 { p.pass(0.5); p.other.talk() }
        p.pass(1.25)
        XCTAssertFalse(p.session.isReady)
        p.pass(0.5)
        XCTAssertTrue(p.session.isReady)
    }
    func testBothOpenAtTheSameMoment() {
        let p = Pair([key], band: key)
        p.band.ignoreLogins = 1
        p.session.trustsKeys = true
        p.session.start()
        p.other.open()
        XCTAssertTrue(p.other.isIn)
        p.pass(1.25)
        XCTAssertFalse(p.session.isReady)
        p.pass(0.5)
        XCTAssertTrue(p.session.isReady)
        XCTAssertEqual(p.band.swallowed, 0)
    }
    /// A key that has opened this Band a moment ago is not wrong because the Band answers somebody else.
    func testAKnownKeyIsNotRejected() {
        let p = Pair([key], band: key)
        p.session.trustsKeys = true
        p.band.ignoreLogins = 1
        p.session.start()
        p.other.stopsHalfway = true
        for _ in 0..<3 { p.other.logIn(); p.pass(6) }
        p.pass(8.25)
        XCTAssertTrue(p.session.isReady)
        XCTAssertFalse(p.events.contains(.failed(.keyRejected)))
    }
    /// The Band takes its time and answers twice, because it was asked twice. Nobody else is there.
    func testOurOwnLateAnswersAreNoOtherApp() {
        let p = Pair([key], band: key)
        p.band.silent = true
        p.session.start()
        p.pass(2.75)
        p.band.silent = false
        p.band.receive(Data(Frame(kind: .session, sequence: 0, payload: [1]).encoded))
        XCTAssertTrue(p.session.isReady)
        p.band.receive(Data(Frame(kind: .session, sequence: 0, payload: [1]).encoded))
        XCTAssertFalse(p.session.isHeld)
        XCTAssertEqual(p.session.tally.openings, 0)
        // Much later it can only be somebody else's.
        p.pass(10)
        p.band.receive(Data(Frame(kind: .session, sequence: 0, payload: [1]).encoded))
        XCTAssertEqual(p.session.tally.openings, 1)
    }

    // MARK: A mute Band

    func testAMuteBandIsLoggedInAgain() {
        let p = ready()
        p.session.check()
        p.pass(5)
        XCTAssertFalse(p.events.contains(.mute))
        p.band.isMute = true
        say(p, "lost")
        p.session.check()
        p.pass(1.75)
        XCTAssertFalse(p.events.contains(.mute))
        p.pass(0.5)
        XCTAssertEqual(p.events.filter { $0 == .mute || $0 == .reclaimed }, [.mute, .reclaimed])
        say(p, "here")
        XCTAssertEqual(p.said, ["here"])
        XCTAssertEqual(p.session.tally.mutes, 1)
    }
    /// The login did not last: another app has to finish its own before ours is worth anything.
    func testTheSecondTimeItWaitsForTheOtherApp() {
        let p = ready()
        p.other.open()
        p.session.reclaim()
        p.pass(1.75)
        for _ in 0..<2 {
            p.band.isMute = true
            p.session.check()
            p.pass(2.25)
        }
        XCTAssertEqual(count(p, .mute), 2)
        XCTAssertTrue(p.session.isHeld)
        let before = p.sent
        p.pass(3)
        p.other.logIn()
        XCTAssertTrue(p.other.isIn)
        p.pass(1.25)
        XCTAssertEqual(p.sent, before)
        p.pass(0.5)
        XCTAssertFalse(p.session.isHeld)
        // A minute later it would be a new story.
        p.pass(60)
        p.band.isMute = true
        p.session.check()
        p.pass(2.25)
        XCTAssertFalse(p.session.isHeld)
    }
    /// There is nobody to wait for, as far as anybody can tell.
    func testAloneItWaitsOnlyBriefly() {
        let p = ready()
        for _ in 0..<2 {
            p.band.isMute = true
            p.session.check()
            p.pass(2.25)
        }
        XCTAssertTrue(p.session.isHeld)
        p.pass(3)
        XCTAssertFalse(p.session.isHeld)
        XCTAssertEqual(count(p, .mute), 2)
    }
    /// The Band says that we are in, but it meant the other app.
    func testALoginThatWasMeantForAnotherAppIsNoticed() {
        let p = ready()
        p.other.open()
        p.session.reclaim()
        p.pass(1.75)
        XCTAssertFalse(p.session.isHeld)
        p.band.isMute = true
        p.other.stopsHalfway = true
        XCTAssertEqual(count(p, .mute), 0)
        p.session.check()
        p.pass(2.25)
        XCTAssertEqual(count(p, .mute), 1)
        XCTAssertFalse(p.session.isHeld)
    }
    func testAWarningThatHadToWaitTooLongIsDropped() {
        let p = ready()
        p.other.open()
        p.session.reclaim()
        p.session.message("x.y", Bytes("Rẽ phải".utf8), deadline: 1)
        p.session.message("x.y", Bytes("Lê Lợi".utf8), deadline: 30)
        p.pass(1.75)
        XCTAssertEqual(p.said, ["Lê Lợi"])
        XCTAssertEqual(p.session.linkStats.dropped, 1)
    }
    func testOnlyPicturesAreDropped() {
        let p = ready()
        p.other.open()
        p.session.message("x.y", Bytes("tile".utf8), urgent: false, kind: "picture")
        p.session.message("x.y", Bytes("words".utf8), urgent: false)
        p.session.dropPictures()
        p.session.reclaim()
        p.pass(1.75)
        XCTAssertEqual(p.said, ["words"])
    }
    func testTheJournalTellsWhoWasThere() {
        let p = ready()
        p.other.open()
        p.session.reclaim()
        p.pass(1.75)
        XCTAssertEqual(p.session.tally.openings, 1)
        XCTAssertEqual(p.session.tally.logins, 1)
        XCTAssertGreaterThan(p.session.tally.frames, 10)
        XCTAssertEqual(p.log, ["App khác mở lại phiên", "App khác bắt đầu đăng nhập", "App khác đã đăng nhập trên kết nối này", "App khác đã xong, vào lại sau 1.5 s"])
    }
}
