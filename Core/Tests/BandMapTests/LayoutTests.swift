import BandLink
import XCTest
@testable import BandMap

final class LayoutTests: XCTestCase {
    private func words(_ kph: Int = 34) -> BandWords {
        var w = BandWords()
        (w.turn, w.distance, w.street, w.clock, w.camera) = ("left", "100 m", "Đường số 6", "00:39", "250 m")
        (w.cameraLimit, w.kph, w.limit) = (40, kph, 50)
        w.signs = [.init("noLeft", "150 m"), .init("camera", "400 m"), .init("noUTurn", "650 m")]
        return w
    }
    /// Where the ink of a piece is: letters stand in the middle of their box.
    private func ink(_ layout: BandLayout, _ piece: BandLayout.Piece, _ w: BandWords) -> BandLayout.Box {
        let box = layout.boxes[piece]!
        let row = BandLayout.Piece.rows.firstIndex { $0.distance == piece }
        let text = row.map { w.signs[$0].distance } ?? [.clock: w.clock, .limit: "\(w.limit ?? 0)", .speed: "\(w.kph ?? 0)", .unit: "km/h", .number: "\(w.cameraLimit)", .camera: w.camera,
                    .distance: w.distance, .action: w.action, .street: w.street, .trip: w.trip, .gap: w.gap][piece] ?? ""
        guard !text.isEmpty else { return box }
        let wide = min(Letters.width(text) * box.font, box.width), high = layout.isDouble && piece == .street ? 2 * box.font * 1.17 : box.font * 0.75
        return BandLayout.Box(box.x + (box.width - wide) / 2, box.y + (box.height - high) / 2, wide, high)
    }
    /// Both ends of the glass are half circles.
    private func isOnGlass(_ b: BandLayout.Box, _ size: SIMD2<Double>, spare: Double = 0) -> Bool {
        if b.radius > 0, b.width == b.height {
            let p = SIMD2(b.x + b.radius, b.y + b.radius), near = SIMD2(min(max(p.x, 106), size.x - 106), min(max(p.y, 106), size.y - 106)), d = p - near
            return (d * d).sum().squareRoot() + b.radius <= 106 + spare
        }
        return [SIMD2(b.x, b.y), SIMD2(b.x + b.width, b.y), SIMD2(b.x, b.y + b.height), SIMD2(b.x + b.width, b.y + b.height)].allSatisfy { p in
            let r = 106.0 + spare
            let near = SIMD2(min(max(p.x, 106), size.x - 106), min(max(p.y, 106), size.y - 106)), d = p - near
            return (d * d).sum() <= r * r
        }
    }

