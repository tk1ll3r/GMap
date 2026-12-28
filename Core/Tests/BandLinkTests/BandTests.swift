import XCTest
@testable import BandLink

private func hex(_ s: String) -> Bytes {
    let c = Array(s.filter { $0 != " " })
    return stride(from: 0, to: c.count, by: 2).map { UInt8(String(c[$0...$0 + 1]), radix: 16)! }
}

/// The Band's side of the conversation, written separately from BandSession.
final class FakeBand {
    let key: Bytes
    var nonce = Bytes(repeating: 7, count: 16)
    var decoder = FrameDecoder()
    var keys: BandKeys?
    var offered: BandKeys?
    var phoneNonce: Bytes = []
    var expected: UInt8 = 0
    var sequence: UInt8 = 0
    var reply: (Data) -> Void = { _ in }
    var commands: [(Int, Int, ProtoReader)] = []
    var bulk: [Bytes] = []
    /// What the phone has said it is: 0 Android, 1 iPhone.
    var kinds: [Int] = []
    var dropNext = 0
    /// Loses every n-th frame.
    var lossy = 0
    private var frames = 0
    var ignoreLogins = 0
    /// Confirms the question for its apps, but does not answer it.
    var ignoreLists = 0
    var silent = false
    /// Our page answers on the Band.
    var pageOpens = true
    /// Apps by package and name.
    var apps = [("x.y", ""), ("com.other", "Đồng hồ bấm giờ")]
    /// Refuses to delete anything, or takes a while to do it.
    var keepsApps = false, removesAfter = 0
    var answersInstall = true
    /// Do-not-disturb: off, with a timetable. nil: a Band that does not know it.
    var quiet: Bytes? = hex("08 02 12 04 08 16 10 00 1a 04 08 07 10 00")
    var keepsQuiet = false
    /// Somebody has asked for a login and not finished it: until one is through, everything is confirmed and nothing answered.
    private(set) var isUndecided = false
    /// Messages that were confirmed without anything else happening: their number was an old one, or a login was not finished.
    private(set) var swallowed = 0
    /// Stops answering, but still confirms, until the next login.
    var isMute = false
    /// Our words arrive sealed with a key that no longer counts, now that others log in too.
    var mayMisread = false

    init(key: Bytes) { self.key = key }

