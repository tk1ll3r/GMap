import BandLink
import NavCore
import XCTest
@testable import BandMap

final class FaceTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private func route() throws -> Route {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("NavCoreTests/Fixtures/stops.json")
        return try Route.parse(Data(contentsOf: file))[0]
    }

    func testFaceOfARealRide() throws {
        let route = try route()
        var guide = Guide(route)
        let (here, _) = route.position(at: 200)
        guard case .onRoute(let p) = guide.update(Fix(coord: here, accuracy: 5, speed: 8, course: nil, time: Date())).0 else {
            return XCTFail("not on the route")
        }
        var face = BandFace()
        face.progress = p
        face.length = route.length
        face.kph = 29
        face.limit = 50
        let f = face.fields(now: Date(timeIntervalSince1970: 0), calendar: utc)
        XCTAssertEqual(f["turn"], .text(p.next.turn.rawValue))
        XCTAssertEqual(f["dist"], .text(Say.short(p.toNext)))
        XCTAssertEqual(f["kph"], 29)
        XCTAssertEqual(f["limit"], 50)
        XCTAssertEqual(f["note"], "")
        XCTAssertEqual(f["eta"], .text(BandFace.clock(Date(timeIntervalSince1970: p.secondsLeft), utc)))
        // Standing still changes nothing, so nothing is sent.
        var wire = RideWire()
        XCTAssertNotNil(wire.update(f))
        XCTAssertNil(wire.update(face.fields(now: Date(timeIntervalSince1970: 1), calendar: utc)))
    }
    func testWithoutAPosition() {
        var face = BandFace()
        face.problem = "Mất tín hiệu GPS"
        XCTAssertEqual(face.fields()["note"], "Mất tín hiệu GPS")
        XCTAssertNil(face.fields()["turn"])
    }
    func testBuzzes() {
        XCTAssertEqual(BandAlert.turnNow(.left, "").fields["times"], 1)
        XCTAssertEqual(BandAlert.turnNow(.right, "").fields["times"], 2)
        XCTAssertEqual(BandAlert.turnNow(.right, "").fields["buzz"], "long")
        XCTAssertEqual(BandAlert.turnAhead("").fields["buzz"], "short")
        XCTAssertEqual(BandAlert.speeding(50).fields["text"], "Giới hạn 50 km/h")
    }
    func testBriefTime() {
        XCTAssertEqual(Say.brief(20), "1 phút")
        XCTAssertEqual(Say.brief(59 * 60), "59 phút")
        XCTAssertEqual(Say.brief(65 * 60), "1:05 giờ")
    }
}
