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

    func testOneBuzzForEverythingAhead() {
        var look = BandLook(), buzz = AheadBuzz()
        let camera = Place(id: "c", kind: .camera, coord: Coord(10.77, 106.7), name: "", camera: .red)
        func see(_ sign: Double, _ far: Double) -> BandAlert? {
            buzz.update([Ahead(.sign(.noLeft), meters: sign, id: "s"), Ahead(.limit(50), meters: 210, id: "l"), Ahead(.camera(camera), meters: far, id: "c")], look: look)
        }
        XCTAssertNil(see(300, 700))
        XCTAssertNil(see(150, 550), "signs only for those who want it")
        XCTAssertEqual(see(90, 490), .camera(.red, "500 m"))
        XCTAssertNil(see(80, 480), "once")
        look.signs = true
        XCTAssertEqual(see(70, 470), .sign("Cấm rẽ trái", "70 m"))
        XCTAssertNil(see(60, 460))
        (look, buzz) = (BandLook(), AheadBuzz())
        look.cameras = false
        XCTAssertNil(see(90, 100))
        look.cameras = true
        XCTAssertNil(see(90, 30), "too late")
    }
    func testTooFastTowardsACamera() {
        var look = BandLook(), buzz = AheadBuzz()
        func see(_ far: Double, _ kph: Int, _ detail: String = "", limit: Int? = 50) -> BandAlert? {
            let camera = Place(id: "c" + detail, kind: .camera, coord: Coord(10.77, 106.7), name: "", detail: detail, camera: .ai)
            return buzz.update([Ahead(.sign(.noLeft), meters: 30, id: "s"), Ahead(.camera(camera), meters: far, id: camera.id)], look: look, kph: kph, limit: limit)
        }
        XCTAssertEqual(see(480, 60), .camera(.ai, "500 m"), "there is time yet")
        XCTAssertNil(see(300, 60))
        XCTAssertNil(see(190, 53), "within the rider's own margin")
        XCTAssertEqual(see(150, 60), .slowDown(50, "150 m"))
        XCTAssertNil(see(120, 70), "once")
        // What the camera watches over counts more than the street's limit, and nobody is told twice at the same moment.
        XCTAssertEqual(see(180, 50, "40"), .slowDown(40, "200 m"))
        XCTAssertNil(see(170, 38, "40"))
        // Nobody knows what is allowed.
        XCTAssertEqual(see(180, 90, " ", limit: nil), .camera(.ai, "200 m"))
        XCTAssertNil(see(150, 90, " ", limit: nil))
        look.speeding = false
        buzz = AheadBuzz()
        XCTAssertEqual(see(150, 90), .camera(.ai, "150 m"), "who wants no word about the speed gets none")
        let f = BandAlert.slowDown(50, "150 m").fields(BandLook(), on: .hud)
        XCTAssertEqual([f["title"], f["text"], f["times"], f["calm"]], ["Giảm tốc", "Camera còn 150 m, tối đa 50", 3, nil], "red, on every face")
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
            for side in [BandLook.Face.map, .text] {
                XCTAssertEqual(face.words(BandLook(), on: side).signs, [.init(Ahead.What.camera(Place(id: "", kind: .camera, coord: Coord(0, 0), name: "", camera: kind)).picture!, "350 m")])
                XCTAssertEqual(face.words(BandLook(), on: side).camera, "")
            }
            XCTAssertEqual(face.words(BandLook(), on: .hud).signs, [], "there the signs ahead have their own list")
            // Pages up to version 5 have no pictures.
            XCTAssertEqual(face.words(BandLook(), on: .map, pictures: false).camera, words)
            // The narrowest pill is 142 wide and 25 high.
            (face.camera) = 950
            XCTAssertLessThan(Letters.width(face.words(BandLook(), on: .map, pictures: false).camera) * 26 * 0.62, 130, words)
            face.cameraLimit = 60
            XCTAssertEqual(face.words(BandLook(), on: .map, pictures: false).camera, "950 m", "the sign says enough")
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
    /// The last street before a house: its numbers stand where its name was, all of them at once.
    func testHouseNumbersBesideTheRoad() throws {
        let route = try route()
        var guide = Guide(route)
        guard case .onRoute(let p) = guide.update(Fix(coord: route.position(at: 200).0, accuracy: 5, speed: 8, course: nil, time: Date())).0 else {
            return XCTFail("not on the route")
        }
        var face = BandFace()
        face.progress = p
        face.kph = 29
        let before = [BandLook.Face.map, .text].map { BandLayout(face.words(BandLook(), on: $0), on: $0) }
        for words in ["331 · hẻm 391 trái", "1345 · hẻm 1391B phải", "9 · tới số 24", "Hẻm 391 bên trái"] {
            (face.beside, face.door) = (words, "Hẻm 391/31 · số 9")
            for (side, old) in zip([BandLook.Face.map, .text], before) {
                let w = face.words(BandLook(), on: side), layout = BandLayout(w, on: side), box = try XCTUnwrap(layout.boxes[.street])
                XCTAssertEqual(w.street, words)
                XCTAssertFalse(layout.runs, words)
                XCTAssertFalse(layout.isDouble, words)
                XCTAssertGreaterThanOrEqual(box.font, 15, words)
                XCTAssertLessThanOrEqual(Letters.width(words) * box.font, box.width, words)
                XCTAssertEqual(layout.boxes[.panel], old.boxes[.panel], "the map must not jump")
                XCTAssertEqual(layout.window, old.window)
            }
        }
        // In the alley: the name of the next street while there is one, else what is written over the door.
        face.beside = nil
        XCTAssertEqual(face.words(BandLook(), on: .map).street, p.next.street.isEmpty ? "Hẻm 391/31 · số 9" : p.next.street)
        // A warning goes before all that.
        (face.beside, face.problem) = ("331 · hẻm 391 trái", "GPS yếu")
        XCTAssertEqual(face.words(BandLook(), on: .map).street, "GPS yếu")
        XCTAssertFalse(face.words(BandLook(), on: .map).isStill)
        // Whoever wants no line there gets none.
        var bare = BandLook()
        bare.onMap = [.speed]
        XCTAssertEqual(face.words(bare, on: .map).street, "GPS yếu")
        face.problem = nil
        XCTAssertEqual(face.words(bare, on: .map).street, "")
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

    // MARK: Without a route: the signs ahead

    private func hud() -> BandFace {
        var face = BandFace()
        (face.kph, face.limit, face.road) = (52, 60, "Nguyễn Huệ")
        face.ahead = BandFace.sampleAhead
        return face
    }
    func testTheSignsAhead() throws {
        var look = BandLook(), face = hud()
        let w = face.words(look, on: .hud)
        XCTAssertEqual(w.signs, [.init("noLeft", "150 m"), .init("camera", "400 m"), .init("noUTurn", "650 m")])
        XCTAssertEqual([w.street, w.turn, w.camera], ["Nguyễn Huệ", "", ""])
        XCTAssertEqual([w.kph, w.limit], [52, 60])
        XCTAssertFalse(w.isNote)
        // Only what the rider wants to be told, and no more rows than chosen.
        look.show(.camera, on: .hud, false)
        XCTAssertEqual(look.topics, [.limit, .turn, .hazard])
        XCTAssertEqual(face.words(look, on: .hud).signs.map(\.picture), ["noLeft", "noUTurn", "rail"], "the next one moves up")
        look.show(.bans, on: .hud, false)
        XCTAssertEqual(face.words(look, on: .hud).signs.map(\.picture), ["rail", "limit40"])
        look.show(.bans, on: .hud, true)
        look.hudRows = 1
        XCTAssertEqual(face.words(look, on: .hud).signs.count, 1)
        look.show(.camera, on: .hud, true)
        XCTAssertEqual(look.onMap, BandLook().onMap, "the other faces keep their own choices")
        // Pages up to version 5 have no pictures of signs.
        let old = face.words(look, on: .hud, pictures: false)
        XCTAssertEqual(old.signs, [])
        XCTAssertEqual(old.camera, "Cấm rẽ trái 150 m")
        // Warnings, and a street without a name.
        face.road = nil
        face.note = .gps(nil)
        XCTAssertTrue(face.words(look, on: .hud).isNote)
        face.road = ""
        XCTAssertEqual(face.words(look, on: .hud).street, "")
        face.problem = "Mất tín hiệu GPS"
        XCTAssertEqual(face.words(look, on: .hud).street, "Mất tín hiệu GPS")
        look.show(.street, on: .hud, false)
        XCTAssertEqual(face.words(look, on: .hud).street, "Mất tín hiệu GPS", "a warning needs no permission")
    }
    func testTheHudForThePage() throws {
        var look = BandLook()
        let f = hud().fields(look, on: .hud)
        XCTAssertEqual([f["hud"], f["p1"], f["d1"], f["p3"], f["turn"]], [1, "noLeft", "150 m", "noUTurn", ""])
        guard case .table(let box) = f["box"] else { return XCTFail() }
        XCTAssertEqual(Set(box.keys), ["clock", "ring", "limit", "speed", "unit", "p1", "p2", "p3", "d1", "d2", "d3", "street", "flash"])
        guard case .list(let sign) = box["p1"] else { return XCTFail() }
        XCTAssertEqual(Array(sign[2...3]), [60, 60], "as large as it was drawn")
        XCTAssertNil(hud().fields(look, on: .text)["hud"])
        // Every picture that may be named.
        XCTAssertEqual(Ahead.What.pictures.count, 32)
        XCTAssertNil(Ahead.What.limit(37).picture)
        // For a sign a buzz is enough: it is on the glass already. A camera fades in and out where it stands, and feels like nothing else.
        XCTAssertEqual(BandAlert.sign("Cấm rẽ trái", "200 m").fields(look, on: .hud), ["buzz": "short", "times": 1])
        for face in BandLook.Face.allCases {
            let words: [String: WireValue] = ["title": "Camera đèn đỏ", "text": "Còn 200 m", "buzz": "short", "times": 2, "calm": 1], camera = BandAlert.camera(.red, "200 m")
            XCTAssertEqual(camera.fields(BandLook(), on: face), ["buzz": "short", "times": 2, "pop": 1])
            XCTAssertEqual(camera.fields(BandLook(), on: face, pops: false), words, "older pages")
            var without = BandLook()
            without.show(.camera, on: face, false)
            XCTAssertEqual(camera.fields(without, on: face), words, "where there is no picture")
        }
        // Both ways to lay it out keep their own places.
        look.tune(.ahead, on: .hud, to: .init(x: 5))
        XCTAssertTrue(look.isTuned(.hud))
        look.hudStyle = .speed
        XCTAssertFalse(look.isTuned(.hud))
        let big = BandLayout(hud().words(look, on: .hud), look, on: .hud), usual = BandLayout(hud().words(BandLook(), on: .hud), on: .hud)
        XCTAssertGreaterThan(try XCTUnwrap(big.boxes[.speed]).font, try XCTUnwrap(usual.boxes[.speed]).font * 1.4)
        XCTAssertLessThan(try XCTUnwrap(big.boxes[.speed]).y, try XCTUnwrap(big.boxes[.ring]).y)
    }
    func testSignsStayWhereTheyAre() throws {
        // Whether one is known or three: the first row is always in the same place, also when the rider has moved and enlarged them.
        for tune in [BandLook.Tune(), .init(x: 4, y: 12, size: 90), .init(y: -8, size: 110)] {
            for wrist in BandLook.Wrist.allCases {
                var look = BandLook(), one = hud()
                look.wrist = wrist
                look.tune(.ahead, on: .hud, to: tune)
                let all = BandLayout(hud().words(look, on: .hud), look, on: .hud)
                one.ahead = [one.ahead[0]]
                let single = BandLayout(one.words(look, on: .hud), look, on: .hud)
                XCTAssertEqual(single.boxes[.p1], all.boxes[.p1])
                XCTAssertNil(single.boxes[.p2])
                one.ahead = []
                XCTAssertEqual(BandLayout(one.words(look, on: .hud), look, on: .hud).boxes[.ring], all.boxes[.ring])
            }
        }
    }
    func testHudChoicesAreKept() throws {
        var look = BandLook()
        look.show(.hazards, on: .hud, false)
        (look.hudStyle, look.hudRows) = (.speed, 2)
        look.tune(.speed, on: .hud, to: .init(size: 120))
        XCTAssertEqual(try JSONDecoder().decode(BandLook.self, from: JSONEncoder().encode(look)), look)
        // Written before there was such a face.
        XCTAssertEqual(try JSONDecoder().decode(BandLook.self, from: Data(#"{"map":false}"#.utf8)).onHud, Set(BandLook.Face.hud.items))
    }
}