    func send(_ type: Int, _ sub: Int, plain: Bool = false, _ body: (inout Proto) -> Void) {
        let m = Proto.build { $0.int(1, type); $0.int(2, sub); body(&$0) }
        // Band to phone uses the other key.
        let data = plain ? m : BandCrypto.ctr(key: keys!.fromBand, iv: keys!.fromBand, m)
        // An answer to this may lead to the next message at once.
        let number = sequence
        sequence &+= 1
        reply(Data(Frame(kind: .data, sequence: number, payload: [1, plain ? 1 : 2] + data).encoded))
    }
    func page(_ text: String) {
        send(20, 9) { $0.message(22) { $0.message(9) { $0.message(1) { $0.text(1, "x.y"); $0.data(2, [9, 9]) }; $0.text(2, text) } } }
    }
    func receive(_ data: Data) {
        guard !silent else { return }
        for f in decoder.push(Bytes(data)) {
            switch f.kind {
            case .session:
                expected = 0
                sequence = 0
                reply(Data(Frame(kind: .session, sequence: 0, payload: [2, 2, 2, 0, 0x00, 0x10, 3, 2, 0, 3, 0]).encoded))
            case .data:
                if dropNext > 0 { dropNext -= 1; continue }
                frames += 1
                if lossy > 0, frames % lossy == 0 { continue }
                // One that it has had before, or takes for such because another app has used the number.
                if f.sequence != expected, expected &- f.sequence < 128 {
                    swallowed += 1
                    reply(Data(Frame(kind: .ack, sequence: f.sequence, payload: []).encoded))
                    continue
                }
                guard f.sequence == expected else {
                    reply(Data(Frame(kind: .nack, sequence: expected, payload: []).encoded))
                    continue
                }
                expected &+= 1
                reply(Data(Frame(kind: .ack, sequence: f.sequence, payload: []).encoded))
                handle(f.payload)
            default: break
            }
        }
    }
    /// Mi Fitness sends `frames` of its own on the shared link; everybody sees the answers.
    func otherAppSends(_ frames: Int) {
        for _ in 0..<frames {
            reply(Data(Frame(kind: .ack, sequence: expected, payload: []).encoded))
            expected &+= 1
        }
    }
    func otherAppLogsIn() {
        otherAppSends(2)
        keys = BandKeys(pairingKey: key, phoneNonce: Bytes(repeating: 1, count: 16), bandNonce: nonce)
        send(1, 27, plain: true) { $0.message(3) { $0.message(33) { $0.int(1, 1) } } }
    }
    func otherAppReopensSession() {
        expected = 0
        sequence = 0
        reply(Data(Frame(kind: .session, sequence: 0, payload: [2, 2, 2, 0, 0x00, 0x10, 3, 2, 0, 3, 0]).encoded))
        otherAppLogsIn()
    }
    func handle(_ p: Bytes) {
        if p[0] == 2 { bulk.append(Bytes(p[2...])); return }
        let body = Bytes(p[2...])
        if p[1] == 2, isUndecided || isMute { swallowed += 1; return }
        guard let m = ProtoReader(p[1] == 2 ? BandCrypto.ctr(key: keys!.toBand, iv: keys!.toBand, body) : body), let t = m.int(1), let s = m.int(2) else {
            if !mayMisread { XCTFail("Band cannot read a message") }
            return
        }
        commands.append((t, s, m))
        switch (t, s) {
        case (1, 26):
            if ignoreLogins > 0 { ignoreLogins -= 1; return }
            phoneNonce = m.message(3)!.message(30)!.data(1)!
            nonce = nonce.map { $0 &+ 1 }
            let new = BandKeys(pairingKey: key, phoneNonce: phoneNonce, bandNonce: nonce)
            offered = new
            isUndecided = true
            send(1, 26, plain: true) { $0.message(3) { $0.message(31) {
                $0.data(1, self.nonce)
                $0.data(2, BandCrypto.hmac(new.fromBand, self.nonce + self.phoneNonce))
            } } }
        case (1, 27):
            guard let new = offered else { return XCTFail("confirmed before the nonce") }
            let proof = m.message(3)!.message(32)!
            // Meanwhile somebody else has asked: this answers a question that no longer counts.
            guard proof.data(1)! == BandCrypto.hmac(new.toBand, phoneNonce + nonce) else { swallowed += 1; return }
            let phone = proof.data(2)!
            let plain = BandCrypto.ctr(key: new.toBand, iv: [2] + new.toBandNonce + Bytes(repeating: 0, count: 10) + [1], Bytes(phone.dropLast(4)))
            // 0 or 1, "iPhone", every capability.
            XCTAssertEqual(Bytes(plain.dropFirst(2)), hex("1a 06 69 50 68 6f 6e 65 20 ff ff ff ff 0f"))
            XCTAssertEqual(plain[0], 8)
            kinds.append(Int(plain[1]))
            isUndecided = false
            isMute = false
            send(1, 27, plain: true) { $0.message(3) { $0.message(33) { $0.int(1, 1) } } }
            keys = new
        case (2, 1): send(2, 1) { $0.message(4) { $0.message(2) { $0.message(1) { $0.int(1, 83); $0.int(2, 2) } } } }
        case (2, 2): send(2, 2) { $0.message(4) { $0.message(3) { $0.text(1, "serial"); $0.text(2, "3.2.8"); $0.text(4, "Xiaomi Smart Band 10") } } }
        case (2, 62): send(2, 62) { $0.message(4) { $0.message(44) { $0.int(1, 20_971_520); $0.int(2, 133_169_152) } } }
        case (2, 22): if let quiet { send(2, 22) { $0.message(4) { $0.data(11, quiet) } } }
        case (2, 23): if quiet != nil, !keepsQuiet { quiet = m.message(4)!.data(11)! }
        case (20, 0):
            if ignoreLists > 0 { ignoreLists -= 1; return }
            if removesAfter > 0 { removesAfter -= 1; if removesAfter == 0 { apps.removeAll { $0.0 != "x.y" } } }
            let apps = apps
            send(20, 0) { $0.message(22) { $0.message(1) { for (package, name) in apps { $0.message(1) {
                $0.text(1, package); $0.data(2, [9, 9]); $0.int(3, 4); $0.int(4, 1)
                if !name.isEmpty { $0.text(5, name) }
            } } } } }
        case (20, 1): if answersInstall { send(20, 1) { $0.message(22) { $0.message(3) { $0.int(1, 0) } } } }
        case (20, 3):
            let app = m.message(22)!.message(5)!
            XCTAssertEqual(app.data(2), [9, 9])
            if !keepsApps, removesAfter == 0 { apps.removeAll { $0.0 == app.text(1) } }
        case (20, 4): if pageOpens { send(20, 6) { $0.message(22) { $0.message(5) { $0.text(1, "x.y"); $0.data(2, [9, 9]) } } } }
        case (22, 0): send(22, 0) { $0.message(24) { $0.message(2) { $0.int(2, 0); $0.int(5, 512) } } }
        default: break
        }
    }
    func count(_ type: Int, _ sub: Int) -> Int { commands.filter { $0.0 == type && $0.1 == sub }.count }
}

