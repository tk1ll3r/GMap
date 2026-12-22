import XCTest
@testable import BandLink

/// Stands for the class Mi Fitness stores its devices with, which this app does not have. The archiver wants it at the top of the module.
final class StoredDevice: NSObject, NSCoding {
    private let fields: [String: String]
    init(_ fields: [String: String]) { self.fields = fields }
    func encode(with coder: NSCoder) { for (name, value) in fields { coder.encode(value as NSString, forKey: name) } }
    required init?(coder: NSCoder) { nil }
}

final class PairedWatchTests: XCTestCase {
    private let key = "00112233445566778899aabbccddeeff"
    private var devices: [[String: String]] {
        [["name": "Xiaomi Smart Band 10", "model": "miwear.watch.n67cn", "mac": "D0:62:2C:11:BE:A9", "did": "blt.3.1abc", "encryptKey": key, "firmwareVersion": "3.2.8"],
         ["name": "Đồng hồ của Thương", "model": "midr.watch.k62", "mac": "D0:62:2C:11:00:01", "did": "9", "encryptKey": "ffeeddccbbaa99887766554433221100"],
         ["name": "Cân", "model": "yunmai.scales", "mac": "D0:62:2C:11:00:02"]]
    }
    private func check(_ found: [PairedWatch], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(found.map(\.name), ["Xiaomi Smart Band 10", "Đồng hồ của Thương"], file: file, line: line)
        XCTAssertEqual(found.first?.title, "Xiaomi Smart Band 10 BEA9", file: file, line: line)
        XCTAssertEqual(found.first?.key, PairingKey.parse(key), file: file, line: line)
        XCTAssertEqual(found.map(\.isBand), [true, false], file: file, line: line)
        XCTAssertEqual(found.last?.model, "midr.watch.k62", file: file, line: line)
    }

    func testReadsAKeyedArchive() throws {
        let data = try NSKeyedArchiver.archivedData(withRootObject: NSArray(array: devices.map(StoredDevice.init)), requiringSecureCoding: false)
        check(PairedWatch.list(in: data))
        // The same device twice is one watch.
        let twice = try NSKeyedArchiver.archivedData(withRootObject: NSArray(array: [StoredDevice(devices[0]), StoredDevice(devices[0])]), requiringSecureCoding: false)
        XCTAssertEqual(PairedWatch.list(in: twice).count, 1)
    }
    func testReadsText() throws {
        check(PairedWatch.list(in: try JSONSerialization.data(withJSONObject: ["list": devices])))
    }
    func testNothingUseful() throws {
        XCTAssertEqual(PairedWatch.list(in: Data()), [])
        XCTAssertEqual(PairedWatch.list(in: Data("bplist00".utf8) + Data(repeating: 0xff, count: 60)), [])
        let good = Bytes(try NSKeyedArchiver.archivedData(withRootObject: NSArray(array: devices.map(StoredDevice.init)), requiringSecureCoding: false))
        // Damaged anywhere it may find less, but it must not fall over.
        for i in stride(from: 8, to: good.count, by: 3) {
            var bad = good
            bad[i] ^= 0xa5
            _ = PairedWatch.list(in: Data(bad))
            _ = PairedWatch.list(in: Data(good.prefix(i)))
        }
    }
    func testANameThatHasItsNumberAlready() {
        let watch = PairedWatch(name: "Xiaomi Smart Band 10 BEA9", model: "", address: "d0:62:2c:11:be:a9", key: [])
        XCTAssertEqual(watch.title, "Xiaomi Smart Band 10 BEA9")
        XCTAssertEqual(PairedWatch(name: "", model: "", address: "", key: []).title, "Xiaomi Smart Band")
    }
    func testAdvice() {
        XCTAssertTrue(BandFailure.installRejected(3).installAdvice.contains("hết chỗ"))
        XCTAssertTrue(BandFailure.installRejected(4).installAdvice.contains("Pin"))
        XCTAssertTrue(BandFailure.installRejected(99).installAdvice.contains("99"))
        XCTAssertTrue(BandFailure.noAnswer.installAdvice.contains("không trả lời"))
    }
}
