import Foundation
import XCTest
@testable import BandLink

final class TransportTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func packet(_ value: UInt8, urgent: Bool = false, key: String? = nil, expiresAt: Date? = nil) -> BandPipe.Packet {
        BandPipe.Packet(channel: .command, body: [value], urgent: urgent, coalesceKey: key, expiresAt: expiresAt)
    }

    func testLatestValueReplacesQueuedPosition() {
        var pipe = BandPipe(window: 1)
        _ = pipe.add(packet(1, urgent: true), t0)
        _ = pipe.add(packet(3, key: "position"), t0)
        _ = pipe.add(packet(4, key: "position"), t0)
        XCTAssertEqual(pipe.backlog, 2)
        XCTAssertTrue(pipe.backlogBytes >= 2)
        let result = pipe.confirmed(0, t0)
        XCTAssertEqual(result.arrived.map { $0.body[0] }, [1])
        XCTAssertEqual(result.send.map { $0.packet.body[0] }, [4])
        // What has been sent can be neither replaced nor taken back.
        XCTAssertTrue(pipe.isUnderway("position"))
        XCTAssertFalse(pipe.takeBack("position"))
        _ = pipe.add(packet(5, key: "position"), t0)
        XCTAssertTrue(pipe.takeBack("position"))
        XCTAssertEqual(pipe.backlog, 1)
    }

    func testExpiredQueuedPacketsAreDropped() {
        var pipe = BandPipe(window: 1)
        for i in 1...3 { _ = pipe.add(packet(UInt8(i), expiresAt: t0 + 1), t0) }
        let result = pipe.tick(t0 + 2, radioBusy: true)
        XCTAssertEqual(result?.dropped.map { $0.body[0] }, [2, 3])
        XCTAssertEqual(pipe.backlog, 1, "the first is on the air")
    }

    /// The time an answer takes counts from the first try.
    func testARepeatKeepsItsFirstTime() {
        var pipe = BandPipe()
        _ = pipe.add(packet(1), t0)
        _ = pipe.tick(t0 + 0.3, radioBusy: true)
        let again = pipe.tick(t0 + 1, radioBusy: false)
        XCTAssertEqual(again?.send.map(\.packet.sends), [2])
        XCTAssertEqual(pipe.confirmed(0, t0 + 1.2).arrived.map(\.sentAt), [t0])
    }

    /// A slow Band makes the phone wait longer before it repeats, but never so long that a single lost frame looks like a dead link.
    func testALostFrameIsNoDeadLink() {
        var pipe = BandPipe(), now = t0
        // Every answer comes only after a repeat: the phone gets used to waiting.
        for i in 0..<4 as Range<UInt8> {
            _ = pipe.add(packet(i), now)
            while pipe.tick(now, radioBusy: false)?.send.isEmpty ?? false { now += 0.25 }
            _ = pipe.confirmed(i, now)
        }
        _ = pipe.add(.init(channel: .bulk, body: Bytes(repeating: 0, count: 3000)), now)
        var repeats = 0, from = now
        while let r = pipe.tick(now, radioBusy: false) {
            if !r.send.isEmpty { repeats += 1 }
            now += 0.25
            if now.timeIntervalSince(from) > 60 { return XCTFail("never gives up") }
        }
        XCTAssertGreaterThanOrEqual(repeats, 3)
        XCTAssertLessThan(now.timeIntervalSince(from), 8)

        // One frame gets lost, its repeat does not.
        pipe = BandPipe()
        now = t0
        from = now
        _ = pipe.add(.init(channel: .bulk, body: Bytes(repeating: 0, count: 3000)), now)
        while pipe.tick(now, radioBusy: false)?.send.isEmpty ?? false { now += 0.25 }
        XCTAssertLessThan(now.timeIntervalSince(from), 2)
        XCTAssertEqual(pipe.confirmed(0, now + 1).arrived.count, 1)
    }

    func testTraceExportsNdjson() throws {
        let trace = LatencyTrace(sessionID: "s")
        trace.record(traceID: "t", sequence: 3, kind: "position", stage: "ble_write", bytes: 12)
        XCTAssertEqual(trace.events.count, 1)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: trace.ndjson) as? [String: Any])
        XCTAssertEqual(object["sessionID"] as? String, "s")
        XCTAssertEqual(object["stage"] as? String, "ble_write")
        XCTAssertEqual(object["bytes"] as? Int, 12)
    }

    func testTheTraceDoesNotGrowForEver() {
        let trace = LatencyTrace(sessionID: "s")
        for i in 0..<20_000 { trace.record(traceID: "", sequence: i, kind: "position", stage: "ack") }
        XCTAssertEqual(trace.events.count, 5000)
        XCTAssertEqual(trace.events.first?.sequence, 15_000)
        XCTAssertEqual(trace.events.last?.sequence, 19_999)
    }

    func testRideEnvelopeCarriesSessionAndTime() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var wire = RideWire(sessionID: "ride", clock: { now }, metadata: true)
        let bytes = wire.message(.alert, ["text": "turn"])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any])
        XCTAssertEqual(object["v"] as? Int, 2)
        XCTAssertEqual(object["s"] as? String, "ride")
        XCTAssertEqual(object["n"] as? Int, 1)
        XCTAssertEqual(object["ts"] as? Int, 1_800_000_000_000)
    }

    /// An update names the one it builds on; one that is complete, or was never sent, is not built on.
    func testAnUpdateNamesTheOneBefore() throws {
        var wire = RideWire()
        func base(_ bytes: Bytes?) throws -> Int? {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(XCTUnwrap(bytes))) as? [String: Any])["b"] as? Int
        }
        XCTAssertNil(try base(wire.update(["kph": 1])))
        _ = wire.message(.ping)
        XCTAssertEqual(try base(wire.update(["kph": 2])), 1)
        XCTAssertEqual(try base(wire.update(["kph": 3])), 3)
        wire.undo()
        XCTAssertEqual(try base(wire.update(["kph": 4])), 3)
        wire.forget()
        XCTAssertNil(try base(wire.update(["kph": 4])))
    }
}