/// Another app on the same link, such as Mi Fitness. It opens the session and logs in step by step; like ours, it hears every answer of the Band.
final class OtherApp {
    private let key: Bytes, write: (Data) -> Void
    private var decoder = FrameDecoder(), sequence: UInt8 = 0, nonce = Bytes(repeating: 1, count: 16), keys: BandKeys?
    private var isOpening = false, last: Bytes = []
    private(set) var isIn = false, logins = 0
    /// It gets as far as its question, and its next message is lost.
    var stopsHalfway = false

    init(key: Bytes, write: @escaping (Data) -> Void) { (self.key, self.write) = (key, write) }

    func open() {
        (isIn, isOpening) = (false, true)
        write(Data(Frame(kind: .session, sequence: 0, payload: [1, 1, 3, 0, 1, 0, 0]).encoded))
    }
    func logIn() {
        (isIn, keys) = (false, nil)
        nonce = nonce.map { $0 &+ 1 }
        command(1, 26) { [nonce] in $0.message(3) { $0.message(30) { $0.data(1, nonce) } } }
    }
    /// Asks for the battery.
    func talk() { command(2, 1) }
    private func command(_ type: Int, _ sub: Int, _ body: ((inout Proto) -> Void)? = nil) {
        let m = Proto.build { $0.int(1, type); $0.int(2, sub); body?(&$0) }
        last = [1, type == 1 ? 1 : 2] + (type == 1 ? m : keys!.seal(m))
        sendLast()
    }
    private func sendLast() {
        let number = sequence
        sequence &+= 1
        write(Data(Frame(kind: .data, sequence: number, payload: last).encoded))
    }
    func hear(_ data: Data) {
        for f in decoder.push(Bytes(data)) {
            switch f.kind {
            case .session:
                sequence = 0
                if isOpening { isOpening = false; logIn() }
            case .ack: if f.sequence &+ 1 &- sequence < 128 { sequence = f.sequence &+ 1 }
            case .nack: if f.sequence != sequence { sequence = f.sequence; sendLast() }
            case .data:
                guard f.payload[1] == 1, let m = ProtoReader(Bytes(f.payload[2...])), m.int(1) == 1 else { continue }
                if m.int(2) == 27 { if keys != nil, !isIn { (isIn, logins) = (true, logins + 1) } }
                guard m.int(2) == 26, let proof = m.message(3)?.message(31), let band = proof.data(1) else { continue }
                let new = BandKeys(pairingKey: key, phoneNonce: nonce, bandNonce: band)
                guard BandCrypto.hmac(new.fromBand, band + nonce) == proof.data(2), !stopsHalfway else { continue }
                keys = new
                let phone = Proto.build { $0.int(1, 1); $0.text(3, "iPhone"); $0.int(4, 0xffff_ffff) }
                command(1, 27) { [nonce] in $0.message(3) { $0.message(32) {
                    $0.data(1, BandCrypto.hmac(new.toBand, nonce + band))
                    $0.data(2, BandCrypto.ccmSeal(key: new.toBand, nonce: new.toBandNonce + Bytes(repeating: 0, count: 8), phone))
                } } }
            }
        }
    }
}

