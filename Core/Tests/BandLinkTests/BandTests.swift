import XCTest
@testable import BandLink

private func hex(_ s: String) -> Bytes {
    let c = Array(s.filter { $0 != " " })
    return stride(from: 0, to: c.count, by: 2).map { UInt8(String(c[$0...$0 + 1]), radix: 16)! }
}

/// The Band's side of the conversation, written separately from BandSession.
private final class FakeBand {
    let key: Bytes
    let nonce = Bytes(repeating: 7, count: 16)
    var decoder = FrameDecoder()
    var keys: BandKeys?
    var phoneNonce: Bytes = []
    var expected: UInt8 = 0
    var sequence: UInt8 = 0
    var reply: (Data) -> Void = { _ in }
    var commands: [(Int, Int, ProtoReader)] = []
    var bulk: [Bytes] = []
    var dropNext = 0
    var silent = false

    init(key: Bytes) { self.key = key }

    func send(_ type: Int, _ sub: Int, plain: Bool = false, _ body: (inout Proto) -> Void) {
        let m = Proto.build { $0.int(1, type); $0.int(2, sub); body(&$0) }
        // Band to phone uses the other key.
        let data = plain ? m : BandCrypto.ctr(key: keys!.fromBand, iv: keys!.fromBand, m)
        reply(Data(Frame(kind: .data, sequence: sequence, payload: [1, plain ? 1 : 2] + data).encoded))
        sequence &+= 1
    }
    func receive(_ data: Data) {
        guard !silent else { return }
        for f in decoder.push(Bytes(data)) {
            switch f.kind {
            case .session:
                reply(Data(Frame(kind: .session, sequence: 0, payload: [2, 2, 2, 0, 0x00, 0x10, 3, 2, 0, 3, 0]).encoded))
            case .data:
                if dropNext > 0 { dropNext -= 1; continue }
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
    func handle(_ p: Bytes) {
        if p[0] == 2 { bulk.append(Bytes(p[2...])); return }
        let body = Bytes(p[2...])
        let m = ProtoReader(p[1] == 2 ? BandCrypto.ctr(key: keys!.toBand, iv: keys!.toBand, body) : body)!
        let t = m.int(1)!, s = m.int(2)!
        commands.append((t, s, m))
        switch (t, s) {
        case (1, 26):
            phoneNonce = m.message(3)!.message(30)!.data(1)!
            keys = BandKeys(pairingKey: key, phoneNonce: phoneNonce, bandNonce: nonce)
            send(1, 26, plain: true) { $0.message(3) { $0.message(31) {
                $0.data(1, self.nonce)
                $0.data(2, BandCrypto.hmac(self.keys!.fromBand, self.nonce + self.phoneNonce))
            } } }
        case (1, 27):
            XCTAssertEqual(m.message(3)!.message(32)!.data(1)!, BandCrypto.hmac(keys!.toBand, phoneNonce + nonce))
            send(1, 27, plain: true) { $0.message(3) { $0.message(33) { $0.int(1, 1) } } }
        case (2, 1): send(2, 1) { $0.message(4) { $0.message(2) { $0.message(1) { $0.int(1, 83) } } } }
        case (20, 0):
            send(20, 0) { $0.message(22) { $0.message(1) { $0.message(1) { $0.text(1, "x.y"); $0.data(2, [9, 9]); $0.int(3, 4) } } } }
        case (20, 1): send(20, 1) { $0.message(22) { $0.message(3) { $0.int(1, 0) } } }
        case (20, 4): send(20, 6) { $0.message(22) { $0.message(5) { $0.text(1, "x.y"); $0.data(2, [9, 9]) } } }
        case (22, 0): send(22, 0) { $0.message(24) { $0.message(2) { $0.int(2, 0); $0.int(5, 512) } } }
        default: break
        }
    }
}

final class BandTests: XCTestCase {
    private let key = hex("00112233445566778899aabbccddeeff")
    private let phone = BandSession.Phone(name: "iPhone", system: 18, region: "VI", kind: 1)

    private func pair(bandKey: Bytes? = nil) -> (BandSession, FakeBand, () -> [BandEvent]) {
        let band = FakeBand(key: bandKey ?? key)
        var events: [BandEvent] = []
        // Queue both directions: real radios never call back inside a write.
        var toBand: [Data] = [], toPhone: [Data] = []
        var busy = false
        var session: BandSession!
        func run() {
            guard !busy else { return }
            busy = true
            while !toBand.isEmpty || !toPhone.isEmpty {
                if !toBand.isEmpty { band.receive(toBand.removeFirst()) }
                if !toPhone.isEmpty {
                    let d = toPhone.removeFirst()
                    session.receive(d.prefix(5))
                    session.receive(Data(d.dropFirst(5)))
                }
            }
            busy = false
        }
        band.reply = { toPhone.append($0); run() }
        session = BandSession(key: key, phone: phone, write: { toBand.append($0); run() }, event: { events.append($0) })
        return (session, band, { events })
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
        let (s, _, events) = pair()
        s.start()
        XCTAssertTrue(s.isReady)
        XCTAssertTrue(events().contains(.battery(83)))
        XCTAssertTrue(events().contains(.apps([BandApp(package: "x.y", fingerprint: [9, 9], version: 4)])))
        XCTAssertEqual(s.backlog, 0)
    }
    func testWrongKey() {
        let (s, _, events) = pair(bandKey: Bytes(repeating: 1, count: 16))
        s.start()
        XCTAssertEqual(events(), [.failed(.keyRejected)])
    }
    func testNoAnswer() {
        let (s, band, events) = pair()
        band.silent = true
        let t = Date()
        s.start(now: t)
        for i in 1...6 { s.tick(now: t + Double(i) * 3) }
        XCTAssertEqual(events(), [.failed(.noAnswer)])
    }
    func testLostPacketIsRepeated() {
        let (s, band, _) = pair()
        s.start()
        band.dropNext = 1
        s.notify(id: 1, title: "a", body: "b", appName: "c", package: "d", timestamp: "e")
        XCTAssertEqual(s.backlog, 1)
        s.tick(now: Date() + 5)
        XCTAssertEqual(s.backlog, 0)
        XCTAssertEqual(band.commands.last?.0, 7)
        XCTAssertEqual(band.commands.last?.2.message(9)?.message(3)?.message(1)?.text(3), "a")
    }
    func testOpenAppAndMessage() {
        let (s, band, events) = pair()
        s.start()
        XCTAssertFalse(s.open("missing"))
        XCTAssertTrue(s.open("x.y"))
        XCTAssertTrue(events().contains(.appOpened("x.y")))
        s.message("x.y", Bytes("hi".utf8))
        XCTAssertEqual(band.commands.last?.2.message(22)?.message(9)?.text(2), "hi")
    }
    func testInstallUploadsWholePackage() {
        let (s, band, events) = pair()
        s.start()
        let file: Bytes = [0x50, 0x4b] + (0..<5000).map { UInt8(truncatingIfNeeded: $0 * 7) }
        s.install(package: "x.y", version: 1, bytes: file)
        let body = band.bulk.flatMap { $0[4...] }
        XCTAssertEqual(Bytes(body[22..<body.count - 4]), file)
        XCTAssertEqual(Bytes(body[2..<18]), BandCrypto.md5(file))
        XCTAssertEqual(band.bulk.last.map { [$0[0], $0[2]] }, [UInt8(band.bulk.count), UInt8(band.bulk.count)])
        XCTAssertTrue(events().contains(.installProgress(1)))
        band.send(20, 2) { _ in }
        XCTAssertTrue(events().contains(.installed))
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
    }
}
