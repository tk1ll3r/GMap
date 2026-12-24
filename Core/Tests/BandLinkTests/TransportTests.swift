import Foundation
import XCTest
@testable import BandLink

final class TransportTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func packet(_ value: UInt8, urgent: Bool = false, key: String? = nil,
                        expiresAt: Date? = nil, reserve: Bool = true) -> BandPipe.Packet {
        BandPipe.Packet(channel: .command, body: [value], urgent: urgent,
                        coalesceKey: key, expiresAt: expiresAt,
                        usesUrgentReserve: reserve, kind: urgent ? "control" : "position")
    }

    func testReservedSlotLetsUrgentMessagePassMapPictures() {
        var pipe = BandPipe(policy: TransportPolicy(window: 4, urgentReserve: 1))
        var order: [UInt8] = []
        for i in 0..<4 { order += pipe.add(packet(UInt8(i)), t0).send.map { $0.packet.body[0] } }
        XCTAssertEqual(order, [0, 1, 2])
        let urgent = pipe.add(packet(99, urgent: true), t0).send.map { $0.packet.body[0] }
        XCTAssertEqual(urgent, [99])
    }

    func testLatestValueReplacesQueuedPosition() {
        var pipe = BandPipe(policy: TransportPolicy(window: 1, urgentReserve: 0))
        _ = pipe.add(packet(1, urgent: true, reserve: false), t0)
        _ = pipe.add(packet(3, key: "position"), t0)
        _ = pipe.add(packet(4, key: "position"), t0)
        XCTAssertEqual(pipe.backlog, 2)
        XCTAssertTrue(pipe.backlogBytes >= 2)
        let result = pipe.confirmed(0, t0)
        XCTAssertEqual(result.arrived.map { $0.body[0] }, [1])
        XCTAssertEqual(result.send.map { $0.packet.body[0] }, [4])
    }

    func testExpiredQueuedPacketsAreDropped() {
        var pipe = BandPipe(policy: TransportPolicy(window: 2, urgentReserve: 1))
        _ = pipe.add(packet(1, expiresAt: t0.addingTimeInterval(1)), t0)
        _ = pipe.add(packet(2, expiresAt: t0.addingTimeInterval(1)), t0)
        _ = pipe.add(packet(3, expiresAt: t0.addingTimeInterval(1)), t0)
        let result = pipe.tick(t0.addingTimeInterval(2), radioBusy: true)
        XCTAssertEqual(result?.dropped.map { $0.body[0] }, [2, 3])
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

    func testRendererFeedbackAdjustsPositionDeadline() throws {
        let session = try XCTUnwrap(BandSession(keys: [Array(repeating: 7, count: 16)], write: { _ in }, event: { _ in }))
        XCTAssertEqual(session.positionDeadline, 0.9, accuracy: 0.001)
        session.recordRenderer(draw: 40, total: 80)
        XCTAssertEqual(session.positionDeadline, 0.4, accuracy: 0.001)
        session.recordRenderer(draw: 300, total: 500)
        XCTAssertEqual(session.positionDeadline, 0.6, accuracy: 0.001)
    }

    func testRideEnvelopeCarriesSessionTimeAndExpiry() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var wire = RideWire(sessionID: "ride", clock: { now }, metadata: true)
        let bytes = wire.message(.alert, ["text": "turn"], ttl: 0.9)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any])
        XCTAssertEqual(object["v"] as? Int, 2)
        XCTAssertEqual(object["s"] as? String, "ride")
        XCTAssertEqual(object["n"] as? Int, 1)
        XCTAssertEqual(object["ts"] as? Int, 1_800_000_000_000)
        XCTAssertEqual(object["e"] as? Int, 1_800_000_000_900)
    }
}