/// A phone and a Band with a clock the test moves.
final class Pair {
    let band: FakeBand
    /// Shares the link from the start, and says nothing until it is told to.
    private(set) var other: OtherApp!
    private(set) var events: [BandEvent] = []
    private(set) var session: BandSession!
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var toBand: [Data] = [], toPhone: [Data] = []
    private var busy = false
    /// Messages of ours, not counting confirmations.
    private(set) var sent = 0
    private(set) var log: [String] = []
    /// What our page on the Band has been told.
    var said: [String] { band.commands.filter { $0.0 == 20 && $0.1 == 8 }.compactMap { $0.2.message(22)?.message(9)?.text(2) } }

    init(_ keys: [Bytes], band key: Bytes) {
        band = FakeBand(key: key)
        // Queue both directions: real radios never call back inside a write.
        band.reply = { [unowned self] in toPhone.append($0); run() }
        other = OtherApp(key: key) { [unowned self] in toBand.append($0); run() }
        session = BandSession(keys: keys, clock: { [unowned self] in now }, write: { [unowned self] in
            var decoder = FrameDecoder()
            sent += decoder.push(Bytes($0)).filter { $0.kind != .ack }.count
            toBand.append($0)
            run()
        }, event: { [unowned self] in events.append($0) }, log: { [unowned self] in log.append($0) })
    }
    private func run() {
        guard !busy else { return }
        busy = true
        while !toBand.isEmpty || !toPhone.isEmpty {
            if !toBand.isEmpty { band.receive(toBand.removeFirst()) }
            if !toPhone.isEmpty {
                let d = toPhone.removeFirst()
                session.receive(d.prefix(5))
                session.receive(Data(d.dropFirst(5)))
                other.hear(d)
            }
        }
        busy = false
    }
    func pass(_ seconds: Double) {
        for _ in 0..<Int(seconds * 4) { now += 0.25; session.tick() }
    }
}

final class BandTests: XCTestCase {
    private let key = hex("00112233445566778899aabbccddeeff")

    private func pair() -> Pair { Pair([key], band: key) }
    private func ready() -> Pair {
        let p = pair()
        p.session.start()
        XCTAssertTrue(p.session.isReady)
        return p
    }

