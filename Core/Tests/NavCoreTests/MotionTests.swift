import Foundation
import XCTest
@testable import NavCore

final class MotionTests: XCTestCase {
    private let t0 = MadeUpRide.start
    /// 1,100 m to the east.
    private func straight() throws -> Route {
        let shape = Geo.encodePolyline6((0...10).map { Geo.move(Coord(10.77, 106.69), bearing: 90, meters: Double($0) * 110) })
        let json = """
        {"trip":{"status":0,"summary":{"time":100,"length":1.1},"legs":[{"shape":"\(shape)","maneuvers":[
        {"type":1,"begin_shape_index":0,"end_shape_index":10,"length":1.1,"time":100},{"type":4,"begin_shape_index":10,"end_shape_index":10,"length":0,"time":0}]}]}}
        """
        return try Route.parse(Data(json.utf8))[0]
    }
    private func place(_ route: Route, _ meters: Double, _ speed: Double, _ t: Double) -> RideMotion.Place {
        .init(coord: route.position(at: meters).0, heading: 90, speed: speed, along: meters, time: t0 + t)
    }
    /// Metres along the straight road at each of `times`.
    private func meters(_ m: inout RideMotion, _ route: Route, _ times: StrideThrough<Double>) -> [Double] {
        times.compactMap { m.moment(at: t0 + $0).map { Geo.distance(route.points[0], $0.coord) } }
    }

    func testRidesOnBetweenTwoFixes() throws {
        let route = try straight()
        var m = RideMotion()
        XCTAssertNil(m.moment(at: t0))
        XCTAssertTrue(m.isStill(at: t0))
        m.follow(place(route, 100, 8, 0), on: route)
        let all = meters(&m, route, stride(from: 0, through: 1, by: 0.1))
        XCTAssertEqual(all[0], 100, accuracy: 0.1)
        XCTAssertEqual(all[10], 108, accuracy: 0.2)
        for (a, b) in zip(all, all.dropFirst()) { XCTAssertEqual(b - a, 0.8, accuracy: 0.05) }
        XCTAssertFalse(m.isStill(at: t0 + 1))
    }

    /// A fix that comes late is the place of a moment ago: the rider has long gone on from there.
    func testALateFixPullsNobodyBack() throws {
        let route = try straight()
        var m = RideMotion(), last = 0.0
        for second in 0..<20 {
            m.follow(place(route, 100 + 8 * Double(second), 8, Double(second)), on: route)
            // The next one is there 0.7 seconds after its time.
            for step in 0..<20 {
                let t = Double(second) + 0.7 + Double(step) / 20, now = try XCTUnwrap(m.moment(at: t0 + t))
                let meters = Geo.distance(route.points[0], now.coord)
                XCTAssertGreaterThanOrEqual(meters, last)
                XCTAssertEqual(meters, 100 + 8 * t, accuracy: 0.5)
                last = meters
            }
        }
    }

    /// Without the GPS nobody rides on for ever, and nobody stops dead.
    func testWithoutFixesTheRideRollsToAHalt() throws {
        let route = try straight()
        var m = RideMotion()
        m.follow(place(route, 100, 8, 0), on: route)
        let all = meters(&m, route, stride(from: 0, through: 10, by: 0.1)), steps = zip(all, all.dropFirst()).map { $1 - $0 }
        XCTAssertEqual(all[15] - all[0], 12, accuracy: 0.3)
        // 8 m/s for 1.5 seconds, and half of that for 2 more.
        XCTAssertEqual(all[100], 120, accuracy: 1)
        for (a, b) in zip(steps, steps.dropFirst()) { XCTAssertLessThan(abs(b - a), 0.12) }
        XCTAssertEqual(steps[99], 0, accuracy: 0.001)
        _ = meters(&m, route, stride(from: 10, through: 20, by: 0.1))
        XCTAssertTrue(m.isStill(at: t0 + 20))
        // It is back, 60 metres further on: the way there is quick but no jump.
        m.follow(place(route, 180, 8, 20), on: route)
        let back = meters(&m, route, stride(from: 20, through: 26, by: 0.1))
        XCTAssertLessThan(zip(back, back.dropFirst()).map { $1 - $0 }.max() ?? 99, 6)
        XCTAssertEqual(back[60], 180 + 8 * 1.5 + 8, accuracy: 1)
    }

    /// At a red light the GPS wanders. The arrow does not.
    func testStandsStillAtALight() throws {
        let route = try straight()
        var m = RideMotion(), dice = Dice(5)
        m.follow(place(route, 100, 0, 0), on: route)
        let start = try XCTUnwrap(m.moment(at: t0)).coord
        for t in 1..<40 {
            m.follow(place(route, 100 + 3 * dice.normal(), 0.4 * dice.next(), Double(t)), on: route)
            XCTAssertLessThan(Geo.distance(start, try XCTUnwrap(m.moment(at: t0 + Double(t) + 0.5)).coord), 0.05)
        }
        XCTAssertTrue(m.isStill(at: t0 + 40))
    }

