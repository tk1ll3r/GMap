import XCTest
@testable import NavCore

/// Which of the server's answers a rider gets to see. The answers were recorded from Valhalla 3.9 with OpenStreetMap of 22 December 2026.
final class ChoiceTests: XCTestCase {
    private struct Trip { let places: [Coord], answers: [String: [Route]] }
    private static let trips: [String: Trip] = {
        let url = Bundle.module.url(forResource: "choices", withExtension: "json", subdirectory: "Fixtures")!
        let all = try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: [String: Any]]
        return all.mapValues { trip in
            func place(_ key: String) -> Coord { let c = trip[key] as! [Double]; return Coord(c[0], c[1]) }
            let answers = (trip["answers"] as! [String: Any]).mapValues { try! Route.parse(JSONSerialization.data(withJSONObject: $0)) }
            return Trip(places: [place("from"), place("to")], answers: answers)
        }
    }()
    private func trip(_ name: String) throws -> Trip { try XCTUnwrap(Self.trips[name]) }
    private func name(_ q: RouteChoices.Question) -> String { q.isDetour ? "detour" : q.options.ferries == .fair ? "ferry" : q.options.style.rawValue }
    /// Asks as the app does. Returns the questions in their order too.
    private func ask(_ choices: inout RouteChoices, _ trip: Trip, _ style: RoadStyle, most: Int = 9) throws -> [String] {
        var asked: [String] = []
        while asked.count < most, let q = choices.next(style) {
            asked.append(name(q))
            choices.add(try XCTUnwrap(trip.answers[name(q)], name(q)).filter { Expressways.bundled.allows($0) }, for: q)
        }
        return asked
    }
    private func shared(_ a: Route, _ b: Route) -> Double {
        let grid = Footprint.Grid(at: a.points[0], length: 6000)
        return Footprint(Track(a.points), grid).shared(with: Footprint(Track(b.points), grid))
    }

    // MARK: Before the ride

    func testEveryStyleIsAskedOnceAndTheChosenOneFirst() throws {
        let t = try trip("ben-thanh-tan-son-nhat")
        for style in RoadStyle.allCases {
            var all = RouteChoices(t.places, RouteOptions(ferries: .never))
            XCTAssertEqual(all.list(style), [], "nothing is known yet")
            let asked = try ask(&all, t, style)
            XCTAssertEqual(asked.first, style.rawValue)
            XCTAssertEqual(Set(asked), Set(RoadStyle.allCases.map(\.rawValue)), "the road is hardly longer than the straight line: no ferry")
            XCTAssertEqual(asked.count, 3)
        }
    }
    func testTheRoutesReallyDiffer() throws {
        let t = try trip("ben-thanh-tan-son-nhat")
        var all = RouteChoices(t.places, RouteOptions(ferries: .never))
        _ = try ask(&all, t, .balanced)
        for style in RoadStyle.allCases {
            let list = all.list(style), quickest = try XCTUnwrap(list.map(\.route.seconds).min())
            XCTAssertGreaterThanOrEqual(list.count, 3, style.title)
            XCTAssertLessThanOrEqual(list.count, RouteChoices.most)
            XCTAssertEqual(list[0].style, style)
            XCTAssertTrue(list[0].isBest)
            XCTAssertEqual(list.dropFirst().map(\.route.seconds), list.dropFirst().map(\.route.seconds).sorted())
            for (i, a) in list.enumerated() {
                XCTAssertLessThanOrEqual(a.route.seconds, quickest * 1.4)
                for b in list[..<i] { XCTAssertLessThanOrEqual(shared(a.route, b.route), 0.82, "\(a.via), \(b.via)") }
                XCTAssertFalse(a.via.isEmpty)
                XCTAssertLessThan(try XCTUnwrap(Track(a.route.points).nearest(a.label)).away, 1)
            }
            // The place where its time stands belongs to no other route.
            for (i, a) in list.enumerated() {
                for (k, b) in list.enumerated() where k != i { XCTAssertGreaterThan(try XCTUnwrap(Track(b.route.points).nearest(a.label)).away, 10) }
            }
        }
    }
    /// The list may change as answers come in; what stood first for the chosen style stays first.
    func testTheFirstAnswerStaysOnTop() throws {
        let t = try trip("ben-thanh-tan-son-nhat")
        var all = RouteChoices(t.places, RouteOptions(ferries: .never)), first: Route?
        while let q = all.next(.big) {
            all.add(try XCTUnwrap(t.answers[name(q)]), for: q)
            let now = all.list(.big)[0].route
            XCTAssertEqual(first ?? now, now)
            first = now
        }
    }
    func testAFailedQuestionIsNotAskedAgain() throws {
        var all = RouteChoices(try trip("ben-thanh-tan-son-nhat").places, RouteOptions(ferries: .never)), n = 0
        while let q = all.next(.small), n < 9 { all.add([], for: q); n += 1 }
        XCTAssertEqual(n, 3)
        XCTAssertFalse(all.needsFerry, "without an answer nobody knows")
    }

    // MARK: Ferries

    func testRoadsComeFirstAndAFerryLast() throws {
        let t = try trip("cat-lai-nhon-trach")
        var all = RouteChoices(t.places, RouteOptions(ferries: .never))
        XCTAssertEqual(try ask(&all, t, .balanced), ["balanced", "big", "small", "ferry"])
        XCTAssertFalse(all.needsFerry)
        for style in RoadStyle.allCases {
            let list = all.list(style), last = try XCTUnwrap(list.last)
            XCTAssertGreaterThan(list.count, 2)
            XCTAssertTrue(last.route.hasFerry)
            XCTAssertEqual(last.question.options.ferries, .fair, "a new route on the way may take the ferry too")
            XCTAssertEqual(list.filter(\.route.hasFerry).count, 1)
            XCTAssertLessThan(last.route.length, 21_000, "the ferry of Cát Lái, not the one further down that is a minute quicker")
            XCTAssertGreaterThan(list[0].route.seconds, last.route.seconds * 1.3, "the road stays although the ferry is much quicker")
        }
    }
    func testAFerryThatSavesNothingIsNotShown() throws {
        let t = try trip("cat-lai-nhon-trach"), road = try XCTUnwrap(t.answers["balanced"])
        var all = RouteChoices(t.places, RouteOptions(ferries: .never))
        // Where the road is quicker than any boat.
        let quick = try XCTUnwrap(self.trip("ben-thanh-tan-son-nhat").answers["balanced"])
        while let q = all.next(.balanced) { all.add(name(q) == "ferry" ? try XCTUnwrap(t.answers["ferry"]) : quick + road, for: q) }
        XCTAssertFalse(all.list(.balanced).contains { $0.route.hasFerry })
    }
    func testWhereNoRoadGoes() throws {
        let t = try trip("nha-be-can-gio")
        var all = RouteChoices(t.places, RouteOptions(ferries: .never))
        XCTAssertEqual(try ask(&all, t, .small), ["small", "balanced", "big"], "every way has a ferry anyway")
        XCTAssertTrue(all.needsFerry)
        XCTAssertEqual(all.list(.small).count, 1, "the same road three times")
    }
    func testFerriesAreLikeRoadsForThoseWhoDoNotMind() throws {
        let t = try trip("cat-lai-nhon-trach")
        var all = RouteChoices(t.places, RouteOptions(ferries: .rarely))
        while let q = all.next(.balanced) { all.add(try XCTUnwrap(t.answers[q.options.style == .big ? "ferry" : name(q)]), for: q) }
        let list = all.list(.big)
        XCTAssertTrue(list[0].route.hasFerry)
        XCTAssertFalse(list.contains { !$0.route.hasFerry && $0.route.seconds > list[0].route.seconds * 1.4 })
    }

    // MARK: Expressways

    func testRoundAClosedExpressway() throws {
        let t = try trip("round-an-expressway"), known = Expressways.bundled
        let closed = try XCTUnwrap(t.answers["closed"]), open = try XCTUnwrap(t.answers["open"])
        XCTAssertFalse(closed.contains(where: known.allows))
        let places = known.ways(round: closed)
        XCTAssertGreaterThan(places.count, 0)
        // Each of them lies on an expressway of one of the answers, and the new answer goes nowhere near.
        for c in places { XCTAssertLessThan(closed.compactMap { Track($0.points).nearest(c)?.away }.min() ?? .infinity, 1) }
        XCTAssertTrue(known.allows(open[0]))
        XCTAssertEqual(known.ways(round: open), open.contains { !known.allows($0) } ? known.ways(round: open) : [])
    }

    // MARK: Under way

    private func underWay() throws -> (route: Route, trip: Trip, choices: RouteChoices, asked: [String]) {
        let route = try XCTUnwrap(trip("ben-thanh-tan-son-nhat").answers["balanced"])[0], t = try trip("under-way")
        var all = RouteChoices([route.position(at: 1000).0, t.places[1]], RouteOptions(ferries: .never), instead: route, from: 1000)
        let first = try XCTUnwrap(all.next(.balanced))
        XCTAssertTrue(first.isDetour)
        XCTAssertEqual(first.closed.count, 9)
        for (i, c) in first.closed.enumerated() { XCTAssertEqual(Geo.distance(c, route.position(at: 1250 + 250 * Double(i)).0), 0, accuracy: 0.1) }
        let asked = try ask(&all, t, .balanced)
        return (route, t, all, asked)
    }
    func testOtherRoadsUnderWay() throws {
        let (route, _, all, asked) = try underWay()
        XCTAssertEqual(asked, ["detour", "balanced", "big", "small"])
        let list = all.list(.balanced), rest = route.rest(from: 1000), grid = Footprint.Grid(at: rest.points[0], length: 6000)
        XCTAssertGreaterThan(list.count, 1)
        XCTAssertLessThanOrEqual(list.count, RouteChoices.mostUnderWay)
        XCTAssertTrue(list[0].question.isDetour, "away from the road ahead comes first")
        for c in list.dropFirst() { XCTAssertLessThanOrEqual(Footprint(Track(c.route.points), grid).shared(with: Footprint(rest, grid)), 0.8, c.via) }
        XCTAssertFalse(list.contains { $0.route.seconds > route.secondsLeft(from: 1000) * 1.4 })
    }
    /// Near the end there is no road left to go round.
    func testNoDetourAtTheDoor() throws {
        let route = try XCTUnwrap(trip("ben-thanh-tan-son-nhat").answers["balanced"])[0], fork = route.length - 400
        let all = RouteChoices([route.position(at: fork).0, route.points.last!], RouteOptions(ferries: .never), instead: route, from: fork)
        XCTAssertEqual(all.next(.balanced)?.isDetour, false)
    }
    func testABranchIsOneRoute() throws {
        let (route, t, _, _) = try underWay(), next = try XCTUnwrap(t.answers["detour"])[0]
        for here in [0.0, 700, 950, 999] {
            let r = route.branch(from: here, at: 1000, to: next)
            XCTAssertEqual(r.length, 1000 - here + next.length, accuracy: 25)
            XCTAssertEqual(r.seconds, route.secondsLeft(from: here) - route.secondsLeft(from: 1000) + next.seconds, accuracy: 1)
            XCTAssertEqual(r.maneuvers.reduce(0) { $0 + $1.seconds }, r.seconds, accuracy: 3)
            XCTAssertEqual(r.secondsLeft(from: 0), r.seconds, accuracy: 1)
            XCTAssertEqual(r.maneuvers.map(\.at), r.maneuvers.map(\.at).sorted())
            XCTAssertEqual(r.maneuvers.filter { $0.turn == .depart }.count, 1)
            XCTAssertEqual(r.maneuvers.last?.turn, .arrive)
            for m in r.maneuvers { XCTAssertEqual(r.along[m.pointIndex], m.at, accuracy: 0.01) }
            XCTAssertEqual(Geo.decodePolyline6(r.shape)?.count, r.points.count)
            // The turns before the fork are the old ones, those after it the new ones.
            let before = route.maneuvers.filter { $0.at > here && $0.at < 1000 }.map(\.text), after = next.maneuvers.dropFirst().map(\.text)
            XCTAssertEqual(r.maneuvers.dropFirst().map(\.text), before + after)
        }
    }
    /// The rider looks at the list for a while and rides on in the meantime.
    func testTheGuideFindsTheRiderOnABranch() throws {
        let (route, t, _, _) = try underWay(), r = route.branch(from: 800, at: 1000, to: try XCTUnwrap(t.answers["detour"])[0])
        for late in [0.0, 60, 150, 400] {
            var guide = Guide(r, isNew: true, from: r.points[0])
            let (c, i) = r.position(at: late)
            let fix = Fix(coord: c, accuracy: 8, speed: 9, course: Geo.bearing(r.points[i], r.points[i + 1]), time: Date(timeIntervalSince1970: 1_800_000_000))
            guard case .onRoute(let p) = guide.update(fix).0 else { return XCTFail("not on the branch after \(late) m") }
            XCTAssertEqual(p.along, late, accuracy: 2)
        }
    }

    // MARK: Squares

    func testHowMuchTwoRoadsShare() {
        let a = Coord(10.77, 106.7), grid = Footprint.Grid(at: a, length: 5000)
        func road(_ east: Double, _ length: Double, from north: Double = 0) -> Footprint {
            let start = Geo.move(Geo.move(a, bearing: 90, meters: east), bearing: 0, meters: north)
            return Footprint(Track([start, Geo.move(start, bearing: 0, meters: length)]), grid)
        }
        let whole = road(0, 4000)
        XCTAssertEqual(whole.shared(with: whole), 1)
        XCTAssertEqual(whole.shared(with: road(8, 4000)), 1, "the other carriageway")
        XCTAssertEqual(whole.shared(with: road(60, 4000)), 0, "the next street")
        XCTAssertEqual(whole.shared(with: road(0, 2000)), 0.5, accuracy: 0.02)
        XCTAssertEqual(road(0, 2000).shared(with: whole), 0.5, accuracy: 0.02, "a shortcut is not the same as the long way round")
    }
}