    /// The photo that the rider wants the Band to look like, measured in its pixels.
    func testTheMapFaceLooksLikeThePhoto() throws {
        let layout = BandLayout(words(0), on: .map), w = words(0)
        func near(_ piece: BandLayout.Piece, _ x: Double, _ y: Double, _ width: Double, _ height: Double, by: Double = 4, line: UInt = #line) {
            let b = ink(layout, piece, w)
            for (a, b) in zip([b.x, b.y, b.x + b.width, b.y + b.height], [x, y, x + width, y + height]) { XCTAssertEqual(a, b, accuracy: by, "\(piece)", line: line) }
        }
        let tab = try XCTUnwrap(layout.boxes[.tab]), panel = try XCTUnwrap(layout.boxes[.panel])
        XCTAssertEqual(tab.y + tab.height, 38, accuracy: 1)
        XCTAssertEqual(tab.x + tab.width, 162, accuracy: 3)
        XCTAssertEqual(panel.y, 393, accuracy: 3)
        near(.clock, 76, 6, 66, 21)
        near(.ring, 12, 47, 60, 60)
        // The rider wants more of the camera than the photo has: its picture, and the metres at its foot.
        near(.p1, 124, 54, 60, 60)
        let sign = try XCTUnwrap(layout.boxes[.p1]), far = try XCTUnwrap(layout.boxes[.d1])
        XCTAssertGreaterThanOrEqual(far.y, sign.y + sign.height)
        XCTAssertEqual(far.x + far.width / 2, sign.x + sign.width / 2, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(far.font, 26)
        near(.arrow, 19, 396, 50, 48)
        near(.distance, 82, 414, 105, 29, by: 5)
        near(.street, 32, 460, 149, 21, by: 5)
        XCTAssertNil(layout.boxes[.disc], "nothing to say while standing")
        XCTAssertNotNil(BandLayout(words(34), on: .map).boxes[.disc])
        XCTAssertEqual(layout.window?.rider.x ?? 0, 106)
        XCTAssertEqual(layout.window?.rider.y ?? 0, 328.5, accuracy: 1)
        XCTAssertFalse(layout.runs)
    }
    func testNothingIsCutOffAndNothingCoversAnother() {
        var names = Set<String>()
        for face in BandLook.Face.allCases {
            let items = face.items
            for wrist in BandLook.Wrist.allCases {
                for mask in 0..<(1 << items.count) {
                    var look = BandLook()
                    look.wrist = wrist
                    look.scroll = mask % 3 != 0
                    let shown = Set(items.enumerated().filter { mask >> $0.offset & 1 == 1 }.map(\.element))
                    (look.onMap, look.onText, look.onHud) = (shown, shown, shown)
                    func on(_ item: BandLook.Item) -> Bool { shown.contains(item) }
                    var w = BandWords()
                    w.turn = mask % 5 == 4 ? "" : "roundabout"
                    w.distance = "12,5 km"
                    w.street = on(.street) ? (mask % 7 < 4 ? "Đường số 6" : "Cách Mạng Tháng Tám") : on(.action) ? "Rẽ phải" : ""
                    w.action = on(.street) && on(.action) && !w.turn.isEmpty ? "Lối ra thứ 3" : ""
                    w.clock = on(.clock) ? "00:39" : ""
                    w.trip = !w.turn.isEmpty && !shown.isDisjoint(with: BandLook.tripItems) ? "128 km · 12:58" : ""
                    if face == .hud {
                        (w.turn, w.action) = ("", "")
                        (look.hudStyle, look.hudRows) = (mask / 7 % 2 == 0 ? .sign : .speed, mask % 3 + 1)
                        let far = ["100 m", "950 m", "40 m"]
                        if !look.topics.isEmpty { w.signs = far.prefix(look.hudRows).map { .init("noLeft", $0) } }
                    } else {
                        // The widest it can be, and as older pages have it.
                        if on(.camera) { if mask % 11 == 0 { w.camera = "250 m" } else { w.signs = [.init("cameraAI", mask % 4 < 2 ? "950 m" : "1,0 km")] } }
                        w.cameraLimit = mask % 2 * 60
                    }
                    w.kph = on(.speed) ? 118 : nil
                    w.limit = on(.limit) ? 120 : nil
                    w.done = on(.bar) && !w.turn.isEmpty ? 40 : nil
                    if on(.steps), !w.turn.isEmpty { (w.then, w.gap) = ("left", "350 m") }
                    let layout = BandLayout(w, look, on: face), size = layout.size, what = "\(face) \(wrist) \(shown.map(\.rawValue).sorted()) \(w.turn)"
                    for piece in layout.boxes.keys where ![.panel, .tab].contains(piece) {
                        if !isOnGlass(ink(layout, piece, w), size, spare: 1) { names.insert("\(piece) off the glass: \(face) \(wrist)\(w.turn.isEmpty ? " roaming" : "") scroll \(look.scroll) \(BandLayout.numbers(ink(layout, piece, w)))") }
                    }
                    let areas = layout.parts.mapValues { pieces in BandLayout.around(pieces.filter { $0 != .tab }.map { ink(layout, $0, w) }) }
                    for (a, first) in areas {
                        for (b, second) in areas where a.rawValue < b.rawValue {
                            if first.x + 1 < second.x + second.width, second.x + 1 < first.x + first.width, first.y + 1 < second.y + second.height, second.y + 1 < first.y + first.height {
                                names.insert("\(a) over \(b): \(face) \(wrist)\(w.turn.isEmpty ? " roaming" : "") scroll \(look.scroll)")
                            }
                        }
                    }
                    for (piece, box) in layout.boxes where box.font > 0 { if box.font < 7.5 { names.insert("\(piece) unreadable, \(what)") } }
                }
            }
        }
        XCTAssertEqual(names.sorted(), [])
    }
    func testTwoLinesLeaveRoomForTheMarks() {
        for face in BandLook.Face.allCases {
            for wrist in BandLook.Wrist.allCases {
                for turn in ["right", ""] {
                    for isNote in [false, true] {
                        var look = BandLook(), w = words()
                        (look.wrist, look.scroll) = (wrist, isNote)
                        (w.turn, w.isNote) = (turn, isNote)
                        w.street = "Đường Nguyễn Thị Minh Khai nối dài qua cầu Phú Mỹ sang bên kia sông Sài Gòn"
                        let layout = BandLayout(w, look, on: face), what = "\(face) \(wrist) \(turn) \(isNote)"
                        let box = layout.boxes[.street]
                        XCTAssertTrue(layout.isDouble, what)
                        XCTAssertGreaterThanOrEqual((box?.height ?? 0) / 2, (box?.font ?? 0) * 1.09, what)
                        XCTAssertGreaterThan(box?.font ?? 0, 15, what)
                    }
                }
            }
        }
    }
    func testLongNamesRunOrTakeTwoLines() {
        var w = words(), look = BandLook()
        w.street = "Cách Mạng Tháng Tám"
        XCTAssertTrue(BandLayout(w, on: .map).runs)
        look.scroll = false
        XCTAssertFalse(BandLayout(w, look, on: .map).runs)
        XCTAssertTrue(BandLayout(w, look, on: .map).isDouble)
        w.street = "Nguyễn Đình Chiểu"
        let fits = BandLayout(w, on: .text)
        XCTAssertFalse(fits.runs)
        XCTAssertLessThanOrEqual(Letters.width(w.street) * fits.boxes[.street]!.font, 192)
        // A warning is never left to run past.
        (w.street, w.isNote) = ("Mất tín hiệu GPS", true)
        XCTAssertFalse(BandLayout(w, on: .map).runs)
        look.onMap = []
        XCTAssertNotNil(BandLayout(w, look, on: .map).boxes[.street], "a warning needs no permission")
    }
    func testAcrossTheWristEverythingIsTurnedAsAWhole() throws {
        var look = BandLook()
        for wrist in [BandLook.Wrist.left, .right] {
            look.wrist = wrist
            let layout = BandLayout(words(), look, on: .map)
            func there(_ p: SIMD2<Double>) -> SIMD2<Double> { wrist == .left ? SIMD2(212 - p.y, p.x) : SIMD2(p.y, 520 - p.x) }
            for (piece, box) in layout.boxes {
                let (on, angle) = try XCTUnwrap(layout.onGlass(piece))
                let ends = [there(SIMD2(box.x, box.y)), there(SIMD2(box.x + box.width, box.y + box.height))]
                if angle == 0 {
                    XCTAssertEqual(on.x, min(ends[0].x, ends[1].x), accuracy: 0.001, "\(piece)")
                    XCTAssertEqual(on.y, min(ends[0].y, ends[1].y), accuracy: 0.001, "\(piece)")
                    XCTAssertEqual(on.height, box.width, accuracy: 0.001)
                } else {
                    // Turned around its top left corner, which is where the reader has it.
                    XCTAssertEqual(angle, wrist == .left ? 90 : -90)
                    XCTAssertEqual(on.x, ends[0].x, accuracy: 0.001, "\(piece)")
                    XCTAssertEqual(on.y, ends[0].y, accuracy: 0.001, "\(piece)")
                    XCTAssertEqual(on.width, box.width, accuracy: 0.001)
                }
            }
            let window = try XCTUnwrap(layout.window)
            XCTAssertEqual(window.size, SIMD2(212, 346))
            XCTAssertEqual(window.rider, there(SIMD2(338, 150)))
            XCTAssertEqual(window.tilt, wrist == .left ? 90 : -90)
        }
        XCTAssertEqual(layoutFill(.left), BandLayout.Box(142.5, 196, 5, 80, radius: 2.5))
    }
    private func layoutFill(_ wrist: BandLook.Wrist) -> BandLayout.Box? {
        var look = BandLook(), w = words()
        look.wrist = wrist
        w.done = 50
        let layout = BandLayout(w, look, on: .text)
        guard var box = layout.fill(50) else { return nil }
        // Only the direction is of interest here.
        XCTAssertEqual(box.x, 212 - layout.boxes[.track]!.y - 5)
        box.x = 142.5
        return box
    }
    func testWhatTheRiderMovesStaysOnTheGlass() throws {
        var look = BandLook()
        let before = BandLayout(words(), look, on: .map)
        look.tune(.limit, on: .map, to: BandLook.Tune(x: 30, y: 10, size: 150))
        let after = BandLayout(words(), look, on: .map)
        let a = try XCTUnwrap(before.boxes[.ring]), b = try XCTUnwrap(after.boxes[.ring]), text = try XCTUnwrap(after.boxes[.limit])
        XCTAssertEqual(b.width, a.width * 1.5, accuracy: 0.01)
        XCTAssertEqual(b.x + b.width / 2, a.x + a.width / 2 + 30, accuracy: 0.01)
        XCTAssertEqual(text.x + text.width / 2, b.x + b.width / 2, accuracy: 0.01)
        XCTAssertEqual(text.font, before.boxes[.limit]!.font * 1.5, accuracy: 0.01)
        XCTAssertEqual(after.boxes[.distance], before.boxes[.distance])
        // The clock's tab hangs from the edge, and part of it is always behind it.
        for part in BandLayout.Part.allCases where part != .clock {
            for (x, y) in [(-900, -900), (900, 900)] {
                look.tune(part, on: .map, to: BandLook.Tune(x: x, y: y, size: 160))
                guard let area = BandLayout(words(), look, on: .map).area(of: part) else { continue }
                XCTAssertTrue(area.x >= -0.01 && area.y >= -0.01 && area.x + area.width <= 212.01 && area.y + area.height <= 520.01, "\(part)")
            }
        }
        XCTAssertTrue(look.isTuned(.map))
        XCTAssertFalse(look.isTuned(.text))
        look.untune(.map)
        XCTAssertEqual(look, BandLook())
    }
    func testWhatIsUnderAFinger() throws {
        for wrist in BandLook.Wrist.allCases {
            var look = BandLook()
            look.wrist = wrist
            for face in BandLook.Face.allCases {
                let layout = BandLayout(words(), look, on: face)
                for part in BandLayout.Part.allCases {
                    guard let pieces = layout.parts[part] else { continue }
                    let box = BandLayout.around(pieces.compactMap { layout.boxes[$0] })
                    XCTAssertEqual(layout.part(at: SIMD2(box.x + box.width / 2, box.y + box.height / 2)), part, "\(wrist) \(face)")
                }
            }
            // The middle of the map belongs to nothing.
            XCTAssertNil(BandLayout(words(), look, on: .map).part(at: wrist == .upright ? SIMD2(120, 215) : SIMD2(330, 100)))
        }
    }
    /// From the middle of the round end to the outermost point of a part, as the glass has it: 106 is its edge.
    private func reach(_ layout: BandLayout, _ part: BandLayout.Part) throws -> Double {
        let box = try XCTUnwrap(layout.area(of: part)), x = box.x + box.width / 2, y = box.y + box.height / 2
        func far(_ x: Double, _ y: Double) -> Double { hypot(x - 106, y - min(max(y, 106), 414)) }
        if [.limit, .speed].contains(part), abs(box.width - box.height) < 0.01 { return far(x, y) + box.width / 2 }
        return [box.x, box.x + box.width].flatMap { x in [box.y, box.y + box.height].map { far(x, $0) } }.max()!
    }
    func testTheRoundEndsCutNothingOff() throws {
        // Free to go where there is room.
        var look = BandLook()
        look.tune(.limit, on: .map, to: .init(x: 114, y: 75))
        XCTAssertEqual(BandLayout(words(), look, on: .map).moved[.limit], SIMD2(114, 75))
        // Into the corner: as far as the round edge lets a disc go.
        look.tune(.limit, on: .map, to: .init(x: 300, y: -300))
        var corner = BandLayout(words(), look, on: .map)
        XCTAssertEqual(try reach(corner, .limit), 106, accuracy: 0.05)
        let ring = try XCTUnwrap(corner.boxes[.ring])
        XCTAssertGreaterThan(ring.x + 30, 140)
        XCTAssertLessThan(ring.y + 30, 80)
        // The clock hangs from the edge and does not jump when it only grows.
        look = BandLook()
        look.tune(.clock, on: .map, to: .init(size: 130))
        corner = BandLayout(words(), look, on: .map)
        XCTAssertEqual(corner.moved[.clock], .zero)

        var full = words()
        (full.action, full.trip, full.done, full.then, full.gap) = ("Rẽ trái", "5,1 km · 10:51", 40, "right", "250 m")
        for wrist in BandLook.Wrist.allCases {
            for face in BandLook.Face.allCases {
                for part in BandLayout.Part.allCases {
                    for size in [80, 100, 140] {
                        look = BandLook()
                        look.wrist = wrist
                        guard BandLayout(full, look, on: face).parts[part] != nil else { continue }
                        look.tune(part, on: face, to: .init(size: size))
                        let usual = try reach(BandLayout(full, look, on: face), part)
                        for (x, y) in [(-1, 0), (-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1)] {
                            for way in [3, 40, 700] {
                                let tune = BandLook.Tune(x: x * way, y: y * way, size: size)
                                look.tune(part, on: face, to: tune)
                                let layout = BandLayout(full, look, on: face), what = "\(wrist) \(face) \(part) \(tune)"
                                XCTAssertLessThan(try reach(layout, part), max(106, usual) + 0.1, what)
                                // What is written down for next time leaves it where it is.
                                let moved = try XCTUnwrap(layout.moved[part])
                                look.tune(part, on: face, to: .init(x: Int(moved.x.rounded()), y: Int(moved.y.rounded()), size: size))
                                let again = BandLayout(full, look, on: face).moved[part] ?? .zero
                                XCTAssertLessThan(hypot(again.x - moved.x, again.y - moved.y), 1.8, what)
                            }
                        }
                    }
                }
            }
        }
    }
    func testNumbersForThePage() {
        let f = BandLayout(words(), on: .map).fields
        XCTAssertEqual(f["ring"], .list([12, 47, 60, 60, 0, 30, 7]))
        XCTAssertEqual(f["win"], .list([0, 0, 212, 413]))
        XCTAssertEqual(f["at"], .list([106, 329]))
        XCTAssertNil(f["tilt"])
        XCTAssertNotNil(f["flash"])
        XCTAssertNil(BandLayout(words(), on: .text).fields["win"])
    }
}
