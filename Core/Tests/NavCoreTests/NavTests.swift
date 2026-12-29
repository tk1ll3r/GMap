import XCTest
@testable import NavCore

final class NavTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")))
    }
    private func route() throws -> Route { try Route.parse(fixture("route"))[0] }
    private func fix(_ c: Coord, course: Double? = nil, speed: Double = 10, accuracy: Double = 8) -> Fix {
        Fix(coord: c, accuracy: accuracy, speed: speed, course: course)
    }

    func testParsesLiveReply() throws {
        let routes = try Route.parse(fixture("route"))
        XCTAssertEqual(routes.count, 2)
        let r = routes[0]
        XCTAssertEqual(r.length, 6301, accuracy: 40)
        XCTAssertEqual(r.maneuvers[1].text, "Rẽ trái vào Lê Thánh Tôn")
        XCTAssertEqual(r.maneuvers.last?.turn, .arrive)
        XCTAssertEqual(r.secondsLeft(from: 0), r.seconds, accuracy: 1)
        XCTAssertEqual(r.secondsLeft(from: r.length), 0, accuracy: 1)
    }
    func testRejectsBadReplies() {
        XCTAssertThrowsError(try Route.parse(Data("{}".utf8)))
        XCTAssertThrowsError(try Route.parse(Data(#"{"error":"No path could be found for input"}"#.utf8))) {
            XCTAssertEqual($0 as? RouteError, .server("No path could be found for input"))
        }
        XCTAssertNil(Geo.decodePolyline6("_"))
    }
    func testRideAnnouncesEveryTurnOnceAndArrives() throws {
        let r = try route()
        var guide = Guide(r)
        var now: [String] = [], arrived = false, last = -1.0
        for m in stride(from: 0.0, through: r.length, by: 10) {
            let (c, i) = r.position(at: m)
            let (state, prompt) = guide.update(fix(c, course: Geo.bearing(r.points[i], r.points[i + 1])))
            if case .now(let t)? = prompt { now.append(t) }
            switch state {
            case .onRoute(let p):
                XCTAssertGreaterThanOrEqual(p.along, last)
                XCTAssertEqual(p.along, m, accuracy: 30)
                last = p.along
            case .arrived: arrived = true
            default: XCTFail("\(state) at \(m)")
            }
            if arrived { break }
        }
        XCTAssertTrue(arrived)
        XCTAssertGreaterThanOrEqual(now.count, r.maneuvers.count - 4)
        XCTAssertTrue(now[0].hasPrefix("Rẽ trái vào Lê Thánh Tôn"), now[0])
    }
    func testTrialRideGoesDownTheRouteAndArrives() throws {
        let r = try route(), t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var guide = Guide(r), trial = TrialRide(r), last = -1.0, seconds = 0.0
        while seconds < r.length / TrialRide.speed + 5 {
            switch guide.update(trial.fix(t0 + seconds)).0 {
            case .onRoute(let p):
                XCTAssertEqual(p.along, seconds * TrialRide.speed, accuracy: 30)
                XCTAssertGreaterThanOrEqual(p.along, last)
                last = p.along
            case .arrived:
                XCTAssertGreaterThan(last, r.length - 60)
                return
            case let state: XCTFail("\(state) after \(seconds) s")
            }
            XCTAssertFalse(guide.wrongWay)
            seconds += 1
        }
        XCTFail("never arrives")
    }
    func testTrialRideWaitsForAnAppThatHasSlept() throws {
        let r = try route(), t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var trial = TrialRide(r)
        let a = trial.fix(t0).coord, b = trial.fix(t0 + 600).coord
        XCTAssertLessThan(Geo.distance(a, b), 20)
    }
    func testOffRouteNeedsSeveralFixes() throws {
        let r = try route()
        var guide = Guide(r)
        _ = guide.update(fix(r.points[0]))
        let away = Coord(r.points[0].lat - 0.01, r.points[0].lon), t = Date()
        func at(_ s: Double, _ accuracy: Double = 8) -> GuideState {
            guide.update(Fix(coord: away, accuracy: accuracy, speed: 10, course: nil, time: t + s)).0
        }
        XCTAssertEqual([at(1), at(2)], [.drifting, .offRoute])
        XCTAssertEqual(at(3, 200), .weak)
    }
    func testSpeedSections() throws {
        let r = try route()
        let facts = try SpeedRules.facts(fixture("speed"), route: r, vehicle: .motorbike), s = facts.limits
        XCTAssertFalse(s.isEmpty)
        for (a, b) in zip(s, s.dropFirst()) { XCTAssertLessThanOrEqual(a.to, b.from + 1) }
        XCTAssertGreaterThan(facts.big, 0)
        XCTAssertLessThan(facts.big, 1)
        XCTAssertEqual(SpeedRules.fallback(vehicle: .car, urban: false, divided: true, expressway: false), 90)
        XCTAssertEqual(SpeedRules.fallback(vehicle: .motorbike, urban: true, divided: false, expressway: false), 50)
        XCTAssertNil(SpeedRules.fallback(vehicle: .car, urban: false, divided: true, expressway: true))
        let moped = try SpeedRules.facts(fixture("speed"), route: r, vehicle: .moped).limits
        XCTAssertTrue(moped.allSatisfy { $0.limit <= 40 })
    }
    func testCameraOnRouteOnceAndDirection() throws {
        let r = try route()
        let (spot, i) = r.position(at: 2000)
        let travel = Geo.bearing(r.points[i], r.points[i + 1])
        let store = PlaceStore([
            Place(id: "same", kind: .camera, coord: spot, name: "", heading: travel),
            Place(id: "opposite", kind: .camera, coord: r.position(at: 1000).0, name: "",
                  heading: Geo.normalize(Geo.bearing(r.position(at: 990).0, r.position(at: 1010).0) + 180)),
        ])
        var w = CameraWatch()
        w.setRoute(r, cameras: store)
        XCTAssertNil(w.ahead(along: 900, speed: 10))
        let first = try XCTUnwrap(w.ahead(along: 1855, speed: 10))
        XCTAssertEqual(first.0.camera.id, "same")
        XCTAssertTrue(first.announce)
        XCTAssertEqual(w.ahead(along: 1860, speed: 10)?.announce, false)
        XCTAssertNil(w.ahead(along: 2100, speed: 10))
    }
    func testTrafficSignsFromMapillary() throws {
        let json = """
        {"type":"FeatureCollection","features":[
          {"type":"Feature","geometry":{"type":"Point","coordinates":[106.698,10.7725]},"properties":{"id":1,"value":"regulatory--maximum-speed-limit-60--g1"}},
          {"type":"Feature","geometry":{"type":"Point","coordinates":[106.699,10.7726]},"properties":{"id":2,"value":"warning--curve-left--g1"}},
          {"type":"Feature","geometry":{"type":"Point","coordinates":[106.7,10.7727]},"properties":{"id":3,"value":"information--pedestrians-crossing--g1"}},
          {"type":"Feature","geometry":{"type":"Point","coordinates":[106.701,10.7728]},"properties":{"id":4,"value":"vendor--something--g1"}},
          {"type":"Feature","geometry":{"type":"Point","coordinates":[106.702,10.7729]},"properties":{"id":5,"value":"regulatory--no-entry--g1"}},
          {"type":"Feature","geometry":{"type":"Point","coordinates":[200,10.773]},"properties":{"id":6,"value":"regulatory--stop--g1"}}
        ]}
        """
        let store = try SignStore(json: Data(json.utf8))
        XCTAssertEqual(store.signs.map(\.icon), ["sign-limit-60", "sign-warning", "sign-information", "sign-other", "sign-regulatory"])
        XCTAssertEqual(store.signs[0].limit, 60)
        XCTAssertEqual(store.signs[0].coord, Coord(10.7725, 106.698))
        XCTAssertNil(store.signs[1].limit)
        XCTAssertThrowsError(try SignStore(json: Data("{}".utf8)))
    }
    func testNearestPlaces() {
        let here = Coord(10.77, 106.7)
        let store = PlaceStore([Place(id: "a", kind: .fuel, coord: Coord(10.78, 106.7), name: "A"),
                                Place(id: "b", kind: .fuel, coord: Coord(10.771, 106.7), name: "B"),
                                Place(id: "c", kind: .charging, coord: here, name: "C")])
        XCTAssertEqual(store.near(here, meters: 3000, kinds: [.fuel]).map(\.place.id), ["b", "a"])
        XCTAssertEqual(store.near(here, meters: 500, kinds: [.fuel]).map(\.place.id), ["b"])
    }
    func testLinksAndWords() {
        XCTAssertEqual(SharedLink.coordinate(in: "https://www.google.com/maps/place/X/@10.1,106.1,17z/data=!3m1!3d10.795!4d106.7219"), Coord(10.795, 106.7219))
        XCTAssertEqual(SharedLink.coordinate(in: "https://maps.google.com/?q=10.7725%2C106.698"), Coord(10.7725, 106.698))
        XCTAssertEqual(SharedLink.coordinate(in: "10.7725, 106.698"), Coord(10.7725, 106.698))
        XCTAssertNil(SharedLink.coordinate(in: "https://maps.app.goo.gl/abc"))
        XCTAssertEqual(SharedLink.coordinate(in: "10°46'37.0\"N 106°41'43.0\"E")?.lat ?? 0, 10.776944, accuracy: 1e-5)
        XCTAssertEqual(Say.short(1250), "1,3 km")
        XCTAssertEqual(Say.short(990), "950 m")
        XCTAssertEqual(Say.distance(2000), "2 ki lô mét")
        XCTAssertEqual(Say.duration(3900), "1 giờ 5 phút")
        // 22,4 and 20,6 minutes stand there as 22 and 21: the words between them have to fit.
        XCTAssertEqual(Say.duration(1344), "22 phút")
        XCTAssertEqual(Say.duration(1236), "21 phút")
        XCTAssertEqual(Say.gap(Say.minutes(1344) - Say.minutes(1236)), "+1 phút")
    }

    func testAPinPutRight() {
        let home = SavedPlace(name: "12 Lê Lợi", address: "Quận 1", coord: Coord(10.7731, 106.7005))
        let door = Geo.move(home.coord, bearing: 80, meters: 40)
        XCTAssertEqual(home.moved(to: door), SavedPlace(id: home.id, name: "12 Lê Lợi", address: "Quận 1", coord: door))
        XCTAssertNil(home.moved(to: Geo.move(home.coord, bearing: 80, meters: 400)), "another house")
        // An address that only says what stood under the pin is that of the neighbours.
        let found = SavedPlace(name: "7 Lam Sơn", address: "", coord: home.coord, isLookedUp: true)
        XCTAssertNil(found.moved(to: door))
        XCTAssertEqual(found.moved(to: Geo.move(home.coord, bearing: 80, meters: 8))?.name, "7 Lam Sơn")
    }
    func testPlacesSavedByOlderVersions() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Nhà","address":"","coord":{"lat":10.77,"lon":106.7}}"#
        XCTAssertEqual(try JSONDecoder().decode(SavedPlace.self, from: Data(old.utf8)).name, "Nhà")
    }
}