    /// The same without a route. Far enough away it is believed after all.
    func testStandsStillWithoutARoute() throws {
        var m = RideMotion(), dice = Dice(6)
        let home = Coord(10.77, 106.69)
        m.follow(.init(coord: home, heading: 10, speed: 0, time: t0))
        for t in 1..<20 {
            m.follow(.init(coord: Geo.move(home, bearing: 360 * dice.next(), meters: 6), heading: 10, speed: 0.3, time: t0 + Double(t)))
            XCTAssertLessThan(Geo.distance(home, try XCTUnwrap(m.moment(at: t0 + Double(t) + 0.5)).coord), 0.05)
        }
        let there = Geo.move(home, bearing: 0, meters: 25)
        m.follow(.init(coord: there, heading: 10, speed: 0, time: t0 + 20))
        XCTAssertLessThan(Geo.distance(there, try XCTUnwrap(m.moment(at: t0 + 25)).coord), 1)
    }

    /// Another town is no movement: the map is there at once.
    func testFarAwayIsAnotherPlace() throws {
        let route = try straight()
        var m = RideMotion()
        m.follow(place(route, 100, 8, 0), on: route)
        _ = m.moment(at: t0 + 1)
        let far = Coord(10.9, 106.8)
        m.follow(.init(coord: far, heading: 200, speed: 8, time: t0 + 1))
        let now = try XCTUnwrap(m.moment(at: t0 + 1))
        XCTAssertLessThan(Geo.distance(far, now.coord), 0.1)
        XCTAssertEqual(now.heading, 200, accuracy: 0.1)
    }

    /// From the road beside it on to the line: no jump, and in the end on it.
    func testJoinsARoute() throws {
        let route = try straight()
        var m = RideMotion()
        let beside = Geo.move(route.position(at: 200).0, bearing: 0, meters: 18)
        m.follow(.init(coord: beside, heading: 90, speed: 8, time: t0))
        var last = try XCTUnwrap(m.moment(at: t0 + 0.9)).coord
        for second in 1..<6 {
            m.follow(place(route, 200 + 8 * Double(second), 8, Double(second)), on: route)
            for step in 0..<20 {
                let now = try XCTUnwrap(m.moment(at: t0 + Double(second) + Double(step) / 20)).coord
                XCTAssertLessThan(Geo.distance(last, now), 4)
                last = now
            }
        }
        XCTAssertLessThan(abs(Geo.offset(route.points[0], last).y), 0.5)
    }

    /// Asked again after minutes in the background: where the rider is now, not a flight across the town.
    func testAfterSleeping() throws {
        let route = try straight()
        var m = RideMotion()
        m.follow(place(route, 100, 8, 0), on: route)
        _ = m.moment(at: t0 + 1)
        for t in 2..<60 { m.follow(place(route, 100 + 8 * Double(t), 8, Double(t)), on: route) }
        XCTAssertEqual(meters(&m, route, stride(from: 60, through: 60, by: 1))[0], 580, accuracy: 3)
    }

    /// Whole rides with a GPS that is late, wrong and now and then silent: what the plan asks for.
    func testMadeUpRides() throws {
        for (name, seed) in [("route", 1), ("stops", 2)] as [(String, UInt64)] {
            let route = try MadeUpRide.route(name)
            for kph in [30, 50] as [Double] {
                let ride = MadeUpRide(route, kph: kph, seed: seed, to: 2000), new = MotionResult(ride, Springing()), old = MotionResult(ride, Jumping())
                XCTAssertLessThan(new.score.still, 0.01)
                // Only where a silent GPS has let the arrow run far ahead.
                XCTAssertLessThan(new.score.back, 0.002)
                XCTAssertLessThan(new.score.stray, 1)
                XCTAssertLessThan(new.score.waver, 0.2)
                XCTAssertGreaterThan(old.score.still, 0.08, "the measure must see what was wrong")
                XCTAssertLessThan(MotionScore.at(0.95, new.errors), MotionScore.at(0.95, old.errors) + 1)
            }
        }
    }

    func testTheScore() {
        func frames(_ x: (Double) -> Double) -> [MotionScore.Frame] { (0..<600).map { MotionScore.Frame(time: Double($0) / 60, x: x(Double($0) / 60), y: 0) } }
        let even = MotionScore(frames { $0 * 20 })
        XCTAssertEqual(even.still, 0)
        XCTAssertLessThan(even.waver, 0.01)
        // Half of each second it stands.
        let halting = MotionScore(frames { t in t.rounded(.down) * 20 + min(t - t.rounded(.down), 0.5) * 40 })
        XCTAssertEqual(halting.still, 0.5, accuracy: 0.03)
        // Fewer frames change nothing: each is at its place.
        let slow = MotionScore((0..<100).map { MotionScore.Frame(time: Double($0) / 10, x: Double($0) * 2, y: 0) })
        XCTAssertEqual(slow.still, 0)
        XCTAssertEqual(slow.wait, 0.1, accuracy: 0.001)
        // A rider who waits at a light is no fault of the map.
        XCTAssertEqual(MotionScore(frames { _ in 7 }).still, 0)
    }
}