    func testPublishedVectors() {
        XCTAssertEqual(AES128(hex("000102030405060708090a0b0c0d0e0f")).encrypt(hex("00112233445566778899aabbccddeeff")),
                       hex("69c4e0d86a7b0430d8cdb78070b4c55a")) // FIPS 197 C.1
        XCTAssertEqual(BandCrypto.ctr(key: hex("2b7e151628aed2a6abf7158809cf4f3c"), iv: hex("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff"),
                                      hex("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51")),
                       hex("874d6191b620e3261bef6864990db6ce9806f66b7970fdff8617187bb9fffdff")) // SP 800-38A F.5.1
        XCTAssertEqual(BandCrypto.ccmSeal(key: hex("404142434445464748494a4b4c4d4e4f"), nonce: hex("10111213141516"),
                                          aad: hex("0001020304050607"), hex("20212223")),
                       hex("7162015b4dac255d")) // SP 800-38C example 1
        XCTAssertEqual(Frame.crc16(Bytes("123456789".utf8)), 0xbb3d)
        XCTAssertEqual(Frame.crc32(Bytes("123456789".utf8)), 0xcbf4_3926)
    }
    func testConnectsAndReadsBattery() {
        let p = ready()
        XCTAssertTrue(p.events.contains(.battery(83)))
        XCTAssertTrue(p.events.contains(.charging(false)))
        XCTAssertTrue(p.events.contains(.model("Xiaomi Smart Band 10")))
        XCTAssertTrue(p.events.contains(.firmware("3.2.8")))
        XCTAssertTrue(p.events.contains(.storage(used: 20_971_520, total: 133_169_152)))
        XCTAssertTrue(p.events.contains(.apps([BandApp(package: "x.y", fingerprint: [9, 9], version: 4),
                                               BandApp(package: "com.other", fingerprint: [9, 9], version: 4, name: "Đồng hồ bấm giờ")])))
        XCTAssertEqual(p.session.backlog, 0)
        XCTAssertEqual(p.band.kinds, [1])
    }
    func testHearsOfTheCharger() {
        let p = ready()
        p.band.send(2, 79) { $0.message(4) { $0.message(49) { $0.int(1, 1) } } }
        XCTAssertEqual(p.events.last { if case .charging = $0 { return true } else { return false } }, .charging(false), "the answer to the question that follows")
        XCTAssertTrue(p.events.contains(.charging(true)))
        XCTAssertEqual(p.band.count(2, 1), 2)
    }
    func testRemovesAnApp() {
        let p = ready()
        p.session.remove("com.other")
        XCTAssertFalse(p.events.contains(.removed("com.other", true)), "only the list tells")
        p.pass(1.25)
        XCTAssertTrue(p.events.contains(.removed("com.other", true)))
        XCTAssertEqual(p.events.last { if case .apps = $0 { return true } else { return false } }, .apps([BandApp(package: "x.y", fingerprint: [9, 9], version: 4)]))
        XCTAssertEqual(p.band.count(20, 3), 1)
        // What is not there cannot be removed.
        p.session.remove("com.other")
        XCTAssertEqual(p.events.last, .removed("com.other", false))
        XCTAssertEqual(p.band.count(20, 3), 1)
    }
    func testABandThatTakesItsTimeOrRefuses() {
        let slow = ready()
        slow.band.removesAfter = 2
        slow.session.remove("com.other")
        slow.pass(2)
        XCTAssertFalse(slow.events.contains(.removed("com.other", true)))
        slow.pass(2)
        XCTAssertTrue(slow.events.contains(.removed("com.other", true)))
        let stubborn = ready()
        stubborn.band.keepsApps = true
        stubborn.session.remove("com.other")
        stubborn.pass(10)
        XCTAssertTrue(stubborn.events.contains(.removed("com.other", false)))
        XCTAssertFalse(stubborn.events.contains(.removed("com.other", true)))
    }
    func testAnInstallationWithoutAnAnswerEnds() {
        let p = ready()
        p.band.answersInstall = false
        p.session.install(package: "x.y", version: 5, bytes: [0x50, 0x4b, 1, 2, 3])
        p.pass(29)
        XCTAssertFalse(p.events.contains(.installFailed(.noAnswer)))
        p.pass(2)
        XCTAssertTrue(p.events.contains(.installFailed(.noAnswer)))
        XCTAssertTrue(p.session.hasRoom)
    }

