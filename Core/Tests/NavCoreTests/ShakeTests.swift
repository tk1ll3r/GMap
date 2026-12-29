import XCTest
@testable import NavCore

/// What a shake of the wrist does, and when it counts.
final class ShakeTests: XCTestCase {
    func testAtFirstItIsOnlyForTheHud() {
        let plan = ShakePlan()
        XCTAssertFalse(plan.isOn)
        XCTAssertEqual(ShakePlan.Moment.allCases.map { plan[$0] }, [.hud, .nothing, .nothing])
        XCTAssertEqual(plan.force.jolt, 8)
        for moment in ShakePlan.Moment.allCases {
            XCTAssertTrue(moment.deeds.contains(plan[moment]))
            XCTAssertEqual(Set(moment.deeds).count, moment.deeds.count)
            XCTAssertTrue(moment.deeds.contains(.nothing))
        }
    }
    func testThePageSaysWhatAShakeIsGoodFor() {
        for deed in ShakePlan.Moment.waiting.deeds where deed != .nothing {
            XCTAssertTrue(deed.hint.hasPrefix("Lắc hai cái để "), deed.rawValue)
            XCTAssertTrue(deed.busy.hasSuffix("…"), deed.rawValue)
        }
    }
    func testChoicesAreKept() throws {
        var plan = ShakePlan(isOn: true)
        (plan.waiting, plan.hud, plan.ride, plan.force) = (.home, .hudOff, .recap, .strong)
        XCTAssertEqual(try JSONDecoder().decode(ShakePlan.self, from: JSONEncoder().encode(plan)), plan)
    }
    func testWhatCannotBeReadStaysAsAtFirst() throws {
        func read(_ s: String) throws -> ShakePlan { try JSONDecoder().decode(ShakePlan.self, from: Data(s.utf8)) }
        XCTAssertEqual(try read("{}"), ShakePlan())
        XCTAssertEqual(try read(#"{"isOn":true,"waiting":"dance","ride":"voice"}"#).waiting, .hud)
        XCTAssertEqual(try read(#"{"isOn":true,"waiting":"dance","ride":"voice"}"#).ride, .voice)
        XCTAssertEqual(try read(#"{"ride":"hudOff"}"#).ride, .nothing, "not to be chosen on a ride")
    }

    func testOnTheWayItOnlyCountsWhileStanding() {
        var gate = ShakeGate()
        XCTAssertFalse(gate.isOpen, "nobody knows yet how fast the rider is")
        gate.update(nil)
        XCTAssertFalse(gate.isOpen)
        gate.update(9)
        XCTAssertFalse(gate.isOpen)
        gate.update(2)
        XCTAssertFalse(gate.isOpen, "still rolling")
        gate.update(0.3)
        XCTAssertTrue(gate.isOpen)
        gate.update(2)
        XCTAssertTrue(gate.isOpen, "a queue that moves up")
        gate.update(nil)
        XCTAssertTrue(gate.isOpen)
        gate.update(3)
        XCTAssertFalse(gate.isOpen)
    }

    private func progress(toNext: Double, _ next: Maneuver, then: Maneuver? = nil) -> RideProgress {
        RideProgress(along: 0, coord: Coord(10.77, 106.7), heading: 0, next: next, nextIndex: 1, then: then, toNext: toNext, left: 4200, secondsLeft: 720)
    }
    private func turn(_ turn: Turn, _ street: String, at: Double = 300) -> Maneuver {
        Maneuver(turn: turn, street: street, exit: nil, at: at, pointIndex: 1, isHighway: false, seconds: 0)
    }
    func testTheNextTurnOnceMore() {
        XCTAssertEqual(Recap.words(progress(toNext: 312, turn(.right, "Lê Lợi"))), "Sau 300 mét, rẽ phải vào Lê Lợi. Còn 4,2 ki lô mét, 12 phút.")
        XCTAssertEqual(Recap.words(progress(toNext: 12, turn(.right, "Lê Lợi"), then: turn(.left, "Pasteur", at: 350))),
                       "Rẽ phải vào Lê Lợi, rồi rẽ trái vào Pasteur. Còn 4,2 ki lô mét, 12 phút.")
        XCTAssertEqual(Recap.words(progress(toNext: 312, turn(.arrive, ""))), "Sau 300 mét, đến nơi.")
    }
    func testTheRoadOnceMore() {
        let camera = Ahead(.camera(Place(id: "a", kind: .camera, coord: Coord(10.77, 106.7), name: "", detail: "50")), meters: 230)
        XCTAssertEqual(Recap.words(street: "Võ Văn Kiệt", limit: 60, ahead: [camera, Ahead(.sign(.noLeft), meters: 400)]),
                       "Võ Văn Kiệt, giới hạn 60. Sau 200 mét có camera, tốc độ tối đa 50.")
        XCTAssertEqual(Recap.words(street: "", limit: 40, ahead: []), "Giới hạn 40.")
        XCTAssertEqual(Recap.words(street: nil, limit: nil, ahead: []), "Chưa thấy biển báo nào phía trước.")
    }
}
