@testable import BandMap
import BandLink
import NavCore
import XCTest

final class MapTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let center = Coord(10.7725, 106.698)

    // MARK: Frame and cells

    func testNorthIsUp() {
        let frame = MapFrame(zoom: 150)
        let a = frame.point(center), b = frame.point(Geo.move(center, bearing: 0, meters: 100)), c = frame.point(Geo.move(center, bearing: 90, meters: 100))
        let pixels = 100 / frame.metersPerPixel(at: center.lat)
        XCTAssertEqual(b.x, a.x, accuracy: 0.5)
        XCTAssertEqual(b.y, a.y - pixels, accuracy: 0.5)
        XCTAssertEqual(c.x, a.x + pixels, accuracy: 0.5)
        XCTAssertEqual(c.y, a.y, accuracy: 0.5)
    }
    /// What the rider sees across the glass, against the 164 m that G Navigation shows in town.
    func testScale() {
        XCTAssertEqual(MapFrame(zoom: 150).metersPerPixel(at: 10.77), 2.346, accuracy: 0.001)
        XCTAssertEqual(MapFrame(zoom: 166).metersPerPixel(at: 10.77) * 212, 164, accuracy: 0.5)
    }
    func testFlatUndoesPoint() {
        let frame = MapFrame(zoom: 166)
        let back = frame.flat(frame.point(center)), flat = MapFrame.flat(center)
        XCTAssertEqual(back.x, flat.x, accuracy: 1e-12)
        XCTAssertEqual(back.y, flat.y, accuracy: 1e-12)
    }
    func testTilesOfACell() {
        let frame = MapFrame(zoom: 150), p = frame.point(center)
        let cell = MapCell(frame: frame, column: Int(p.x) / 256, row: Int(p.y) / 256)
        XCTAssertTrue(cell.tiles.contains(.init(zoom: 14, x: 13047, y: 7698)))
        XCTAssertLessThanOrEqual(cell.tiles.count, 4)
    }
    func testTheOutlineCoversTheGlassHoweverItIsTurned() {
        let frame = MapFrame(zoom: 166)
        var most = 0
        for wrist in BandLook.Wrist.allCases {
            var look = BandLook()
            look.wrist = wrist
            let window = BandLayout.window(look, isRoute: true)
            for heading in stride(from: 0.0, to: 360, by: 5) {
                for shift in [SIMD2(0.0, 0), SIMD2(70, 190), SIMD2(130, 30), SIMD2(200, 255)] {
                    let at = frame.point(center) + shift
                    let cells = Set(Outline(at, heading: heading, window: window).cells(frame, turn: 0))
                    most = max(most, cells.count)
                    let h = heading * .pi / 180
                    for x in stride(from: 0.0, through: 1, by: 0.1) {
                        for y in stride(from: 0.0, through: 1, by: 0.05) {
                            // From the glass back to the map.
                            let d = window.origin + window.size * SIMD2(x, y) - window.rider
                            let p = (at + SIMD2(d.x * cos(h) - d.y * sin(h), d.x * sin(h) + d.y * cos(h))) / 256
                            XCTAssertTrue(cells.contains(MapCell(frame: frame, column: Int(p.x.rounded(.down)), row: Int(p.y.rounded(.down)))), "\(wrist) \(heading) \(x) \(y)")
                        }
                    }
                }
            }
        }
        // The page keeps every visible picture unpacked, 260 KB each.
        XCTAssertLessThanOrEqual(most, 8)
        // Not more than needed: straight up, the glass touches at most two columns and four rows.
        XCTAssertLessThanOrEqual(Outline(frame.point(center), heading: 0).cells(frame, turn: 0).count, 8)
    }

    func testPicturesMayBeTurnedAlready() {
        for up in [0, 1, 372, 900, 1805, 3599] {
            let frame = MapFrame(zoom: 166, up: up, middle: MapFrame.flat(center)), here = frame.point(center), way = Double(up) / 10
            // The place given lies in the middle of a picture, and that way is up.
            XCTAssertEqual(here.x, 128, accuracy: 0.51)
            XCTAssertEqual(here.y, 128, accuracy: 0.51)
            let ahead = frame.point(Geo.move(center, bearing: way, meters: 100)), right = frame.point(Geo.move(center, bearing: way + 90, meters: 100))
            let pixels = 100 / frame.metersPerPixel(at: center.lat)
            XCTAssertEqual(ahead.x, here.x, accuracy: 0.5)
            XCTAssertEqual(ahead.y, here.y - pixels, accuracy: 0.5)
            XCTAssertEqual(right.x, here.x + pixels, accuracy: 0.5)
            XCTAssertEqual(right.y, here.y, accuracy: 0.5)
            let back = frame.flat(here), flat = MapFrame.flat(center)
            XCTAssertEqual(back.x, flat.x, accuracy: 1e-12)
            XCTAssertEqual(back.y, flat.y, accuracy: 1e-12)
            for column in -9...9 {
                let cell = MapCell(frame: frame, column: column, row: -column)
                for x in stride(from: 0.0, through: 255, by: 51) {
                    for y in stride(from: 0.0, through: 255, by: 51) {
                        let there = frame.flat(cell.origin + SIMD2(x, y)) * 16384
                        XCTAssertTrue(cell.tiles.contains(.init(zoom: 14, x: Int(there.x), y: Int(there.y))))
                    }
                }
            }
        }
        // The other ways of saying it.
        XCTAssertEqual(MapFrame(zoom: 166, up: -900, middle: .zero), MapFrame(zoom: 166, up: 2700, middle: .zero))
        XCTAssertEqual(MapFrame(zoom: 166).up, 0)
    }
    /// Straight stretches: long enough, straight indeed, and one column of pictures covers the glass there.
    func testStraightStretches() throws {
        let route = try route()
        XCTAssertEqual(route.legs[0].from, 0)
        for (a, b) in zip(route.legs, route.legs.dropFirst()) { XCTAssertLessThan(a.from, b.from) }
        var length = 0.0, columns = 0, looks = 0
        for leg in route.legs {
            let part = try XCTUnwrap(leg.straight), frame = MapFrame(zoom: 166, up: leg.up, middle: leg.middle)
            length += part.upperBound - part.lowerBound
            XCTAssertGreaterThanOrEqual(part.upperBound - part.lowerBound, 250)
            for meters in stride(from: part.lowerBound, through: part.upperBound, by: 20) {
                XCTAssertEqual(route.heading(at: meters), Double(leg.up) / 10)
                XCTAssertLessThan(Geo.headingGap(route.route.way(at: meters), Double(leg.up) / 10), 16)
                let here = route.route.position(at: meters).0
                let cells = Outline(frame.point(here), heading: 0).cells(frame, turn: 0)
                XCTAssertLessThanOrEqual(cells.count, 6)
                columns += Set(cells.map(\.column)).count
                looks += 1
            }
        }
        XCTAssertGreaterThan(length, route.route.length / 2)
        XCTAssertLessThan(Double(columns) / Double(looks), 1.2)
        // Nothing of the kind when it is not wanted.
        let plain = MapRoute(route.route, isTurned: false)
        XCTAssertEqual(plain.legs.count, 1)
        XCTAssertNil(plain.legs[0].straight)
    }
    /// The same land, whichever way the pictures are turned.
    func testTurnedPicturesShowTheSameMap() throws {
        let (tile, place, route) = try sample()
        let map = MapRoute(route), here = route.position(at: 640).0
        var look = BandLook()
        look.names = false
        let painter = MapPainter(look), tiles = [place: tile]
        /// Colours around a place, some metres away from it.
        func colors(_ frame: MapFrame) -> [UInt8] {
            var drawn: [MapCell: [UInt8]] = [:]
            return stride(from: 0.0, to: 360, by: 5).flatMap { angle in
                [12.0, 30, 55, 80].map { meters in
                    let p = frame.point(Geo.move(here, bearing: angle, meters: meters))
                    let cell = MapCell(frame: frame, column: Int((p.x / 256).rounded(.down)), row: Int((p.y / 256).rounded(.down)))
                    let pixels = drawn[cell] ?? painter.pixels(cell, tiles: tiles, route: map)
                    drawn[cell] = pixels
                    let q = p - cell.origin
                    let i = (Int(q.y * 256 / 258) + 1) * 256 + Int(q.x * 256 / 258) + 1
                    return pixels[min(i, pixels.count - 1)]
                }
            }
        }
        let north = colors(MapFrame(zoom: 166))
        XCTAssertGreaterThan(Set(north).count, 4)
        for up in [372, 900, 2230] {
            let turned = colors(MapFrame(zoom: 166, up: up, middle: MapFrame.flat(here)))
            // Edges are smoothed, and may fall on the next colour.
            let other = zip(north, turned).filter { $0 != $1 }.count
            XCTAssertLessThan(other, north.count / 8, "\(up): \(other) of \(north.count) places have another colour")
        }
    }

    // MARK: Zoom and direction

    func testZoomBySpeed() {
        func zoom(_ kph: [Double], _ like: BandLook.Zoom = .standard, automatic: Bool = true) -> Int {
            var zoom = MapZoom(like, isAutomatic: automatic)
            for v in kph { zoom.update(speed: v / 3.6) }
            return zoom.value
        }
        XCTAssertEqual([0, 30, 59, 62, 80, 90].map { zoom([$0]) }, [166, 166, 166, 156, 156, 150])
        XCTAssertEqual([30, 62, 90].map { zoom([$0], .wide) }, [160, 150, 150])
        XCTAssertEqual([30, 62, 90].map { zoom([$0], .close) }, [172, 162, 152])
        // Nothing changes between 40 and 60, nor between 65 and 85.
        XCTAssertEqual(zoom([62, 45]), 156)
        XCTAssertEqual(zoom([62, 45, 39, 45]), 166)
        XCTAssertEqual(zoom([90, 70]), 150)
        XCTAssertEqual(zoom([90, 60, 70]), 156)
        XCTAssertEqual(zoom([90, 20]), 166)
        XCTAssertEqual(zoom([90], .close, automatic: false), 172)
        // A ride through town, from light to light, keeps one map.
        var town = MapZoom()
        for v in [0.0, 20, 38, 47, 50, 33, 12, 41, 49, 36, 51, 28] {
            town.update(speed: v / 3.6)
            XCTAssertEqual(town.value, 166)
        }
    }
    func testNamesTurnOnlyAfterARealTurn() {
        XCTAssertEqual(MapPlanner.turn(nil, 10), 0)
        XCTAssertEqual(MapPlanner.turn(nil, 350), 0)
        XCTAssertEqual(MapPlanner.turn(nil, 100), 2)
        XCTAssertEqual(MapPlanner.turn(0, 45), 0)
        XCTAssertEqual(MapPlanner.turn(0, 315), 0)
        XCTAssertEqual(MapPlanner.turn(0, 60), 1)
        XCTAssertEqual(MapPlanner.turn(1, 350), 0)
        XCTAssertEqual(MapPlanner.turn(0, 180), 4)
        // In the middle of a right-angled bend: straight to what will be right after it.
        XCTAssertEqual(MapPlanner.turn(0, 55, soon: 92), 2)
        XCTAssertEqual(MapPlanner.turn(0, 55, soon: 200), 1)
    }

    // MARK: Plan

    private func route() throws -> MapRoute {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/stops", withExtension: "json"))
        return MapRoute(try Route.parse(Data(contentsOf: url))[0])
    }
    private func rider(_ route: MapRoute, at meters: Double, speed: Double = 9) -> MapRider {
        let next = route.route.maneuvers.first { $0.at > meters }
        return MapRider(coord: route.route.position(at: meters).0, heading: MapPlanner.heading(route.route, meters), speed: speed,
                        along: meters, toNext: next.map { $0.at - meters })
    }
    /// The pictures under the glass, for a rider at `meters`.
    private func glass(_ plan: MapPlan, _ route: MapRoute, _ meters: Double, speed: Double = 9) -> Set<MapCell> {
        Set(outline(plan.frame, route.route.position(at: meters).0, route.heading(at: meters, speed: speed)).cells(plan.frame, turn: 0))
    }
    /// `heading`: from north, whichever way the pictures are turned.
    private func outline(_ frame: MapFrame, _ at: Coord, _ heading: Double, room: Double = 0) -> Outline {
        Outline(frame.point(at), heading: heading - Double(frame.up) / 10, room: room)
    }
    func testPlanCoversTheGlassAndLooksAhead() throws {
        let route = try route()
        var planner = MapPlanner()
        for meters in stride(from: 0, to: route.route.length, by: 40) {
            let plan = planner.plan(rider(route, at: meters), route: route)
            XCTAssertEqual(plan.frame.zoom, 166)
            XCTAssertLessThanOrEqual(plan.now.count, 9)
            XCTAssertLessThanOrEqual(plan.now.count + plan.soon.count, MapPlanner.most)
            XCTAssertEqual(Set(plan.now + plan.soon).count, plan.now.count + plan.soon.count)
            XCTAssertEqual(Set(plan.now.map(\.place)), glass(plan, route, meters))
        }
    }
    /// The ride never reaches a place whose picture was not ordered some seconds before.
    func testNothingComesAsASurprise() throws {
        let route = try route()
        for speed in [6.0, 9, 12] {
            var planner = MapPlanner(), ordered: [Set<MapCell>] = [], late = 0, seconds = 0
            for meters in stride(from: 0, to: route.route.length - 30, by: speed) {
                let plan = planner.plan(rider(route, at: meters, speed: speed), route: route)
                ordered.append(Set((plan.now + plan.soon).map(\.place)))
                seconds += 1
                if ordered.count > 4, !glass(plan, route, meters, speed: speed).isSubset(of: ordered[ordered.count - 5]) { late += 1 }
            }
            XCTAssertLessThanOrEqual(late, seconds / 100, "at \(speed) m/s")
        }
    }
    /// Hanging up a picture holds the Band up for longer than anything else. What has been taken down stays down.
    func testNoPictureComesBack() throws {
        for isTurned in [false, true] {
            let route = MapRoute(try route().route, isTurned: isTurned)
            for speed in [6.0, 9, 12] {
                var planner = MapPlanner(), hung: Set<MapCell> = [], gone: Set<MapCell> = [], back = 0, seconds = 0, meters = 0.0
                while meters < route.route.length {
                    // Nobody rides evenly.
                    let v = speed + 1.5 * sin(Double(seconds) / 3)
                    let plan = planner.plan(rider(route, at: meters, speed: v), route: route)
                    var places: Set<MapCell> = []
                    let up = Set((plan.now + plan.soon).filter { $0.frame == plan.frame && places.insert($0.place).inserted }.prefix(MapFeed.slots))
                    back += up.subtracting(hung).intersection(gone).count
                    gone.formUnion(hung.subtracting(up))
                    hung = up
                    seconds += 1
                    meters += v
                }
                // Only where the ride itself turns one way and then the other.
                XCTAssertLessThanOrEqual(back, seconds / 10, "\(back) in \(seconds) s at \(speed) m/s, turned: \(isTurned)")
            }
        }
    }
    /// Pictures that can wait do so while the map turns, and come less often to a Band that draws slowly. No place under the glass stays empty for that.
    func testPicturesWaitForTheBand() throws {
        let route = try route(), speed = 8.0
        for draw in [80, 300, 900] {
            var planner = MapPlanner(), feed = MapFeed(), have: [String] = [], writing: [(name: String, done: Double)] = [], starts: [Double] = [], sent: [String: Int] = [:]
            var turning = false, bare = 0, seconds = 0.0
            func name(_ c: MapCell) -> String { "\(c.frame.up)/\(c.frame.corner)/\(c.column)/\(c.row)/\(c.turn)" }
            feed.draw = draw
            while seconds * speed < route.route.length {
                let rider = rider(route, at: seconds * speed, speed: speed), plan = planner.plan(rider, route: route)
                feed.update(plan, name: name)
                while let next = feed.missing() { feed.drawn(next.name, Bytes(repeating: 7, count: 4000)) }
                let waiting = Set((plan.now + plan.soon).dropFirst(plan.now.count + plan.near).map(name))
                for part in stride(from: seconds, to: seconds + 1, by: 0.25) {
                    have += writing.filter { $0.done <= part }.map(\.name)
                    writing.removeAll { $0.done <= part }
                    feed.receipt(have)
                    let set = feed.show(rider, route: route, now: t0 + part)
                    var pos = feed.pos(rider, route: route)
                    if case .table(let p)? = set?["pos"] { pos = p }
                    if let pos, case .int(let a)? = pos["a"], case .list(let to)? = pos["to"] {
                        turning = to.contains { if case .list(let p) = $0, case .int(let b) = p[2] { return Geo.headingGap(Double(a), Double(b)) > MapFeed.turn } else { return false } }
                    }
                    for _ in 0..<3 {
                        guard let piece = feed.next(t0 + part), case .text(let id)? = piece["id"], case .int(let i)? = piece["i"], case .int(let n)? = piece["n"] else { break }
                        if i == 0, waiting.contains(id) {
                            XCTAssertFalse(turning, "\(id) at \(part) s")
                            starts.append(part)
                        }
                        guard i == n - 1 else { continue }
                        sent[id, default: 0] += 1
                        writing.append((id, max(writing.last?.done ?? part, part) + 0.6))
                    }
                }
                if seconds > 15, !Set(plan.now.map(\.place)).isSubset(of: Set((plan.now + plan.soon).filter { have.contains(name($0)) }.map(\.place))) { bare += 1 }
                seconds += 1
            }
            XCTAssertEqual(sent.values.max(), 1)
            let gaps = zip(starts, starts.dropFirst()).map { $1 - $0 }
            XCTAssertGreaterThanOrEqual(gaps.min() ?? 0, min(max(1, Double(draw) / 100), 6) - 0.5)
            XCTAssertLessThan(Double(bare), seconds / 40, "\(bare) of \(seconds) s, \(draw) ms")
        }
    }
    func testStandingRiderGetsTheSurroundings() throws {
        let route = try route()
        var planner = MapPlanner()
        let still = planner.plan(rider(route, at: 500, speed: 0), route: route)
        let around = Set(outline(still.frame, route.route.position(at: 500).0, route.heading(at: 500), room: 40).cells(still.frame, turn: 0))
        XCTAssertTrue(around.isSubset(of: Set((still.now + still.soon).map(\.place))))
    }
    func testPlanWithoutARoute() {
        var planner = MapPlanner()
        let plan = planner.plan(MapRider(coord: center, heading: 92, speed: 10), route: nil)
        XCTAssertEqual(plan.frame, MapFrame(zoom: 166))
        XCTAssertEqual(Set(plan.now.map(\.turn)), [2])
        // What the glass shows when the ride goes on for some seconds, or bends a little.
        for (heading, meters) in [(92.0, 90.0), (102, 0), (82, 0)] {
            let there = Outline(plan.frame.point(Geo.move(center, bearing: 92, meters: meters)), heading: heading).cells(plan.frame, turn: 2)
            XCTAssertTrue(Set(there).isSubset(of: plan.now + plan.soon))
        }
    }
    func testAFingerPullsTheMapAway() throws {
        let route = try route()
        var planner = MapPlanner()
        let rider = rider(route, at: 500), home = planner.plan(rider, route: route)
        let away = Geo.move(rider.coord, bearing: 90, meters: 600), spot = MapSpot(flat: MapFrame.flat(away), heading: 30)
        // The zoom waits until the finger has let go, whatever the speed.
        var fast = rider
        fast.speed = 25
        let plan = planner.plan(fast, route: route, looking: spot)
        XCTAssertEqual(plan.frame, home.frame)
        let seen = outline(plan.frame, away, 30).cells(plan.frame, turn: 0)
        XCTAssertTrue(Set(seen).isSubset(of: Set(plan.now.map(\.place))))
        XCTAssertLessThanOrEqual(plan.now.count, MapFeed.slots)
        XCTAssertEqual(planner.plan(fast, route: route).frame.zoom, 150)
    }

    func testTilesAlongTheRouteCoverEveryPlan() throws {
        let route = try route()
        let tiles = Set(route.tiles(from: 0, to: .infinity))
        XCTAssertLessThan(tiles.count, 25)
        for speed in [9.0, 25] {
            var planner = MapPlanner()
            for meters in stride(from: 0, to: route.route.length, by: 60) {
                let plan = planner.plan(rider(route, at: meters, speed: speed), route: route)
                XCTAssertTrue(Set(plan.now.flatMap(\.tiles)).isSubset(of: tiles))
            }
        }
    }

    // MARK: Streets

    /// The sample that the iPhone app draws its preview from; test.sh mounts only Core, so a copy lies here.
    private func sample() throws -> (VectorTile, VectorTile.Place, Route) {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/sample", withExtension: "pbf"))
        let tile = try XCTUnwrap(VectorTile(Bytes(Data(contentsOf: url))))
        let route = try Route.parse(Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "Fixtures/sample", withExtension: "json"))))[0]
        let place = VectorTile.Place(zoom: 14, x: 13047, y: 7698)
        XCTAssertEqual(VectorTile.Place(at: route.points[0]), place)
        return (tile, place, route)
    }
    func testNameOfTheStreetUnderTheWheels() throws {
        let (tile, _, route) = try sample()
        var right = 0, wrong = 0
        for (m, next) in zip(route.maneuvers, route.maneuvers.dropFirst()) where !m.street.isEmpty && !m.street.hasPrefix("Hẻm") {
            // Not right at the corners, where either street would do.
            for meters in stride(from: m.at + 20, to: next.at - 20, by: 25) {
                let here = Geo.move(route.position(at: meters).0, bearing: 70, meters: 4)
                let found = tile.street(at: here, heading: MapPlanner.heading(route, meters)) ?? ""
                if found == m.street { right += 1 } else { wrong += 1 }
            }
        }
        XCTAssertGreaterThan(right, 50)
        XCTAssertLessThanOrEqual(wrong, right / 20, "\(wrong) of \(right + wrong) names are wrong")
    }

    // MARK: Names on the map

    func testLettersCoverVietnamese() throws {
        let letters = try XCTUnwrap(Letters.shared)
        for vowel in "aăâeêioôơuưy" {
            for tone in ["", "\u{300}", "\u{301}", "\u{303}", "\u{309}", "\u{323}"] {
                XCTAssertNotNil(letters.write(String(vowel) + tone), "\(vowel)\(tone)")
                XCTAssertNotNil(letters.write((String(vowel) + tone).uppercased()), "\(vowel)\(tone)")
            }
        }
        XCTAssertNotNil(letters.write("Đường 3 Tháng 2, Quốc lộ 1A - ĐT.743 (12/3)"))
        XCTAssertNil(letters.write("三沙市"))
        XCTAssertNil(letters.write(""))
        XCTAssertNil(Letters([5, 0, 65, 0]))
    }
    func testNamesHaveRoomAndLeaveTheRouteFree() throws {
        let (tile, place, route) = try sample()
        let map = MapRoute(route)
        func far(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
            let d = b - a, square = (d * d).sum(), t = square > 0 ? min(max(((p - a) * d).sum() / square, 0), 1) : 0
            let v = p - a - d * t
            return (v * v).sum().squareRoot()
        }
        XCTAssertEqual(MapNames.distance(SIMD2(0, 0), SIMD2(10, 10), SIMD2(0, 10), SIMD2(10, 0)), 0)
        XCTAssertEqual(MapNames.distance(SIMD2(0, 0), SIMD2(10, 0), SIMD2(12, -5), SIMD2(12, 5)), 2)
        XCTAssertEqual(MapNames.distance(SIMD2(0, 0), SIMD2(10, 0), SIMD2(0, 3), SIMD2(10, 3)), 3)
        for zoom in [150, 156, 166, 172] {
            let frame = MapFrame(zoom: zoom), names = MapNames.place(tile, place, frame, map)
            XCTAssertGreaterThan(names.count, 20, "\(frame)")
            let ends = names.map { n in (n.middle - SIMD2<Double>(n.along * n.half), n.middle + SIMD2<Double>(n.along * n.half)) }
            let line = map.points.map(frame.point)
            var apart = Double.infinity, off = Double.infinity
            for (i, a) in ends.enumerated() {
                for t in stride(from: 0.0, through: 1, by: 0.05) {
                    let p = a.0 + (a.1 - a.0) * t
                    for b in ends[..<i] { apart = min(apart, far(p, b.0, b.1)) }
                    for (s, e) in zip(line, line.dropFirst()) { off = min(off, far(p, s, e)) }
                }
            }
            // Letters of 21.5 pixels reach 13 to each side, the route 8.5.
            XCTAssertGreaterThan(apart, 25.8, "\(frame)")
            XCTAssertGreaterThan(off, 21.4, "\(frame)")
        }
        // Nothing to write on: no names, and no trouble.
        XCTAssertTrue(MapNames.place(try XCTUnwrap(VectorTile([])), place, MapFrame(zoom: 166), nil).isEmpty)
    }
    func testNamesAreReadTheRightWayRound() {
        for turn in 0..<8 {
            for angle in stride(from: 0.0, to: 360, by: 5) {
                let a = angle * .pi / 180
                let name = PlacedName(text: "", size: 20, middle: .zero, along: SIMD2(Float(cos(a)), Float(sin(a))), half: 50).upright(turn)
                // On the glass, with `turn` pointing up.
                let h = Double(turn) * .pi / 4, v = SIMD2<Double>(name.along)
                let x = v.x * cos(h) + v.y * sin(h), y = v.y * cos(h) - v.x * sin(h)
                XCTAssertTrue(x > 0.37 || abs(x) < 0.39 && y < 0, "turn \(turn), street at \(angle)")
            }
        }
    }
    /// After a turn only pictures on which a name changes its way round are sent again.
    func testATurnKeepsMostPictures() throws {
        let (tile, place, route) = try sample()
        let map = MapRoute(route), painter = MapPainter(), frame = MapFrame(zoom: 166)
        let cells = Outline(frame.point(route.position(at: 640).0), heading: 0).cells(frame, turn: 0)
        func names(_ turn: Int) -> [String] {
            cells.map { painter.name(MapCell(frame: frame, column: $0.column, row: $0.row, turn: turn), tiles: [place: tile], route: map) }
        }
        let kept = (0..<8).map { t in zip(names(t), names((t + 1) & 7)).filter { $0 == $1 }.count }
        XCTAssertGreaterThan(kept.reduce(0, +), cells.count * 8 / 3, "\(kept) of \(cells.count)")
    }
    func testNamesAreAChoice() throws {
        let (tile, place, route) = try sample()
        let map = MapRoute(route), here = route.position(at: 640).0
        var planner = MapPlanner()
        let plan = planner.plan(MapRider(coord: here, heading: 0, speed: 8), route: map)
        let cell = try XCTUnwrap(plan.now.first { !MapNames().names(in: $0, tiles: [place: tile], route: map).isEmpty })
        var look = BandLook()
        let with = MapPainter(look)
        look.names = false
        let without = MapPainter(look)
        XCTAssertNotEqual(with.name(cell, tiles: [place: tile], route: map), without.name(cell, tiles: [place: tile], route: map))
        XCTAssertNotEqual(with.paint(cell, tiles: [place: tile], route: map), without.paint(cell, tiles: [place: tile], route: map))
        look.names = true
        look.sharpness = .economy
        XCTAssertFalse(look.canWrite)
    }

    // MARK: Feed

    /// The page on the Band: keeps files and shows what it is told.
    private struct Page {
        var have: [String] = [], pieces: [String: [[String: WireValue]]] = [:], shown: [String] = []
        mutating func take(_ message: [String: WireValue]) {
            guard case .text(let kind)? = message["k"] else { return XCTFail("no kind") }
            if kind == "tile", case .text(let id)? = message["id"], case .int(let n)? = message["n"] {
                pieces[id, default: []].append(message)
                if pieces[id]?.count == n { have.append(id) }
            } else if kind == "set", case .list(let cells)? = message["cells"] {
                shown = cells.compactMap { if case .list(let c) = $0, case .text(let id) = c[0] { return id } else { return nil } }
            }
        }
    }
    func testFeedShowsOnlyWhatHasArrived() throws {
        let route = try route()
        var planner = MapPlanner(), feed = MapFeed(), page = Page()
        let rider = rider(route, at: 500)
        let plan = planner.plan(rider, route: route)
        feed.update(plan) { "\($0.frame.up)/\($0.column)/\($0.row)/\($0.turn)" }
        XCTAssertNil(feed.next(t0))
        XCTAssertNil(feed.pos(rider, route: route))
        var drawn = 0
        while let (cell, name) = feed.missing() {
            if drawn < plan.now.count { XCTAssertEqual(cell, plan.now[drawn]) }
            feed.drawn(name, Bytes(repeating: UInt8(drawn), count: 5000))
            drawn += 1
        }
        XCTAssertEqual(drawn, plan.now.count + plan.soon.count)
        var seconds = 0.0
        while page.have.count < drawn, seconds < 200 {
            seconds += 0.5
            guard let message = feed.next(t0 + seconds) else { continue }
            let before = page.have.count
            page.take(message)
            if page.have.count > before { feed.receipt(page.have) }
            if let set = feed.show(rider, route: route, now: t0) {
                XCTAssertGreaterThanOrEqual(page.have.count, plan.now.count)
                page.take(set)
                XCTAssertTrue(Set(page.shown).isSubset(of: page.have))
            }
        }
        XCTAssertEqual(page.have.count, drawn)
        XCTAssertEqual(page.pieces.values.first?.count, 5)
        XCTAssertNotNil(page.pieces.values.first?[0]["x"])
        XCTAssertTrue(feed.isShowing)
        XCTAssertNil(feed.pos(rider, route: route), "the set carried this position already")
        XCTAssertNotNil(feed.pos(self.rider(route, at: 520), route: route))
        // The page opens again and still has its files.
        feed.restart(have: page.have)
        XCTAssertNil(feed.next(t0))
        XCTAssertNotNil(feed.show(rider, route: route, now: t0))
    }
    /// What the page does: watch/src/common/map.js.
    private func unpack(_ piece: [String: WireValue]) -> Bytes? {
        guard case .text(let d)? = piece["d"], case .text(let x)? = piece["x"], case .int(let count)? = piece["s"] else { return nil }
        var words = Array(d.utf16)
        guard words.count == count, words.allSatisfy({ $0 >= 256 && $0 != 0xFFFD }) else { return nil }
        let extra = Array(x.utf16)
        for i in stride(from: 0, to: extra.count, by: 2) { words[Int(extra[i]) - 256] = extra[i + 1] ^ 0x8000 }
        return words.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }
    }
    func testEveryPairOfBytesSurvivesTheWay() throws {
        let all: Bytes = (0...65535).flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }
        var wire = RideWire(), back = Bytes()
        for piece in Parcel.wide(all) {
            // Through the same text the Band gets.
            let bytes = wire.message(.map, piece)
            XCTAssertLessThan(bytes.count, 7100)
            XCTAssertFalse(bytes.contains(0))
            let message = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any])
            let p = try XCTUnwrap(message["p"] as? [String: Any])
            back += try XCTUnwrap(unpack(["d": .text(p["d"] as? String ?? ""), "x": .text(p["x"] as? String ?? ""), "s": .int(p["s"] as? Int ?? 0)]))
        }
        XCTAssertEqual(back, all)
        // An odd number of bytes gets one more at the end, which no reader of PNG minds.
        XCTAssertEqual(unpack(Parcel.wide([1, 2, 3])[0]), [1, 2, 3, 0])
        // As the page's own test packs it: watch/test/map.test.mjs.
        XCTAssertEqual(Parcel.wide([0x89, 0x50, 5, 0, 0, 0xD9])[0], ["d": "\u{5089}\u{100}\u{100}", "x": "\u{101}\u{8005}\u{102}\u{5900}", "s": 3])
        let picture = Bytes((0..<3400).map { UInt8(truncatingIfNeeded: $0 &* $0 &* 31 &+ $0 >> 4) })
        XCTAssertLessThan(Parcel.wide(picture).map { wire.message(.map, $0).count }.max() ?? 0, 1800)
    }
    func testGoesBackToBase64() throws {
        let route = try route()
        var planner = MapPlanner(), feed = MapFeed()
        let plan = planner.plan(rider(route, at: 500), route: route)
        feed.update(plan) { "\($0.frame.up)/\($0.column)/\($0.row)" }
        let first = try XCTUnwrap(feed.missing())
        feed.drawn(first.name, Bytes(repeating: 7, count: 5000))
        XCTAssertNotNil(feed.next(t0)?["x"])
        // The page says that the pieces came damaged: the picture is drawn and sent again.
        feed.receipt([], plain: true)
        XCTAssertNil(feed.next(t0))
        XCTAssertEqual(feed.missing()?.name, first.name)
        feed.drawn(first.name, Bytes(repeating: 7, count: 5000))
        let piece = try XCTUnwrap(feed.next(t0))
        XCTAssertNil(piece["x"])
        XCTAssertEqual(piece["n"], .int(5))
        // An app on the Band from before version 4 knows nothing else.
        var old = MapFeed()
        old.restart(have: [], wide: false)
        old.update(plan) { "\($0.frame.up)/\($0.column)/\($0.row)" }
        old.drawn(first.name, Bytes(repeating: 7, count: 5000))
        XCTAssertNil(try XCTUnwrap(old.next(t0))["x"])
    }
    func testNewRouteKeepsOldPicturesUntilNewOnesArrive() throws {
        let route = try route()
        var planner = MapPlanner(), feed = MapFeed()
        let rider = rider(route, at: 500)
        let plan = planner.plan(rider, route: route)
        feed.update(plan) { "a\($0.frame.up)/\($0.column)/\($0.row)" }
        let old = (plan.now + plan.soon).map { "a\($0.frame.up)/\($0.column)/\($0.row)" }
        feed.receipt(old)
        XCTAssertNotNil(feed.show(rider, route: route, now: t0))
        feed.update(plan) { "b\($0.frame.up)/\($0.column)/\($0.row)" }
        XCTAssertNil(feed.show(rider, route: route, now: t0 + 1))
        feed.receipt(old + ["b\(plan.now[0].frame.up)/\(plan.now[0].column)/\(plan.now[0].row)"])
        guard case .list(let cells)? = feed.show(rider, route: route, now: t0 + 2)?["cells"] else { return XCTFail("no set") }
        let names = cells.map { c -> String in if case .list(let l) = c, case .text(let s) = l[0] { return s } else { return "" } }
        XCTAssertEqual(names.filter { $0.hasPrefix("b") }.count, 1)
        // Those of the next stretch wait until the ride gets there.
        XCTAssertEqual(names.count, min(Set((plan.now + plan.soon).filter { $0.frame == plan.frame }.map(\.place)).count, MapFeed.slots))
    }

    // MARK: Another route on the way

    /// The rider has gone straight on where the sample route turns, 806 m from its start, and gets a new route there.
    private func turnedOff() throws -> (old: MapRoute, new: MapRoute, tiles: [VectorTile.Place: VectorTile]) {
        let (tile, place, route) = try sample()
        let other = try Route.parse(Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "Fixtures/turned-off", withExtension: "json"))))[0]
        let old = MapRoute(route)
        return (old, MapRoute(other, after: old), [place: tile])
    }
    private func names(_ set: [String: WireValue]?) -> [String] {
        guard case .list(let cells)? = set?["cells"] else { return [] }
        return cells.compactMap { if case .list(let c) = $0, case .text(let id) = c[0] { return id } else { return nil } }
    }
    func testASketchIsSmallAndShowsTheRoute() throws {
        let (_, new, tiles) = try turnedOff()
        var planner = MapPlanner()
        let painter = MapPainter()
        for cell in planner.plan(rider(new, at: 60), route: new).now where !new.lines(in: cell).isEmpty {
            let whole = try XCTUnwrap(painter.paint(cell, tiles: tiles, route: new)), sketch = try XCTUnwrap(painter.paint(cell, tiles: tiles, route: new, isSketch: true))
            XCTAssertLessThan(sketch.count * 5, whole.count * 2)
            XCTAssertLessThanOrEqual(Parcel.wide(sketch).count, 2)
            // As much of the route on it, for its size.
            let blue = UInt8(try XCTUnwrap(Palette(.dark, route: BandLook().route.hex, arrow: BandLook().arrow.hex).colors.firstIndex(of: SIMD3(Float(BandLook().route.hex >> 16 & 255), Float(BandLook().route.hex >> 8 & 255), Float(BandLook().route.hex & 255)))))
            func share(_ side: Int) -> Double { Double(painter.pixels(cell, tiles: tiles, route: new, side: side).filter { $0 == blue }.count) / Double(side * side) }
            XCTAssertEqual(share(MapPainter.coarse), share(256), accuracy: 0.02)
        }
        XCTAssertTrue(painter.sketches)
        var look = BandLook()
        look.sharpness = .medium
        XCTAssertFalse(MapPainter(look).sketches)
    }
    /// The first letters of a name tell whether a square shows anything of the route: such squares go first after a change of route.
    func testNameTellsWhereTheRouteIs() throws {
        let (old, new, _) = try turnedOff(), painter = MapPainter()
        var squares = 0, led = 0, empty = 0
        for route in [old, new] {
            var planner = MapPlanner(), seen: Set<MapCell> = []
            for meters in stride(from: 20, to: route.route.length, by: 120) {
                let plan = planner.plan(rider(route, at: meters), route: route)
                for cell in plan.now + plan.soon where seen.insert(cell).inserted {
                    let leads = painter.name(cell, tiles: [:], route: route).prefix(MapFeed.way) != "0000"
                    let shows = painter.pixels(cell, tiles: [:], route: route, side: 128) != painter.pixels(cell, tiles: [:], route: nil, side: 128)
                    if shows { XCTAssertTrue(leads, "\(cell)") }
                    (squares, led, empty) = (squares + 1, led + (leads ? 1 : 0), empty + (leads && !shows ? 1 : 0))
                }
            }
        }
        XCTAssertGreaterThan(squares, 60)
        XCTAssertGreaterThan(led, 20)
        // A few pixels are left for the edges of what is drawn.
        XCTAssertLessThanOrEqual(empty * 20, led, "\(empty) of \(led) squares with nothing on them")
    }
    func testSketchesComeFirst() throws {
        let (_, new, tiles) = try turnedOff()
        var planner = MapPlanner(), feed = MapFeed()
        feed.sketches = true
        let painter = MapPainter(), plan = planner.plan(rider(new, at: 60), route: new)
        feed.update(plan) { painter.name($0, tiles: tiles, route: new) }
        var order: [String] = []
        while let (_, name) = feed.missing() { feed.drawn(name, [1, 2, 3]); order.append(name) }
        let near = plan.now.count + plan.near, sketches = order.prefix(near)
        XCTAssertTrue(sketches.allSatisfy(MapFeed.isSketch))
        XCTAssertFalse(order.dropFirst(near).contains(where: MapFeed.isSketch))
        XCTAssertEqual(order.count, near + Set((plan.now + plan.soon).map { painter.name($0, tiles: tiles, route: new) }).count)
        // Those with the route on them lead.
        let led = sketches.prefix(plan.now.count).map { !$0.hasPrefix("0000") }
        XCTAssertTrue(led[0])
        XCTAssertEqual(led, led.filter { $0 } + led.filter { !$0 })
        // They go out in the same order.
        var sent: [String] = []
        while let piece = feed.next(t0), case .text(let name)? = piece["id"] { sent.append(name); feed.receipt(sent) }
        XCTAssertEqual(sent.prefix(near + 1).map { $0 }, Array(order.prefix(near + 1)))
        // The first map there is shows the way, whatever is still missing around it.
        var early = MapFeed()
        early.sketches = true
        early.update(plan) { painter.name($0, tiles: tiles, route: new) }
        let way = led.filter { $0 }.count
        XCTAssertLessThan(way, plan.now.count)
        early.receipt(Array(order.prefix(way - 1)))
        XCTAssertNil(early.show(rider(new, at: 60), route: new, now: t0))
        early.receipt(Array(order.prefix(way)))
        XCTAssertEqual(Set(names(early.show(rider(new, at: 60), route: new, now: t0))), Set(order.prefix(way)))
        // The whole picture takes the place of the sketch.
        early.receipt(Array(order.prefix(way)) + [order[near]])
        let next = names(early.show(rider(new, at: 60), route: new, now: t0))
        XCTAssertEqual(next.count, way)
        XCTAssertEqual(next.filter { !MapFeed.isSketch($0) }, [order[near]])
        XCTAssertNil(early.missing().map(\.name).flatMap { $0 == MapFeed.sketch(order[near]) ? $0 : nil })
    }
    /// A picture with the old route may stay until there is a better one, but it does not come onto the glass any more.
    func testAnOldRouteIsNotHungUpAgain() throws {
        let route = try route()
        var planner = MapPlanner(), feed = MapFeed()
        feed.sketches = true
        let rider = rider(route, at: 500), plan = planner.plan(rider, route: route)
        func id(_ way: String) -> (MapCell) -> String { { "\(way)\($0.column)/\($0.row)/\($0.frame.up)" } }
        let all = plan.now + plan.soon.filter { $0.frame == plan.frame }
        feed.update(plan, name: id("aaaa"))
        // Only what is on the glass hangs there; the pictures ahead have come since.
        feed.receipt(plan.now.map(id("aaaa")))
        XCTAssertEqual(Set(names(feed.show(rider, route: route, now: t0))), Set(plan.now.map(id("aaaa"))))
        feed.receipt(all.map(id("aaaa")))
        feed.update(plan, name: id("bbbb"))
        XCTAssertNil(feed.show(rider, route: route, now: t0 + 1), "nothing better yet")
        let first = try XCTUnwrap(feed.missing()).name
        XCTAssertTrue(MapFeed.isSketch(first) && first.hasPrefix("bbbb"))
        feed.receipt(all.map(id("aaaa")) + [first])
        let mixed = names(feed.show(rider, route: route, now: t0 + 2))
        XCTAssertEqual(mixed.filter { $0.hasPrefix("bbbb") }, [first])
        XCTAssertEqual(mixed.count, plan.now.count)
        // Other street names are no reason for a sketch.
        feed.receipt((plan.now + plan.soon).map(id("bbbb")))
        XCTAssertNotNil(feed.show(rider, route: route, now: t0 + 3))
        feed.update(plan) { "bbbb" + "x\($0.column)/\($0.row)/\($0.frame.up)" }
        XCTAssertNil(feed.show(rider, route: route, now: t0 + 4))
        XCTAssertEqual(feed.missing().map { MapFeed.isSketch($0.name) }, false)
    }
    func testTheSameRoadKeepsItsPictures() throws {
        let (_, _, route) = try sample()
        let old = MapRoute(route), painter = MapPainter()
        // The rest of the way as if the server had just found it.
        let rest = route.part(1000...route.length), minutes: [String: Any] = ["time": 200, "length": 1.2]
        let steps: [[String: Any]] = [["type": 1, "begin_shape_index": 0, "time": 200, "length": 1.2], ["type": 4, "begin_shape_index": rest.count - 1, "time": 0, "length": 0]]
        let answer: [String: Any] = ["trip": ["summary": minutes, "legs": [["shape": Geo.encodePolyline6(rest), "summary": minutes, "maneuvers": steps] as [String: Any]]] as [String: Any]]
        let tail = try Route.parse(JSONSerialization.data(withJSONObject: answer))[0]
        for from in [60.0, 300] {
            let next = MapRoute(route.branch(from: from, at: 1000, to: tail), after: old)
            var a = MapPlanner(), b = MapPlanner(), same = 0, all = 0
            for meters in stride(from: from + 150, to: 900, by: 60) {
                let was = a.plan(rider(old, at: meters), route: old), new = b.plan(rider(next, at: meters - from), route: next)
                XCTAssertEqual(was.frame, new.frame, "\(meters)")
                let known = Set((was.now + was.soon).map { painter.name($0, tiles: [:], route: old) })
                same += new.now.filter { known.contains(painter.name($0, tiles: [:], route: next)) }.count
                all += new.now.count
            }
            // Not the square where the new one begins: behind it there is no line any more.
            XCTAssertGreaterThan(Double(same), Double(all) * 0.8, "\(same) of \(all)")
        }
        // Another road does not take over anything.
        let (_, new, _) = try turnedOff()
        XCTAssertFalse(new.legs.contains { leg in old.legs.contains { $0.middle == leg.middle } && leg.straight == nil })
    }
    func testOnePictureForEachPlace() throws {
        let route = try route()
        var planner = MapPlanner(), feed = MapFeed()
        for meters in stride(from: 0, to: route.route.length, by: 30) {
            let rider = rider(route, at: meters), plan = planner.plan(rider, route: route)
            feed.update(plan) { "\($0.frame.up)/\($0.column)/\($0.row)/\($0.turn)" }
            feed.receipt((plan.now + plan.soon).map { "\($0.frame.up)/\($0.column)/\($0.row)/\($0.turn)" })
            guard case .list(let cells)? = feed.show(rider, route: route, now: t0 + meters)?["cells"] else { continue }
            XCTAssertLessThanOrEqual(cells.count, MapFeed.slots)
            let places = cells.map { c -> [WireValue] in if case .list(let l) = c { return Array(l[1...]) } else { return [] } }
            for (i, a) in places.enumerated() { XCTAssertFalse(places[..<i].contains(a)) }
            // The names under the wheels are the right way round.
            let shown = cells.compactMap { c -> String? in if case .list(let l) = c, case .text(let s) = l[0] { return s } else { return nil } }
            XCTAssertTrue(Set(plan.now.map { "\($0.frame.up)/\($0.column)/\($0.row)/\($0.turn)" }).isSubset(of: shown))
        }
    }
    func testTheMapTurnsWithTheRoad() throws {
        for isTurned in [false, true] {
            let route = MapRoute(try route().route, isTurned: isTurned)
            var planner = MapPlanner(), feed = MapFeed(), angles: Set<Int> = [], still = 0, all = 0
            for meters in stride(from: 0, to: route.route.length - 40, by: 9) {
                let rider = rider(route, at: meters), plan = planner.plan(rider, route: route)
                feed.update(plan) { "\($0.frame.up)/\($0.column)/\($0.row)/\($0.turn)" }
                feed.receipt((plan.now + plan.soon).map { "\($0.frame.up)/\($0.column)/\($0.row)/\($0.turn)" })
                let set = feed.show(rider, route: route, now: t0 + meters)
                var pos = feed.pos(rider, route: route)
                if case .table(let p)? = set?["pos"] { pos = p }
                guard let pos, case .int(let a)? = pos["a"], case .list(let to)? = pos["to"] else { return XCTFail("no position at \(meters)") }
                XCTAssertTrue((0..<360).contains(a))
                let way = Double(plan.frame.up) / 10
                XCTAssertLessThan(Geo.headingGap(Double(a) + way, route.heading(at: meters + 3.6, speed: 9)), 4)
                XCTAssertEqual(to.count, 3)
                if !isTurned { XCTAssertEqual(a % 5, 0) }
                angles.insert(Int(Geo.normalize(Double(a) + way)))
                if a == 0 { still += 1 }
                all += 1
            }
            XCTAssertGreaterThan(angles.count, 8)
            if isTurned { XCTAssertGreaterThan(still * 2, all, "the Band has to turn the pictures most of the time") }
        }
    }
    /// Another stretch, other pictures: the ride goes on from the same place in the same direction.
    func testTheNextStretchBeginsWhereTheLastOneEnds() throws {
        let route = try route()
        XCTAssertGreaterThan(route.legs.count, 2)
        for (old, new) in zip(route.legs, route.legs.dropFirst()) {
            func shown(_ leg: Leg) -> (Coord, Double) {
                let frame = MapFrame(zoom: 166, up: leg.up, middle: leg.middle), p = frame.point(route.route.position(at: new.from).0)
                return (MapFrame.coord(frame.flat(p.rounded(.toNearestOrEven))), route.heading(at: new.from))
            }
            XCTAssertLessThan(Geo.distance(shown(old).0, shown(new).0), 1.2)
            XCTAssertEqual(shown(old).1, shown(new).1)
            XCTAssertEqual(shown(new).1, Double(new.up) / 10)
        }
    }
    func testAFingerIsUnderstood() throws {
        let route = try route()
        var planner = MapPlanner(), feed = MapFeed()
        let rider = rider(route, at: 500, speed: 0), plan = planner.plan(rider, route: route)
        XCTAssertNil(feed.spot([1, 0, 0, 0]))
        feed.update(plan) { "\($0.frame.up)/\($0.column)/\($0.row)/\($0.turn)" }
        feed.receipt((plan.now + plan.soon).map { "\($0.frame.up)/\($0.column)/\($0.row)/\($0.turn)" })
        let set = try XCTUnwrap(feed.show(rider, route: route, now: t0))
        guard case .table(let pos)? = set["pos"], case .int(let f)? = set["f"], case .int(let x)? = pos["x"], case .int(let y)? = pos["y"] else { return XCTFail("no place") }
        let spot = try XCTUnwrap(feed.spot([f, x, y + 100, 355]))
        let way = Double(plan.frame.up) / 10
        XCTAssertLessThan(Geo.headingGap(spot.heading, 355 + way), 0.01)
        XCTAssertLessThan(Geo.distance(MapFrame.coord(spot.flat), Geo.move(rider.coord, bearing: 180 + way, meters: 100 * plan.frame.metersPerPixel(at: rider.coord.lat))), 1.5)
        XCTAssertNil(feed.spot([f + 1, x, y, 0]))
        XCTAssertNil(feed.spot([f, x]))
        XCTAssertNil(feed.spot([f, Int.max, y, 0]))
    }
    func testALostPictureIsSentOnceMore() throws {
        let route = try route()
        var planner = MapPlanner(), feed = MapFeed()
        feed.update(planner.plan(rider(route, at: 500), route: route)) { "\($0.frame.up)/\($0.column)/\($0.row)" }
        let (_, name) = try XCTUnwrap(feed.missing())
        feed.drawn(name, [1, 2, 3])
        XCTAssertNotNil(feed.next(t0))
        XCTAssertNil(feed.next(t0 + 1))
        XCTAssertNotNil(feed.next(t0 + 9))
        XCTAssertNil(feed.next(t0 + 30))
    }
    /// Some of its pictures are needed within seconds, and others are not.
    private func mixedPlan() throws -> MapPlan {
        let route = try route()
        var planner = MapPlanner(), found: MapPlan?
        for meters in stride(from: 0, to: route.route.length, by: 50) where found == nil {
            let plan = planner.plan(rider(route, at: meters, speed: 12), route: route)
            if plan.near > 1, plan.near < plan.soon.count { found = plan }
        }
        return try XCTUnwrap(found)
    }
    /// Pictures not reported within eight seconds go out again. That must not happen just because the Band is slow.
    func testASlowBandIsNotSentMoreAndMore() throws {
        var feed = MapFeed(), have: [String] = [], sent = 0, now = t0
        let plan = try mixedPlan(), all = plan.now.count + plan.soon.count
        feed.update(plan) { "\($0.frame.up)/\($0.column)/\($0.row)/\($0.turn)" }
        while let (_, name) = feed.missing() { feed.drawn(name, [1, 2, 3]) }
        var stored: [(name: String, at: Date)] = []
        for _ in 0..<400 {
            now += 0.25
            // It needs two seconds for each.
            while let first = stored.first, first.at <= now { have.append(first.name); stored.removeFirst(); feed.receipt(have) }
            while let piece = feed.next(now) {
                guard case .text(let name)? = piece["id"] else { return XCTFail("no name") }
                sent += 1
                stored.append((name, max(stored.last?.at ?? now, now) + 2))
            }
            XCTAssertLessThanOrEqual(stored.count, MapFeed.window)
        }
        XCTAssertEqual(sent, all, "each picture once")
        XCTAssertEqual(Set(have).count, all)
    }
    func testWhatCanWaitLeavesTheBandTimeToDraw() throws {
        var feed = MapFeed(), have: [String] = [], times: [Double] = []
        let plan = try mixedPlan()
        feed.update(plan) { "\($0.frame.up)/\($0.column)/\($0.row)/\($0.turn)" }
        while let (_, name) = feed.missing() { feed.drawn(name, [1, 2, 3]) }
        for step in 0..<200 {
            let now = Double(step) / 4
            while let piece = feed.next(t0 + now) {
                guard case .text(let name)? = piece["id"] else { return XCTFail("no name") }
                times.append(now)
                have.append(name)
                feed.receipt(have)
            }
        }
        XCTAssertEqual(times.count, plan.now.count + plan.soon.count)
        let soon = plan.now.count + plan.near
        // What the glass needs comes at once, the rest one by one.
        XCTAssertTrue(times.prefix(soon + 1).allSatisfy { $0 == 0 })
        XCTAssertTrue(zip(times.dropFirst(soon), times.dropFirst(soon + 1)).allSatisfy { $1 - $0 >= 1 }, "a second for each")
    }
    func testAMapWithHolesBeatsAWrongOne() throws {
        let route = try route()
        var planner = MapPlanner(), feed = MapFeed()
        let rider = rider(route, at: 500)
        let plan = planner.plan(rider, route: route)
        feed.update(plan) { "\($0.frame.up)/\($0.column)/\($0.row)" }
        feed.receipt(["\(plan.now[0].frame.up)/\(plan.now[0].column)/\(plan.now[0].row)"])
        XCTAssertNil(feed.show(rider, route: route, now: t0))
        XCTAssertNil(feed.show(rider, route: route, now: t0 + 5))
        XCTAssertNotNil(feed.show(rider, route: route, now: t0 + 7))
    }

    // MARK: Drawing

    func testPNGSurvivesTheRoundTrip() throws {
        let pixels = (0..<(17 * 5)).map { UInt8($0 % 16) }
        let palette = (0..<16).map { SIMD3<UInt8>(UInt8($0 * 16), 0, UInt8($0)) }
        let png = try XCTUnwrap(IndexedPNG.encode(pixels, width: 17, palette: palette))
        XCTAssertEqual(Array(png.prefix(8)), [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        XCTAssertEqual(Array(png[16..<26]), [0, 0, 0, 17, 0, 0, 0, 5, 4, 3])
        XCTAssertNil(IndexedPNG.encode(pixels, width: 16, palette: palette))
        XCTAssertNil(IndexedPNG.encode(pixels, width: 17, palette: []))
    }
    func testAreasAndLinesCoverWhatTheyShould() {
        var raster = Raster(side: 8, background: .zero)
        // A square with a hole, from beyond the left edge.
        raster.fill([SIMD2(-5, 1), SIMD2(6, 1), SIMD2(6, 7), SIMD2(-5, 7)])
        raster.fill([SIMD2(2, 3), SIMD2(2, 5), SIMD2(4, 5), SIMD2(4, 3)])
        raster.paint(SIMD3(repeating: 100))
        func at(_ x: Int, _ y: Int) -> Float { raster.pixels[y * 8 + x].x }
        XCTAssertEqual(at(0, 1), 100, accuracy: 0.01)
        XCTAssertEqual(at(5, 6), 100, accuracy: 0.01)
        XCTAssertEqual(at(6, 4), 0, accuracy: 0.01)
        XCTAssertEqual(at(3, 4), 0, accuracy: 0.01)
        XCTAssertEqual(at(0, 0), 0, accuracy: 0.01)
        // Half a pixel is half the colour, also where a slanted edge crosses the border.
        var half = Raster(side: 8, background: .zero)
        half.fill([SIMD2(-8, 0), SIMD2(8, 8), SIMD2(-8, 8)])
        half.paint(SIMD3(repeating: 1), shades: 4096)
        XCTAssertEqual(half.pixels.reduce(0) { $0 + $1.x }, 16, accuracy: 0.05)
        var line = Raster(side: 8, background: .zero)
        line.stroke([SIMD2(-3, 4), SIMD2(12, 4)], width: 2)
        line.paint(SIMD3(repeating: 1), shades: 4096)
        XCTAssertEqual(line.pixels.reduce(0) { $0 + $1.x }, 16, accuracy: 0.05)
        // Fewer shades pack better: an edge is either there, half there or not at all.
        var plain = Raster(side: 8, background: .zero)
        plain.fill([SIMD2(-8, 0), SIMD2(8, 8), SIMD2(-8, 8)])
        plain.paint(SIMD3(repeating: 1))
        XCTAssertEqual(Set(plain.pixels.map(\.x)), [0, 0.5, 1])
    }
    func testBrokenTilesAreRefusedQuietly() {
        XCTAssertNil(VectorTile([0xff, 0xff, 0xff]))
        XCTAssertNotNil(VectorTile([]))
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let bytes = (0..<200).map { _ in UInt8.random(in: 0...255, using: &random) }
            _ = VectorTile(bytes)
            // A layer called "water" around noise.
            let layer: Bytes = [0x0a, 5] + Bytes("water".utf8) + [0x12, UInt8(min(bytes.count, 100))] + bytes.prefix(100)
            _ = VectorTile([0x1a, UInt8(layer.count)] + layer)
        }
    }
    func testNameFollowsTheRouteAndTheTiles() throws {
        let route = try route()
        var planner = MapPlanner()
        let cell = planner.plan(rider(route, at: 500), route: route).now[0]
        let painter = MapPainter(), nothing = try XCTUnwrap(VectorTile([]))
        let all = Dictionary(uniqueKeysWithValues: cell.tiles.map { ($0, nothing) })
        let name = painter.name(cell, tiles: all, route: route)
        XCTAssertEqual(name, painter.name(cell, tiles: all, route: route))
        XCTAssertNotEqual(name, painter.name(cell, tiles: [:], route: route))
        XCTAssertLessThanOrEqual(name.count, 17)
        // How it begins depends on the route alone.
        XCTAssertEqual(name.prefix(MapFeed.way), painter.name(cell, tiles: [:], route: route).prefix(MapFeed.way))
        XCTAssertEqual(painter.name(cell, tiles: all, route: nil).prefix(MapFeed.way), "0000")
        XCTAssertNotEqual(name.prefix(MapFeed.way), "0000")
        XCTAssertNotNil(painter.paint(cell, tiles: [:], route: route))
        // Another colour or size is another picture.
        var look = BandLook()
        look.route = .green
        XCTAssertNotEqual(name, MapPainter(look).name(cell, tiles: all, route: route))
        look = BandLook()
        look.sharpness = .economy
        XCTAssertNotEqual(name, MapPainter(look).name(cell, tiles: all, route: route))
        let png = try XCTUnwrap(MapPainter(look).paint(cell, tiles: [:], route: route))
        XCTAssertEqual(Array(png[16..<24]), [0, 0, 0, 128, 0, 0, 0, 128])
    }
}