    func testFindsTheKeyThatFits() {
        let p = Pair([Bytes(repeating: 1, count: 16), key], band: key)
        p.session.start()
        XCTAssertTrue(p.session.isReady)
        XCTAssertEqual(p.session.key, key)
    }
    func testWrongKey() {
        let p = Pair([key], band: Bytes(repeating: 1, count: 16))
        p.session.start()
        p.pass(8)
        XCTAssertEqual(p.events, [.failed(.keyRejected)])
    }
    func testNoAnswer() {
        let p = pair()
        p.band.silent = true
        p.session.start()
        p.pass(18)
        XCTAssertEqual(p.events, [.failed(.noAnswer)])
    }
    func testLoginIsTriedAgain() {
        let p = pair()
        p.band.ignoreLogins = 2
        p.session.start()
        XCTAssertFalse(p.session.isReady)
        p.pass(6.5)
        XCTAssertTrue(p.session.isReady)
    }
    private func lists(_ p: Pair) -> Int { p.events.filter { if case .apps = $0 { return true } else { return false } }.count }
    func testTheListOfAppsIsAskedForAgain() {
        let p = pair()
        p.band.ignoreLists = 1
        p.session.start()
        XCTAssertTrue(p.session.isReady)
        XCTAssertFalse(p.session.open("x.y"), "nothing can be opened without the list")
        p.pass(1.5)
        XCTAssertEqual(p.band.count(20, 0), 1)
        p.pass(0.75)
        XCTAssertEqual(lists(p), 1)
        XCTAssertTrue(p.session.open("x.y"))
        // Once it is there, nobody asks any more.
        p.pass(20)
        XCTAssertEqual(p.band.count(20, 0), 2)
    }
    func testABandWithoutAppsIsKept() {
        let p = pair()
        p.band.ignoreLists = 99
        p.session.start()
        p.pass(20)
        XCTAssertEqual(p.band.count(20, 0), 3)
        XCTAssertTrue(p.session.isReady)
        XCTAssertFalse(p.events.contains(.failed(.noAnswer)))
        p.session.notify(id: 1, title: "120 m", body: "b", appName: "c", package: "d", timestamp: "e")
        XCTAssertEqual(p.band.commands.last?.0, 7)
    }
    func testABandThatNoLongerListsItsAppsIsLeft() {
        let p = pair()
        p.band.ignoreLists = 99
        p.session.listsApps = true
        p.session.start()
        p.pass(5.5)
        XCTAssertTrue(p.session.isReady)
        p.pass(1)
        XCTAssertEqual(p.band.count(20, 0), 3)
        XCTAssertEqual(p.events.last, .failed(.noAnswer))
        XCTAssertFalse(p.session.isReady)
    }
    func testTheListComesAfterTheLinkWasTaken() {
        let p = pair()
        p.band.ignoreLists = 1
        p.session.start()
        p.band.otherAppLogsIn()
        XCTAssertEqual(p.events.last, .taken)
        // Nobody asks while the link is another app's.
        p.pass(20)
        XCTAssertEqual(p.band.count(20, 0), 1)
        XCTAssertTrue(p.session.isReady)
        p.session.reclaim()
        XCTAssertEqual(lists(p), 1)
    }
    func testLostPacketIsRepeated() {
        let p = ready()
        p.band.dropNext = 1
        p.session.notify(id: 1, title: "a", body: "b", appName: "c", package: "d", timestamp: "e")
        XCTAssertEqual(p.session.backlog, 1)
        p.pass(0.75)
        XCTAssertEqual(p.session.backlog, 0)
        XCTAssertEqual(p.band.commands.last?.0, 7)
        XCTAssertEqual(p.band.commands.last?.2.message(9)?.message(3)?.message(1)?.text(3), "a")
    }
    func testLostPacketAmongSeveral() {
        let p = ready()
        p.band.dropNext = 1
        for i in 0..<6 { p.session.message("x.y", Bytes("m\(i)".utf8)) }
        p.pass(1.5)
        let texts = p.band.commands.filter { $0.0 == 20 && $0.1 == 8 }.compactMap { $0.2.message(22)?.message(9)?.text(2) }
        XCTAssertEqual(texts, ["m0", "m1", "m2", "m3", "m4", "m5"])
    }
    func testSilenceEndsTheSession() {
        let p = ready()
        p.band.silent = true
        p.session.message("x.y", [1])
        p.pass(3)
        XCTAssertFalse(p.events.contains(.failed(.lost)))
        p.pass(2)
        XCTAssertEqual(p.events.last, .failed(.lost))
        XCTAssertFalse(p.session.isReady)
    }
    func testBusyRadioIsNotSilence() {
        let p = ready()
        p.band.silent = true
        p.session.radioBusy = { true }
        p.session.message("x.y", [1])
        p.pass(20)
        XCTAssertFalse(p.events.contains(.failed(.lost)))
    }
    func testOpenAppAndMessage() {
        let p = ready()
        XCTAssertFalse(p.session.open("missing"))
        XCTAssertTrue(p.session.open("x.y"))
        XCTAssertTrue(p.events.contains(.appOpened("x.y")))
        // The app on the Band asked for its phone app and was told that it is here.
        let status = p.band.commands.last { $0.0 == 20 && $0.1 == 7 }?.2.message(22)?.message(8)
        XCTAssertEqual(status?.int(2), 1)
        XCTAssertEqual(status?.message(1)?.data(2), [9, 9])
        p.session.message("x.y", Bytes("hi".utf8))
        XCTAssertEqual(p.band.commands.last?.2.message(22)?.message(9)?.text(2), "hi")
        p.band.page("{}")
        XCTAssertEqual(p.events.last, .appMessage("x.y", Bytes("{}".utf8)))
        p.session.tellPresence("x.y", here: false)
        XCTAssertEqual(p.band.commands.last?.2.message(22)?.message(8)?.int(2), 2)
    }
    func testPicturesWaitForDirections() {
        let pair = ready(), package = "x.y"
        var rooms = 0
        pair.session.onRoom = { rooms += 1 }
        XCTAssertTrue(pair.session.hasRoom)
        pair.band.silent = true
        for i in 0..<4 { pair.session.message(package, [UInt8(i)], urgent: false) }
        XCTAssertFalse(pair.session.hasRoom)
        pair.session.message(package, [98], coalesceKey: "words")
        XCTAssertFalse(pair.session.isUnderway("words"))
        pair.session.message(package, [99], coalesceKey: "words")
        for i in 4..<8 { pair.session.message(package, [UInt8(i)], urgent: false) }
        XCTAssertEqual(rooms, 0)
        pair.band.silent = false
        pair.pass(3)
        XCTAssertEqual(pair.session.backlog, 0)
        XCTAssertGreaterThan(rooms, 0)
        let order = pair.band.commands.compactMap { $0.0 == 20 && $0.1 == 8 ? $0.2.message(22)?.message(9)?.data(2)?.first : nil }
        XCTAssertEqual(order, [0, 1, 2, 3, 99, 4, 5, 6, 7])
        // Directions on their way do not keep a picture back.
        pair.band.silent = true
        pair.session.message(package, [1])
        pair.session.message(package, [2])
        XCTAssertTrue(pair.session.hasRoom)
    }
    func testRegistersAsAndroidThenAsPhone() {
        let p = ready()
        p.session.register()
        XCTAssertEqual(p.band.kinds, [1, 0])
        XCTAssertTrue(p.session.isHeld)
        p.session.message("x.y", Bytes("held".utf8))
        XCTAssertEqual(p.band.count(20, 8), 0)
        p.pass(1.25)
        XCTAssertEqual(p.band.kinds, [1, 0, 1])
        XCTAssertTrue(p.events.contains(.registered(true)))
        XCTAssertEqual(p.band.commands.last?.2.message(22)?.message(9)?.text(2), "held")
    }
    func testFailedRegistrationKeepsTheSession() {
        let p = ready()
        p.band.ignoreLogins = 99
        p.session.register()
        p.pass(16)
        XCTAssertEqual(p.events.last, .registered(false))
        XCTAssertTrue(p.session.isReady)
        p.session.message("x.y", Bytes("still".utf8))
        XCTAssertEqual(p.band.commands.last?.2.message(22)?.message(9)?.text(2), "still")
    }
    func testSharesTheLinkWithAnotherApp() {
        let p = ready()
        // Answers to somebody else's frames show where the numbering has got to.
        p.band.otherAppSends(3)
        p.session.message("x.y", Bytes("a".utf8))
        XCTAssertEqual(p.band.commands.last?.2.message(22)?.message(9)?.text(2), "a")
        XCTAssertEqual(p.session.backlog, 0)
    }
    func testAnotherAppTakesTheLinkAndWeTakeItBack() {
        let p = ready()
        p.band.otherAppLogsIn()
        XCTAssertEqual(p.events.last, .taken)
        p.session.message("x.y", Bytes("wait".utf8))
        XCTAssertEqual(p.band.count(20, 8), 0)
        p.session.reclaim()
        // A login right behind another one goes unanswered: first the other app has to be quiet.
        p.pass(1.25)
        XCTAssertFalse(p.events.contains(.reclaimed))
        p.pass(0.5)
        XCTAssertTrue(p.events.contains(.reclaimed))
        XCTAssertEqual(p.said, ["wait"])
        XCTAssertFalse(p.session.isHeld)
    }
    func testUnreadableMessagesMeanAnotherLogin() {
        let p = ready()
        // Its login went unnoticed.
        p.band.keys = BandKeys(pairingKey: key, phoneNonce: Bytes(repeating: 1, count: 16), bandNonce: p.band.nonce)
        for _ in 0..<2 { p.band.page("{\"t\":\"PONG\"}") }
        XCTAssertFalse(p.events.contains(.taken))
        p.band.page("{\"t\":\"PONG\"}")
        XCTAssertEqual(p.events.last, .taken)
        p.session.reclaim()
        p.pass(1.75)
        XCTAssertTrue(p.events.contains(.reclaimed))
    }
    func testAnotherAppReopensTheSession() {
        let p = ready()
        p.band.otherAppReopensSession()
        XCTAssertEqual(p.events.last, .taken)
        p.session.reclaim()
        p.pass(1.75)
        XCTAssertTrue(p.events.contains(.reclaimed))
        p.session.message("x.y", Bytes("back".utf8))
        XCTAssertEqual(p.band.commands.last?.2.message(22)?.message(9)?.text(2), "back")
    }
    func testInstallUploadsWholePackage() {
        let p = ready()
        let file: Bytes = [0x50, 0x4b] + (0..<5000).map { UInt8(truncatingIfNeeded: $0 * 7) }
        p.session.install(package: "x.y", version: 1, bytes: file)
        let body = p.band.bulk.flatMap { $0[4...] }
        XCTAssertEqual(Bytes(body[22..<body.count - 4]), file)
        XCTAssertEqual(Bytes(body[2..<18]), BandCrypto.md5(file))
        XCTAssertEqual(p.band.bulk.last.map { [$0[0], $0[2]] }, [UInt8(p.band.bulk.count), UInt8(p.band.bulk.count)])
        XCTAssertTrue(p.events.contains(.installProgress(1)))
        p.band.send(20, 2) { _ in }
        XCTAssertTrue(p.events.contains(.installed))
    }
    func testInstallSurvivesLosses() {
        let p = ready()
        let file: Bytes = [0x50, 0x4b] + (0..<9000).map { UInt8(truncatingIfNeeded: $0 * 13) }
        p.band.lossy = 5
        p.session.install(package: "x.y", version: 1, bytes: file)
        p.pass(30)
        let body = p.band.bulk.flatMap { $0[4...] }
        XCTAssertEqual(Bytes(body.dropFirst(22).dropLast(4)), file)
        XCTAssertTrue(p.events.contains(.installProgress(1)))
        XCTAssertTrue(p.session.isReady)
    }
    func testDecoderSurvivesNoise() {
        var d = FrameDecoder()
        let f = Frame(kind: .data, sequence: 3, payload: [1, 2, 3])
        XCTAssertEqual(d.push([0xa5, 1, 2] + f.encoded + f.encoded.prefix(4)), [f])
        XCTAssertEqual(d.push(Bytes(f.encoded.dropFirst(4))), [f])
    }
    func testKeyParsingAndImport() throws {
        let k = "00112233445566778899aabbccddeeff"
        XCTAssertEqual(PairingKey.parse(" 0x\(k.uppercased()) "), key)
        XCTAssertNil(PairingKey.parse("0011"))
        XCTAssertEqual(PairingKey.find(in: Data(#"{"detail":{"encrypt_key":"\#(k)"},"md5":"ffffffffffffffffffffffffffffffff"}"#.utf8)), [k])
        let plist = try PropertyListSerialization.data(fromPropertyList: ["$objects": ["$null", "encryptKey", k]], format: .binary, options: 0)
        XCTAssertEqual(PairingKey.find(in: plist), [k])
        XCTAssertEqual(PairingKey.find(in: Data("no key here ffffffffffffffffffffffffffffffff".utf8)), [])
        // A device record: the labelled value comes first, others that look alike follow.
        let other = "0123456789abcdef0123456789abcdef"
        let record = try PropertyListSerialization.data(fromPropertyList: ["$objects": ["$null", "did", other, "encryptKey", k]], format: .binary, options: 0)
        XCTAssertEqual(Set(PairingKey.candidates(in: record)), [k, other])
        XCTAssertEqual(PairingKey.candidates(in: Data(#"{"did":"\#(other)","encryptKey":"\#(k)"}"#.utf8)), [k, other])
    }
}
