import XCTest
@testable import NavCore

/// Which roads a vehicle is sent over, and what happens when the rider goes their own way.
final class RerouteTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func data(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")))
    }
    private func fix(_ c: Coord, at t: Double, course: Double? = nil, speed: Double? = 10, accuracy: Double = 8) -> Fix {
        Fix(coord: c, accuracy: accuracy, speed: speed, course: course, time: start + t)
    }

    // MARK: Asking

    private func weights(_ vehicle: Vehicle, _ options: RouteOptions = RouteOptions()) throws -> (name: String, weights: [String: Double]) {
        let body = try Route.request([Coord(10, 106), Coord(11, 106)], heading: nil, vehicle: vehicle, options: options, alternates: 2)
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any]), name = try XCTUnwrap(all["costing"] as? String)
        return (name, try XCTUnwrap((all["costing_options"] as? [String: [String: Double]])?[name]))
    }
    /// Main roads are closed to engines up to 50 cc, not to motorbikes: whoever asks as a scooter is sent a long way round.
    func testMotorbikesDoNotAskAsScooters() throws {
        let bike = try weights(.motorbike), moped = try weights(.moped), car = try weights(.car)
        XCTAssertEqual([bike.name, moped.name, car.name], ["motorcycle", "motor_scooter", "auto"])
        XCTAssertEqual(bike.weights["top_speed"], 70)
        XCTAssertEqual(moped.weights["top_speed"], 40)
        XCTAssertNil(bike.weights["use_tolls"], "motorbikes pay none")
        XCTAssertEqual(car.weights, [:])
    }
    func testChoicesOfTheRider() throws {
        var o = RouteOptions(style: .small, ferries: .never)
        o.avoidTolls = true
        for vehicle in Vehicle.allCases { XCTAssertEqual(try weights(vehicle, o).weights["use_ferry"], 0) }
        XCTAssertEqual(try weights(.moped, o).weights["use_primary"], 0.1)
        XCTAssertEqual(try weights(.car, o).weights, ["use_ferry": 0, "use_tolls": 0, "use_highways": 0.4, "use_distance": 0.9])
        o.avoidHighways = true
        XCTAssertEqual(try weights(.car, o).weights["use_highways"], 0, "asked for by name")
        // A ferry is never liked better than a road.
        for vehicle in Vehicle.allCases {
            XCTAssertLessThanOrEqual(try weights(vehicle).weights["use_ferry"] ?? 0.5, 0.5)
            XCTAssertEqual(try weights(vehicle, RouteOptions(ferries: .fair)).weights["use_ferry"], 0.5)
        }
    }
    /// Their times can only be compared when all of them ride equally fast.
    func testTheStylesDifferInRoadsNotInSpeed() throws {
        for vehicle in Vehicle.allCases {
            let all = try RoadStyle.allCases.map { try weights(vehicle, RouteOptions(style: $0)) }
            XCTAssertEqual(Set(all.map(\.name)).count, 1)
            XCTAssertEqual(Set(all.map { $0.weights["top_speed"] }).count, 1)
            XCTAssertEqual(Set(all.map(\.weights)).count, 3)
            let distance = all.map { $0.weights["use_distance"] ?? 0 }
            XCTAssertLessThanOrEqual(distance[1], distance[0])
            XCTAssertGreaterThan(distance[2], distance[0])
        }
        XCTAssertEqual(try weights(.motorbike, RouteOptions(style: .small)).name, "motorcycle", "scooters are led over roads closed to motorbikes")
    }
    func testClosedRoads() throws {
        func body(_ closed: [Coord]) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Route.request([Coord(10, 106), Coord(11, 106)], heading: 90, vehicle: .motorbike,
                                                                          options: RouteOptions(), alternates: 2, closed: closed)) as? [String: Any])
        }
        XCTAssertNil(try body([])["exclude_locations"])
        XCTAssertEqual(try body([Coord(10.5, 106)])["exclude_locations"] as? [[String: Double]], [["lat": 10.5, "lon": 106]])
    }

    // MARK: Expressways

    func testExpresswaysAreClosedToMotorbikesUnlessMarked() throws {
        let known = Expressways.bundled
        XCTAssertGreaterThan(known.open.count, 30)
        // Over the Thanh Trì bridge there is a lane for motorbikes; ring road 3 near Mai Dịch is an expressway.
        let open = try Route.parse(data("open-expressway"))[0], closed = try Route.parse(data("closed-expressway"))[0]
        XCTAssertTrue(open.hasHighway && closed.hasHighway)
        XCTAssertTrue(known.allows(open))
        XCTAssertFalse(known.allows(closed))
        XCTAssertFalse(Expressways().allows(closed), "nothing known")
        for route in try Route.parse(data("route")) { XCTAssertTrue(Expressways().allows(route), "no expressway in it") }
    }

    // MARK: Leaving

    func testNewRouteRequestsAreSpacedOut() {
        var clock = RerouteClock()
        func ask(_ t: Double) -> Bool { clock.mayAsk(start + t) }
        XCTAssertTrue(ask(0))
        XCTAssertFalse(ask(3.9)); XCTAssertTrue(ask(4))
        XCTAssertFalse(ask(11.9)); XCTAssertTrue(ask(12))
        XCTAssertFalse(ask(26.9)); XCTAssertTrue(ask(27))
        XCTAssertFalse(ask(41.9)); XCTAssertTrue(ask(42), "a rider without a way must not wait longer")
        XCTAssertFalse(ask(56.9)); XCTAssertTrue(ask(57))
        clock.onRoute()
        XCTAssertFalse(ask(60)); XCTAssertTrue(ask(61))
    }
    /// Rides on where the route turns. Returns how far behind the junction the app has understood, and the guide.
    private func rideOn(_ r: Route, past turn: Maneuver, speed: Double, accuracy: Double = 8) -> (metres: Double?, guide: Guide) {
        var guide = Guide(r), t = 0.0
        for m in stride(from: max(turn.at - 80, 0), to: turn.at, by: speed) {
            let (c, i) = r.position(at: m)
            _ = guide.update(fix(c, at: t, course: Geo.bearing(r.points[i], r.points[i + 1]), speed: speed, accuracy: accuracy))
            t += 1
        }
        let way = Geo.bearing(r.points[turn.pointIndex - 1], r.points[turn.pointIndex])
        for far in stride(from: speed / 2, to: 300, by: speed) {
            let state = guide.update(fix(Geo.move(r.points[turn.pointIndex], bearing: way, meters: far), at: t, course: way, speed: speed, accuracy: accuracy)).0
            if state == .offRoute { return (far, guide) }
            t += 1
        }
        return (nil, guide)
    }
    /// The turns of about 90 degrees: straight on is none of the route's roads there.
    private func corners(_ r: Route) -> [Maneuver] {
        r.maneuvers.dropFirst().filter {
            let i = $0.pointIndex
            guard i > 0, i < r.points.count - 1, $0.at > 60, r.length - $0.at > 150 else { return false }
            let gap = Geo.headingGap(Geo.bearing(r.points[i - 1], r.points[i]), Geo.bearing(r.points[i], r.points[i + 1]))
            return gap > 70 && gap < 110
        }
    }
    func testRidingPastATurnIsNoticedWithinFiftyMetres() throws {
        let r = try Route.parse(data("route"))[0], turns = corners(r)
        XCTAssertGreaterThan(turns.count, 2)
        for turn in turns {
            let (metres, guide) = rideOn(r, past: turn, speed: 9)
            XCTAssertLessThanOrEqual(try XCTUnwrap(metres, turn.text), 50, turn.text)
            // It knows where that was, and which road they did not take.
            let left = guide.leaving(times: 2)
            XCTAssertLessThan(Geo.distance(left.place, r.points[turn.pointIndex]), 20)
            XCTAssertEqual(Geo.distance(left.place, left.refused), 20, accuracy: 6)
            XCTAssertEqual(left.times, 2)
        }
    }
    func testTurningWithThePositionBehindIsNotLeaving() throws {
        for route in try Route.parse(data("route")) + Route.parse(data("stops")) {
            var guide = Guide(route), t = 0.0
            for m in stride(from: 0.0, to: route.length - 40, by: 7) {
                // The place is 12 m to the side, and course and place are those of a second ago.
                let (c, i) = route.position(at: max(m - 7, 0)), way = Geo.bearing(route.points[i], route.points[i + 1])
                let state = guide.update(fix(Geo.move(c, bearing: way + 90, meters: 12), at: t, course: way, speed: 7, accuracy: 15)).0
                if case .onRoute = state { t += 1; continue }
                XCTFail("\(state) at \(m)")
                t += 1
            }
        }
    }
    func testTheWayToTheStartIsNotLeaving() throws {
        let r = try Route.parse(data("route"))[0], way = Geo.bearing(r.points[0], r.points[1])
        // From a yard 90 m beside the first street to the street.
        var guide = Guide(r), t = 0.0
        for far in stride(from: 90.0, to: 0, by: -4) {
            XCTAssertNotEqual(guide.update(fix(Geo.move(r.points[0], bearing: way + 180, meters: far), at: t, course: way, speed: 4)).0, .offRoute, "\(far)")
            t += 1
        }
        XCTAssertTrue(guide.isJoined)
        // Away from it instead: that is another matter.
        guide = Guide(r)
        var state = GuideState.weak
        for far in stride(from: 90.0, to: 220, by: 9) {
            state = guide.update(fix(Geo.move(r.points[0], bearing: way + 180, meters: far), at: t, course: way + 180, speed: 9)).0
            t += 1
        }
        XCTAssertEqual(state, .offRoute)
        XCTAssertFalse(guide.isJoined)
    }
    /// Looked up at home with a vague GPS, or before the walk to the parking place.
    func testARouteFromAnotherPlaceIsReplacedAtOnce() throws {
        let r = try Route.parse(data("route"))[0], way = Geo.bearing(r.points[0], r.points[1])
        func states(asked: Double, places: [Double], speed: Double) -> [GuideState] {
            var guide = Guide(r, from: Geo.move(r.points[0], bearing: way + 180, meters: asked))
            return places.enumerated().map { i, far in
                guide.update(fix(Geo.move(r.points[0], bearing: way + 180, meters: far), at: Double(i), course: speed > 1 ? way : nil, speed: speed)).0
            }
        }
        XCTAssertEqual(states(asked: 15, places: [340, 341, 339, 340], speed: 0).firstIndex(of: .offRoute), 1, "standing still, elsewhere")
        XCTAssertFalse(states(asked: 150, places: Array(repeating: 151, count: 60), speed: 0).contains(.offRoute), "deep in an alley from the first")
        XCTAssertEqual(states(asked: 15, places: Array(repeating: 85, count: 9), speed: 0).firstIndex(of: .offRoute), 1, "behind the house, where another street may be nearer")
        XCTAssertFalse(states(asked: 15, places: Array(repeating: 50, count: 60), speed: 0).contains(.offRoute), "in front of it")
        XCTAssertFalse(states(asked: 15, places: Array(stride(from: 200, to: 0, by: -8)), speed: 8).contains(.offRoute), "on the way to the start")
    }
    func testVagueFixesFarAwayCount() {
        var w = OffRouteWatch()
        let c = Coord(10.77, 106.7)
        XCTAssertEqual(w.judge(fix(c, at: 0, accuracy: 50), distance: 140), .waiting)
        XCTAssertEqual(w.judge(fix(c, at: 1, accuracy: 50), distance: 140), .waiting, "could be the GPS")
        XCTAssertEqual(w.judge(fix(c, at: 2, accuracy: 50), distance: 160), .waiting)
        XCTAssertEqual(w.judge(fix(c, at: 3, accuracy: 50), distance: 170), .left)
    }

    // MARK: Going on

    /// A real case from District 12: straight on at a left turn. The quickest new route turns round, another one goes on for 38 s more.
    private struct Case: Decodable { let old: String; let at: [Double]; let left: Int }
    private func real(slower: Double = 0) throws -> (leaving: Leaving, back: [Route], on: [Route]) {
        let text = try data("leaving"), json = try XCTUnwrap(JSONSerialization.jsonObject(with: text) as? [String: Any])
        let one = try JSONDecoder().decode(Case.self, from: text), old = try XCTUnwrap(Geo.decodePolyline6(one.old))
        func routes(_ key: String, slower: Double = 0) throws -> [Route] {
            var answer = try XCTUnwrap(json[key] as? [String: Any]), trip = try XCTUnwrap(answer["trip"] as? [String: Any])
            var summary = try XCTUnwrap(trip["summary"] as? [String: Any])
            summary["time"] = try XCTUnwrap(summary["time"] as? Double) + slower
            trip["summary"] = summary
            answer["trip"] = trip
            return try Route.parse(JSONSerialization.data(withJSONObject: answer))
        }
        let place = old[one.left], next = old[one.left + 1]
        return (Leaving(place: place, refused: Geo.move(place, bearing: Geo.bearing(place, next), meters: 20)), try routes("back"), try routes("on", slower: slower))
    }
    func testGoingOnIsPreferredToTurningRound() throws {
        let (leaving, back, on) = try real()
        XCTAssertTrue(back.allSatisfy { Onward.returns($0, to: leaving) })
        XCTAssertFalse(Onward.returns(on[0], to: leaving))
        XCTAssertTrue(Onward.shouldAskAgain(back, leaving))
        XCTAssertEqual(Onward.best(back + on, leaving), on[0])
        XCTAssertFalse(Onward.shouldAskAgain(on, leaving))
        XCTAssertNil(Onward.best([], leaving))
        XCTAssertFalse(Onward.shouldAskAgain([], leaving))
    }
    func testATurnBackIsTakenWhenGoingOnCostsMuch() throws {
        let (leaving, back, on) = try real(slower: 300), stubborn = Leaving(place: leaving.place, refused: leaving.refused, times: 3)
        XCTAssertEqual(Onward.best(back + on.prefix(1), leaving), back[0])
        XCTAssertEqual(Onward.best(back + on.prefix(1), stubborn), on[0], "they have refused to turn round three times")
    }

    // MARK: Words while there is no turn

    func testNotesSayWhatIsMissing() {
        let notes: [RideNote] = [.gps(nil), .gps(180), .rough, .away(45, "Lê Lợi"), .away(45, ""), .searching, .failed]
        XCTAssertEqual(notes.map(\.title), ["Đang chờ GPS", "Đang chờ GPS", "Cần vị trí chính xác", "Đi ra Lê Lợi", "Đi ra tuyến đường", "Đang tìm đường mới",
                                            "Chưa tìm được đường mới"])
        XCTAssertEqual(RideNote.away(45, "Lê Lợi").detail, "Tuyến cách bạn 50 m")
        // A line on the Band holds about 20 letters at a readable size.
        for note in notes { XCTAssertLessThanOrEqual(note.brief.count, 20, note.brief) }
    }
    func testTheLastTurnStaysOnlyForAMoment() {
        var memory = TurnMemory()
        XCTAssertFalse(memory.away(start), "never been on the route")
        for t in 1...3 { memory.onRoute(start + Double(t)) }
        XCTAssertTrue(memory.isBack)
        XCTAssertTrue(memory.away(start + 6))
        XCTAssertFalse(memory.isBack)
        XCTAssertFalse(memory.away(start + 8))
        XCTAssertTrue(memory.away(start + 60, isVague: true), "a tunnel")
        XCTAssertFalse(memory.away(start + 64, isVague: true))
        memory.onRoute(start + 9)
        XCTAssertFalse(memory.isBack, "one fix may be a street crossed")
    }
    func testANewRouteIsToldAtOnce() throws {
        let r = try Route.parse(data("route"))[0]
        let (from, to) = try XCTUnwrap(zip(r.maneuvers, r.maneuvers.dropFirst()).max { $0.1.at - $0.0.at < $1.1.at - $1.0.at })
        XCTAssertGreaterThan(to.at - from.at, 700)
        for (isNew, first) in [(true, "Đường mới. Sau 650 mét, " + Say.lower(to.text)), (false, nil)] as [(Bool, String?)] {
            var guide = Guide(r, isNew: isNew)
            XCTAssertEqual(guide.update(fix(r.position(at: to.at - 690).0, at: 0)).1?.text, first)
            XCTAssertNil(guide.update(fix(r.position(at: to.at - 680).0, at: 1)).1, "only once")
            XCTAssertNotNil(guide.update(fix(r.position(at: to.at - 110).0, at: 60)).1, "and again near the turn")
        }
    }
    /// The words for the new route and for the turn that is near anyway must not follow each other.
    func testATurnNearOnANewRouteIsToldOnce() throws {
        let r = try Route.parse(data("route"))[0]
        let turn = try XCTUnwrap(zip(r.maneuvers, r.maneuvers.dropFirst()).first { $1.at - $0.at > 200 && $1.turn != .arrive }?.1)
        var guide = Guide(r, isNew: true), said: [Double] = []
        for t in 0...18 {
            let left = 135 - Double(t) * 9
            if left > 0, guide.update(fix(r.position(at: turn.at - left).0, at: Double(t), speed: 9)).1 != nil { said.append(left) }
        }
        XCTAssertEqual(said.count, 2, "at once and at the turn: \(said)")
        XCTAssertEqual(said.first, 135)
        XCTAssertLessThan(said.last ?? .infinity, 30)
    }
    func testAskingWithoutExpressways() throws {
        func costing(_ vehicle: Vehicle) throws -> String? {
            let body = try Route.request([Coord(10, 106), Coord(11, 106)], heading: nil, vehicle: vehicle, options: RouteOptions(), alternates: 0, offExpressways: true)
            return (try JSONSerialization.jsonObject(with: body) as? [String: Any])?["costing"] as? String
        }
        XCTAssertEqual(try costing(.motorbike), "motor_scooter")
        XCTAssertEqual(try costing(.car), "auto")
    }
    func testTheGuideKnowsTheStreet() throws {
        let r = try Route.parse(data("route"))[0], turn = r.maneuvers[1]
        var guide = Guide(r)
        _ = guide.update(fix(r.position(at: turn.at + 30).0, at: 0))
        XCTAssertEqual(guide.street, "Lê Thánh Tôn")
    }
}
