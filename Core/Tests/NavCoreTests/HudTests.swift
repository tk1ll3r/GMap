import XCTest
@testable import NavCore

/// When the face for riding without a route is up.
final class HudTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_790_000_000), home = Coord(10.7767, 106.7032)
    /// A place `meters` to the east of home. `speed` nil: from Wi-Fi or a mast, which know nothing of it.
    private func fix(_ meters: Double, at t: Double, speed: Double? = nil, accuracy: Double = 8) -> Fix {
        Fix(coord: Geo.move(home, bearing: 90, meters: meters), accuracy: accuracy, speed: speed, course: 90, time: start.addingTimeInterval(t))
    }

    func testAtOnceAndUntilTheRiderStandsStill() {
        var clock = HudClock()
        clock.update(fix(0, at: 0, speed: 9))
        XCTAssertEqual(clock.state, .off, "nothing without the switch")
        clock.start(start)
        XCTAssertEqual(clock.state, .on)
        for t in 1...60 { clock.update(fix(Double(t) * 9, at: Double(t), speed: 9)) }
        // Three minutes at a level crossing.
        for t in 61...240 { clock.update(fix(540, at: Double(t), speed: 0)) }
        XCTAssertEqual(clock.state, .on)
        clock.update(fix(550, at: 241, speed: 4))
        for t in 242...540 { clock.update(fix(560, at: Double(t), speed: 0.4)) }
        XCTAssertEqual(clock.state, .on)
        clock.update(fix(560, at: 542, speed: 0))
        XCTAssertEqual(clock.state, .resting)
        clock.stop()
        XCTAssertEqual(clock.state, .off)
    }
    func testItRestsWithoutAnyPlace() {
        var clock = HudClock()
        clock.start(start)
        clock.tick(start.addingTimeInterval(299))
        XCTAssertEqual(clock.state, .on)
        clock.tick(start.addingTimeInterval(301))
        XCTAssertEqual(clock.state, .resting)
    }

    /// Parked for half an hour with only rough places, then off again.
    func testItComesBackWithTheRide() {
        var clock = HudClock()
        clock.start(start)
        clock.tick(start.addingTimeInterval(300))
        for t in stride(from: 330.0, to: 2100, by: 30) { clock.update(fix(t.truncatingRemainder(dividingBy: 90) - 30, at: t, accuracy: 65)) }
        XCTAssertEqual(clock.state, .resting, "a place that wavers is no ride")
        var looked: Double?, up: Double?
        for t in 0..<120 where up == nil {
            let time = 2100 + Double(t)
            // Exact places come only when they are asked for, and a few seconds later.
            if let looked { if time > looked + 5 { clock.update(fix(Double(t) * 8, at: time, speed: 8)) } } else if t % 5 == 0 { clock.update(fix(Double(t) * 8, at: time, accuracy: 65)) }
            if clock.state == .looking, looked == nil { looked = time }
            if clock.state == .on { up = Double(t) }
        }
        XCTAssertLessThan(up ?? .infinity, 50, "seconds after setting off")
    }
    func testAWalkIsNoRide() {
        var clock = HudClock(), looking = 0
        clock.wait(start)
        for t in 1...5400 {
            let isExact = clock.state == .looking
            if isExact { looking += 1 }
            if isExact || t % 5 == 0 { clock.update(fix(Double(t) * 1.4, at: Double(t), speed: isExact ? 1.4 : nil, accuracy: isExact ? 8 : 40)) }
            XCTAssertNotEqual(clock.state, .on)
        }
        XCTAssertLessThan(looking, 5400 / 6, "seconds with the GPS on")
    }
    /// The walk back to the bike must not make the phone slow to notice the ride.
    func testARideAfterAWalkIsNoticedSoon() {
        var clock = HudClock()
        clock.wait(start)
        for t in 1...900 {
            let isExact = clock.state == .looking
            if isExact || t % 6 == 0 { clock.update(fix(Double(t) * 1.4, at: Double(t), speed: isExact ? 1.4 : nil, accuracy: isExact ? 8 : 70)) }
        }
        var looked: Int?
        for t in 901...1000 where looked == nil {
            if clock.state == .looking { looked = t - 900 } else if t % 6 == 0 { clock.update(fix(1260 + Double(t - 900) * 11, at: Double(t), accuracy: 70)) }
        }
        XCTAssertLessThan(looked ?? .max, 45, "seconds after setting off")
    }
    /// Indoors the place jumps from one Wi-Fi to the next.
    func testJumpsWakeNobody() {
        var clock = HudClock()
        clock.wait(start)
        clock.tick(start.addingTimeInterval(60))
        for t in stride(from: 65, to: 3600, by: 5) {
            clock.update(fix(t / 50 % 2 == 0 ? 0 : 240, at: Double(t), accuracy: 65))
            XCTAssertEqual(clock.state, .resting)
        }
    }
    func testOneWildPlaceIsNoRide() {
        var clock = HudClock()
        clock.wait(start)
        for t in 1...50 { clock.update(fix(0, at: Double(t), speed: t % 10 == 0 ? 12 : 0)) }
        XCTAssertEqual(clock.state, .looking)
        for t in 51...53 { clock.update(fix(Double(t), at: Double(t), speed: 12)) }
        XCTAssertEqual(clock.state, .on)
    }
    func testItSleepsAfterHours() {
        var clock = HudClock()
        clock.wait(start)
        clock.tick(start.addingTimeInterval(60))
        XCTAssertEqual(clock.state, .resting)
        clock.tick(start.addingTimeInterval(7190))
        XCTAssertEqual(clock.state, .resting)
        clock.tick(start.addingTimeInterval(7200))
        XCTAssertEqual(clock.state, .asleep)
        for t in 7201...7210 { clock.update(fix(Double(t), at: Double(t), speed: 12)) }
        XCTAssertEqual(clock.state, .asleep, "until the app is opened")
        clock.wait(start.addingTimeInterval(7300))
        for t in 7301...7303 { clock.update(fix(Double(t), at: Double(t), speed: 12)) }
        XCTAssertEqual(clock.state, .on)
    }
}
