import BandLink
import NavCore
import XCTest
@testable import BandMap

final class FaceTests: XCTestCase {
    func testTheMapOnlyNearTurns() {
        var look = BandLook(), watch = FaceWatch()
        func see(_ meters: Double?) -> [Bool] { watch.update(toNext: meters); return [watch.wantsMap(look), watch.wantsPictures(look)] }
        XCTAssertEqual(see(5000), [true, true], "always, unless the rider wants it otherwise")
        look.nearTurns = true
        XCTAssertEqual(see(5000), [false, false])
        XCTAssertEqual(see(900), [false, false], "between the two limits it stays as it is")
        XCTAssertEqual(see(690), [false, true])
        XCTAssertEqual(see(499), [true, true])
        XCTAssertEqual(see(40), [true, true])
        XCTAssertEqual(see(800), [true, true])
        XCTAssertEqual(see(1200), [false, false])
        XCTAssertEqual(see(nil), [true, true], "off the route")
        look.map = false
        XCTAssertEqual(see(100), [false, false])
    }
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
        let f = face.fields(on: .text, now: Date(timeIntervalSince1970: 0), calendar: utc)
        XCTAssertEqual(f["turn"], .text(p.next.turn.rawValue))
        XCTAssertEqual(f["dist"], .text(Say.short(p.toNext)))
        XCTAssertEqual(f["kph"], 29)
        XCTAssertEqual(f["limit"], 50)
        XCTAssertEqual(f["warn"], 0)
        XCTAssertEqual(f["clock"], "00:00")
        XCTAssertEqual(f["trip"], .text("\(Say.short(p.left)) · \(BandFace.clock(Date(timeIntervalSince1970: p.secondsLeft), utc))"))
        XCTAssertEqual(f["street"], .text(p.next.street.isEmpty ? p.next.turn.label : p.next.street))
        // Standing still changes nothing, so nothing is sent.
        var wire = RideWire()
        XCTAssertNotNil(wire.update(f))
        XCTAssertNil(wire.update(face.fields(on: .text, now: Date(timeIntervalSince1970: 1), calendar: utc)))
        // A step further on: a few words, not the places of everything.
        face.kph = 31
        let news = try XCTUnwrap(wire.update(face.fields(on: .text, now: Date(timeIntervalSince1970: 1), calendar: utc)))
        XCTAssertLessThan(news.count, 80, String(decoding: news, as: UTF8.self))
        let map = try XCTUnwrap(wire.update(face.fields(on: .map, now: Date(timeIntervalSince1970: 1), calendar: utc)))
        XCTAssertLessThan(map.count, 900, "the change to the other face")
    }
    func testKindOfCamera() {
        var face = BandFace()
        for (kind, words, title) in [(CameraKind.red, "Đèn đỏ 350 m", "Camera đèn đỏ"), (.ai, "Cam AI 350 m", "Camera AI"), (.speed, "Camera 350 m", "Camera tốc độ"), (.other, "Camera 350 m", "Camera")] {
            (face.camera, face.cameraKind, face.cameraLimit) = (350, kind, nil)
            XCTAssertEqual(face.words(BandLook(), on: .map).camera, words)
            // The narrowest pill is 142 wide and 25 high.
            (face.camera) = 950
            XCTAssertLessThan(Letters.width(face.words(BandLook(), on: .map).camera) * 26 * 0.62, 130, words)
            face.cameraLimit = 60
            XCTAssertEqual(face.words(BandLook(), on: .map).camera, "950 m", "the sign says enough")
            XCTAssertEqual(BandAlert.camera(kind, "350 m").title, title)
            XCTAssertLessThan(Letters.width(title) * 25, 178, "one line on the card: \(title)")
        }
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
        look.onText = []
        let bare = face.fields(look, on: .text, calendar: utc)
        XCTAssertEqual(bare["kph"], -1)
        XCTAssertEqual(bare["limit"], 0)
        for key in ["cam", "street", "act", "trip", "then", "clock"] { XCTAssertEqual(bare[key], "", key) }
        XCTAssertEqual(bare["fill"], .list([]))
        XCTAssertNotEqual(bare["dist"], "")
        // The other face keeps its own choice.
        XCTAssertEqual(face.fields(look, on: .map, calendar: utc)["limit"], 50)
        look.onText = [.action]
        XCTAssertNotEqual(face.words(look, on: .text).street, "", "without a street name the page says what the arrow means")
        look.onText = Set(BandLook.Item.allCases)
        // Three things about the trip: two at a time.
        let trips = [0.0, 5, 10].map { face.words(look, on: .text, now: Date(timeIntervalSince1970: $0), calendar: utc).trip }
        XCTAssertEqual(trips[0], "\(Say.short(p.left)) · \(Say.brief(p.secondsLeft))")
        XCTAssertEqual(trips[1], "\(Say.brief(p.secondsLeft)) · \(BandFace.clock(Date(timeIntervalSince1970: 5 + p.secondsLeft), utc))")
        XCTAssertEqual(trips[2], trips[0])
        XCTAssertEqual(face.words(look, on: .text).then, p.then?.turn.rawValue ?? "")
    }
    func testRidingWithoutARoute() {
        var face = BandFace()
        face.road = "Lê Lợi"
        face.kph = 31
        for side in BandLook.Face.allCases {
            XCTAssertEqual(face.fields(on: side)["street"], "Lê Lợi")
            XCTAssertEqual(face.fields(on: side)["turn"], "")
        }
        face.road = ""
        XCTAssertEqual(face.words(BandLook(), on: .map).street, "Đang đi")
    }
    func testTheSpeedMayFollowTheSpeedometer() {
        var look = BandLook(), face = BandFace()
        look.trim = 3
        XCTAssertEqual([0, 2, 3, 50].map(look.shown), [0, 0, 6, 53])
        look.trim = -5
        XCTAssertEqual([4, 50].map(look.shown), [0, 45])
        face.kph = 50
        XCTAssertEqual(face.words(look, on: .map).kph, 45)
    }
    func testOptionsSurviveNewVersions() throws {
        var look = BandLook()
        look.onText = [.clock, .steps]
        look.onMap = []
        look.wrist = .left
        look.tune(.speed, on: .map, to: BandLook.Tune(x: 12, y: -40, size: 130))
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
        // Up to 1.0.4 there was one list for both faces. Who had not touched it gets the new ones.
        let old = try JSONDecoder().decode(BandLook.self, from: Data(#"{"shown":["speed","clock"]}"#.utf8))
        XCTAssertEqual([old.onText, old.onMap], [[.speed, .clock], [.speed, .clock]])
        let untouched = try JSONDecoder().decode(BandLook.self, from: Data(#"{"shown":["bar","far","eta","camera","limit","speed","street"]}"#.utf8))
        XCTAssertEqual(untouched, BandLook())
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
        for side in BandLook.Face.allCases {
            XCTAssertEqual(face.fields(on: side)["street"], "Mất tín hiệu GPS")
            XCTAssertEqual(face.fields(on: side)["warn"], 1)
        }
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
