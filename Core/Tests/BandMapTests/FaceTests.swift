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
        XCTAssertEqual(f["foot"], .text("\(BandFace.clock(Date(timeIntervalSince1970: p.secondsLeft), utc)) · \(Say.short(p.left))"))
        XCTAssertEqual(f["act"], .text(p.next.street.isEmpty ? p.next.turn.label : ""))
        // Standing still changes nothing, so nothing is sent.
        var wire = RideWire()
        XCTAssertNotNil(wire.update(f))
        XCTAssertNil(wire.update(face.fields(now: Date(timeIntervalSince1970: 1), calendar: utc)))
    }
    func testTheRiderChoosesWhatIsShown() throws {
        let route = try route()
        var guide = Guide(route)
        guard case .onRoute(let p) = guide.update(Fix(coord: route.position(at: 200).0, accuracy: 5, speed: 8, course: nil, time: Date())).0 else {
            return XCTFail("not on the route")
        }
        var face = BandFace()
        face.progress = p
        face.camera = 300
        face.limit = 50
        var look = BandLook()
        look.shown = []
        let bare = face.fields(look, calendar: utc)
        XCTAssertEqual(bare["kph"], -1)
        XCTAssertEqual(bare["limit"], 0)
        XCTAssertEqual(bare["cam"], "")
        XCTAssertEqual(bare["street"], "")
        XCTAssertEqual(bare["foot"], "")
        XCTAssertEqual(bare["done"], -1)
        XCTAssertEqual(bare["then"], "")
        XCTAssertNotEqual(bare["act"], "", "without a street name the page says what the arrow means")
        XCTAssertNotEqual(bare["dist"], "")
        look.shown = Set(BandLook.Item.allCases)
        // Four things at the foot of the page: two at a time.
        let feet = [0.0, 5, 10].map { face.fields(look, now: Date(timeIntervalSince1970: $0), calendar: utc)["foot"] }
        XCTAssertNotEqual(feet[0], feet[1])
        XCTAssertEqual(feet[0], .text("00:00 · đến \(BandFace.clock(Date(timeIntervalSince1970: p.secondsLeft), utc))"))
        XCTAssertEqual(feet[1], .text("\(Say.brief(p.secondsLeft)) · \(Say.short(p.left))"))
        XCTAssertEqual(face.fields(look)["then"], .text(p.then?.turn.rawValue ?? ""))
    }
    func testRidingWithoutARoute() {
        var face = BandFace()
        face.road = "Lê Lợi"
        face.kph = 31
        XCTAssertEqual(face.fields()["street"], "Lê Lợi")
        XCTAssertNil(face.fields()["turn"])
    }
    func testOptionsSurviveNewVersions() throws {
        var look = BandLook()
        look.shown = [.clock, .steps]
        look.sharpness = .economy
        look.brightness = 60
        look.saving = .dim
        XCTAssertEqual(try JSONDecoder().decode(BandLook.self, from: JSONEncoder().encode(look)), look)
        let odd = #"{"zoom":"close","mark":"rocket","before":300,"margin":"viel"}"#
        let read = try JSONDecoder().decode(BandLook.self, from: Data(odd.utf8))
        XCTAssertEqual(read.zoom, .close)
        XCTAssertEqual(read.before, 300)
        XCTAssertEqual(read.mark, .arrow)
        XCTAssertEqual(read.margin, 3)
        XCTAssertEqual(read.brightness, nil)
    }

    private func progress(_ route: Route, _ meters: Double) -> RideProgress? {
        var guide = Guide(route)
        guard case .onRoute(let p) = guide.update(Fix(coord: route.position(at: meters).0, accuracy: 5, speed: 8, course: nil, time: Date())).0 else { return nil }
        return p
    }
    func testBuzzesOnceBeforeAndOnceAtEachTurn() throws {
        let route = try route()
        var buzz = TurnBuzz(), felt: [Double: [TurnBuzz.Moment]] = [:]
        for meters in stride(from: 0, to: route.length - 30, by: 9) {
            guard let p = progress(route, meters), let moment = buzz.update(p, look: BandLook()) else { continue }
            XCTAssertLessThanOrEqual(p.toNext, moment == .before ? 200 : 50)
            felt[p.next.at, default: []].append(moment)
        }
        XCTAssertGreaterThan(felt.count, 5)
        for moments in felt.values { XCTAssertTrue(moments == [.before, .at] || moments == [.at], "\(moments)") }
        XCTAssertTrue(felt.values.contains([.before, .at]))
        var off = BandLook()
        off.buzz = false
        XCTAssertNil(buzz.update(try XCTUnwrap(progress(route, 500)), look: off))
    }
    func testDarkBetweenTurnsOnlyWhenWanted() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var light = BandLight(), look = BandLook()
        XCTAssertTrue(light.isBright(look, toNext: 900, problem: false, now: now))
        look.saving = .dim
        XCTAssertFalse(light.isBright(look, toNext: 900, problem: false, now: now))
        XCTAssertTrue(light.isBright(look, toNext: 199, problem: false, now: now))
        // Wavering GPS does not make it flicker.
        XCTAssertTrue(light.isBright(look, toNext: 215, problem: false, now: now))
        XCTAssertFalse(light.isBright(look, toNext: 260, problem: false, now: now))
        XCTAssertFalse(light.isBright(look, toNext: 215, problem: false, now: now))
        XCTAssertTrue(light.isBright(look, toNext: 900, problem: true, now: now))
        light.alerted(now)
        XCTAssertTrue(light.isBright(look, toNext: 900, problem: false, now: now + 5))
        XCTAssertFalse(light.isBright(look, toNext: 900, problem: false, now: now + 11))
        XCTAssertTrue(light.isBright(look, toNext: nil, problem: false, now: now + 11))
    }
    func testWithoutAPosition() {
        var face = BandFace()
        face.problem = "Mất tín hiệu GPS"
        XCTAssertEqual(face.fields()["note"], "Mất tín hiệu GPS")
        XCTAssertNil(face.fields()["turn"])
    }
    func testBuzzes() {
        var look = BandLook()
        look.leftPulses = 1
        look.beforePulses = 3
        XCTAssertEqual(BandAlert.turnNow(.left, "").fields(look)["times"], 1)
        XCTAssertEqual(BandAlert.turnNow(.right, "").fields(look)["times"], 2)
        XCTAssertEqual(BandAlert.turnNow(.right, "").fields()["buzz"], "long")
        XCTAssertNil(BandAlert.turnNow(.right, "").fields()["text"])
        XCTAssertEqual(BandAlert.turnAhead("").fields(look)["buzz"], "short")
        XCTAssertEqual(BandAlert.turnAhead("").fields(look)["times"], 3)
        XCTAssertEqual(BandAlert.trial(.at, left: true).fields(look)["times"], 1)
        XCTAssertEqual(BandAlert.trial(.at, left: true).fields(look)["text"], "Rẽ trái")
        XCTAssertEqual(BandAlert.speeding(50).fields()["text"], "Giới hạn 50 km/h")
    }
    func testBriefTime() {
        XCTAssertEqual(Say.brief(20), "1 phút")
        XCTAssertEqual(Say.brief(59 * 60), "59 phút")
        XCTAssertEqual(Say.brief(65 * 60), "1:05 giờ")
    }
}
