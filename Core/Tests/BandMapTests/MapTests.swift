@testable import BandMap
import BandLink
import NavCore
import XCTest

final class MapTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let center = Coord(10.7725, 106.698)

    // MARK: Frame and cells

    func testEveryDirectionPointsUp() {
        for turn in 0..<8 {
            let frame = MapFrame(zoom: 150, turn: turn)
            let a = frame.point(center), b = frame.point(Geo.move(center, bearing: Double(turn) * 45, meters: 100))
            let pixels = 100 / frame.metersPerPixel(at: center.lat)
            XCTAssertEqual(b.x, a.x, accuracy: 0.5, "turn \(turn)")
            XCTAssertEqual(b.y, a.y - pixels, accuracy: 0.5, "turn \(turn)")
        }
    }
    func testScaleAtZoom15() {
        XCTAssertEqual(MapFrame(zoom: 150, turn: 0).metersPerPixel(at: 10.77), 2.346, accuracy: 0.001)
    }
    func testFlatUndoesPoint() {
        let frame = MapFrame(zoom: 146, turn: 3)
        let back = frame.flat(frame.point(center)), flat = MapFrame.flat(center)
        XCTAssertEqual(back.x, flat.x, accuracy: 1e-12)
        XCTAssertEqual(back.y, flat.y, accuracy: 1e-12)
    }
    func testTilesOfACell() {
        let frame = MapFrame(zoom: 150, turn: 0), p = frame.point(center)
        let cell = MapCell(frame: frame, column: Int(p.x) / 256, row: Int(p.y) / 256)
        XCTAssertTrue(cell.tiles.contains(.init(zoom: 14, x: 13047, y: 7698)))
        XCTAssertLessThanOrEqual(cell.tiles.count, 4)
    }

    // MARK: Zoom and direction

    func testZoomBySpeedAndTurn() {
        XCTAssertEqual(MapZoom.automatic(speed: 0, toNext: nil), 152)
        XCTAssertEqual(MapZoom.automatic(speed: 5, toNext: nil), 149)
        XCTAssertEqual(MapZoom.automatic(speed: 10, toNext: nil), 146)
        XCTAssertEqual(MapZoom.automatic(speed: 20, toNext: nil), 143)
        XCTAssertEqual(MapZoom.automatic(speed: 5, toNext: 200), 150)
        XCTAssertEqual(MapZoom.automatic(speed: 5, toNext: 500), 146)
        XCTAssertEqual(MapZoom.automatic(speed: 5, toNext: 3000), 142)
        XCTAssertEqual(MapZoom.automatic(speed: 20, toNext: 200), 143)
    }
    func testZoomAsTheRiderLikesIt() {
        var look = BandLook()
        look.zoom = .close
        look.autoZoom = false
        var planner = MapPlanner(look)
        XCTAssertEqual(planner.plan(MapRider(coord: center, heading: 0, speed: 20), route: nil, now: t0).frame.zoom, 154)
        look.zoom = .wide
        look.autoZoom = true
        planner = MapPlanner(look)
        XCTAssertEqual(planner.plan(MapRider(coord: center, heading: 0, speed: 20), route: nil, now: t0).frame.zoom, 138)
    }
    func testZoomDoesNotFlickerInTraffic() {
        var zoom = MapZoom()
        XCTAssertEqual(zoom.update(speed: 5, toNext: 600, now: t0), 146)
        XCTAssertEqual(zoom.update(speed: 5, toNext: 240, now: t0 + 2), 150)
        XCTAssertEqual(zoom.update(speed: 0, toNext: 200, now: t0 + 30), 150)
        XCTAssertEqual(zoom.update(speed: 5, toNext: 2000, now: t0 + 10), 150)
        XCTAssertEqual(zoom.update(speed: 5, toNext: 2000, steady: false, now: t0 + 40), 150)
        XCTAssertEqual(zoom.update(speed: 5, toNext: 2000, now: t0 + 41), 142)
    }
    func testMapKeepsItsDirectionThroughABend() {
        XCTAssertEqual(MapPlanner.turn(current: nil, [10]), 0)
        XCTAssertEqual(MapPlanner.turn(current: nil, [350]), 0)
        XCTAssertEqual(MapPlanner.turn(current: nil, [100]), 2)
        // A short bend that comes back.
        XCTAssertEqual(MapPlanner.turn(current: 0, [60, 60, 30, 10]), 0)
        // A road that stays sideways.
        XCTAssertEqual(MapPlanner.turn(current: 0, ArraySlice(repeating: 70, count: 40)), 2)
        // Two quick corners, one left and one right.
        XCTAssertEqual(MapPlanner.turn(current: 0, [90, 90, 90, 5, 5, 5]), 0)
        // A right-angled turn.
        XCTAssertEqual(MapPlanner.turn(current: 0, ArraySlice(repeating: 90, count: 40)), 2)
        // Now 90 degrees, soon 150: one map for both.
        XCTAssertEqual(MapPlanner.turn(current: 0, ArraySlice(Array(repeating: 90, count: 5) + Array(repeating: 150, count: 40))), 3)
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
    func testPlanCoversTheGlassAndLooksAhead() throws {
        let route = try route()
        var planner = MapPlanner()
        for meters in stride(from: 0, to: route.route.length, by: 40) {
            let rider = rider(route, at: meters)
            let plan = planner.plan(rider, route: route, now: t0 + meters / 9)
            XCTAssertLessThanOrEqual(plan.now.count, 8)
            XCTAssertLessThanOrEqual(plan.now.count + plan.soon.count, MapPlanner.most)
            XCTAssertEqual(Set(plan.now + plan.soon).count, plan.now.count + plan.soon.count)
            let p = plan.frame.point(rider.coord)
            for corner in [SIMD2(0.0, 0.0), SIMD2(211, 0), SIMD2(0, 519), SIMD2(211, 519)] {
                let q = (p - MapPlanner.rider + corner) / 256
                XCTAssertTrue(plan.now.contains(MapCell(frame: plan.frame, column: Int(q.x.rounded(.down)), row: Int(q.y.rounded(.down)))))
            }
        }
    }
    func testPlanPreparesTheMapAfterATurn() throws {
        let route = try route()
        var planner = MapPlanner()
        var frames: [MapFrame] = [], prepared: Set<MapCell> = [], surprises = 0
        for meters in stride(from: 0, to: route.route.length, by: 9) {
            let rider = rider(route, at: meters)
            let plan = planner.plan(rider, route: route, now: t0 + meters / 9)
            // While the road still runs up the old map, that one serves until the new one is there.
            if let last = frames.last, last != plan.frame, Geo.headingGap(rider.heading, Double(last.turn) * 45) > MapPlanner.keep,
               prepared.isDisjoint(with: plan.now) { surprises += 1 }
            frames.append(plan.frame)
            prepared = Set(plan.soon)
        }
        let changes = zip(frames, frames.dropFirst()).filter { $0 != $1 }.count
        XCTAssertGreaterThan(changes, 3)
        XCTAssertLessThan(changes, 15)
        XCTAssertEqual(surprises, 0)
    }
    func testPlanWithoutARoute() {
        var planner = MapPlanner()
        let plan = planner.plan(MapRider(coord: center, heading: 92, speed: 10), route: nil, now: t0)
        XCTAssertEqual(plan.frame, MapFrame(zoom: 146, turn: 2))
        XCTAssertFalse(plan.now.isEmpty)
    }

    func testTilesAlongTheRouteCoverEveryPlan() throws {
        let route = try route()
        let tiles = Set(route.tiles(from: 0, to: .infinity))
        XCTAssertLessThan(tiles.count, 25)
        var planner = MapPlanner()
        for meters in stride(from: 0, to: route.route.length, by: 60) {
            let plan = planner.plan(rider(route, at: meters), route: route, now: t0 + meters / 9)
            // The far corners of the glass may reach a little further than what is fetched ahead.
            let missing = Set(plan.now.flatMap(\.tiles)).subtracting(tiles)
            XCTAssertLessThanOrEqual(missing.count, 1)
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
        for zoom in [142, 149, 158] {
            for turn in 0..<8 {
                let frame = MapFrame(zoom: zoom, turn: turn)
                let names = MapNames.place(tile, place, frame, map)
                XCTAssertGreaterThan(names.count, 6, "\(frame)")
                let ends = names.map { n in (n.middle - SIMD2<Double>(n.along * n.half), n.middle + SIMD2<Double>(n.along * n.half)) }
                let line = map.points.map(frame.point)
                var apart = Double.infinity, off = Double.infinity
                for (i, a) in ends.enumerated() {
                    XCTAssertGreaterThanOrEqual(names[i].along.x, -0.06, "upside down")
                    for t in stride(from: 0.0, through: 1, by: 0.05) {
                        let p = a.0 + (a.1 - a.0) * t
                        for b in ends[..<i] { apart = min(apart, far(p, b.0, b.1)) }
                        for (s, e) in zip(line, line.dropFirst()) { off = min(off, far(p, s, e)) }
                    }
                }
                // Letters of 19 pixels reach 11 to each side, the route 7.5.
                XCTAssertGreaterThan(apart, 22.8, "\(frame)")
                XCTAssertGreaterThan(off, 18.8, "\(frame)")
            }
        }
        // Nothing to write on: no names, and no trouble.
        XCTAssertTrue(MapNames.place(try XCTUnwrap(VectorTile([])), place, MapFrame(zoom: 149, turn: 0), nil).isEmpty)
    }
    func testNamesAreAChoice() throws {
        let (tile, place, route) = try sample()
        let map = MapRoute(route), here = route.position(at: 640).0
        var planner = MapPlanner()
        let plan = planner.plan(MapRider(coord: here, heading: 0, speed: 8), route: map, now: t0)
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
        var have: [String] = [], pieces: [String: [String]] = [:], shown: [String] = []
        mutating func take(_ message: [String: WireValue]) {
            guard case .text(let kind)? = message["k"] else { return XCTFail("no kind") }
            if kind == "tile", case .text(let id)? = message["id"], case .int(let n)? = message["n"], case .text(let d)? = message["d"] {
                pieces[id, default: []].append(d)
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
        let plan = planner.plan(rider, route: route, now: t0)
        feed.update(plan) { "\($0.column)/\($0.row)" }
        XCTAssertNil(feed.next(t0))
        XCTAssertNil(feed.pos(rider, route: route))
        var drawn = 0
        while let (cell, name) = feed.missing() {
            if drawn < plan.now.count { XCTAssertEqual(cell, plan.now[drawn]) }
            feed.drawn(name, Bytes(repeating: UInt8(drawn), count: 5000))
            drawn += 1
        }
        XCTAssertEqual(drawn, plan.now.count + plan.soon.count)
        while let message = feed.next(t0) {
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
        XCTAssertEqual(page.pieces.values.first?.count, 3)
        XCTAssertTrue(feed.isShowing)
        XCTAssertNil(feed.pos(rider, route: route), "the set carried this position already")
        XCTAssertNotNil(feed.pos(self.rider(route, at: 520), route: route))
        // The page opens again and still has its files.
        feed.restart(have: page.have)
        XCTAssertNil(feed.next(t0))
        XCTAssertNotNil(feed.show(rider, route: route, now: t0))
    }
    func testNewRouteKeepsOldPicturesUntilNewOnesArrive() throws {
        let route = try route()
        var planner = MapPlanner(), feed = MapFeed()
        let rider = rider(route, at: 500)
        let plan = planner.plan(rider, route: route, now: t0)
        feed.update(plan) { "a\($0.column)/\($0.row)" }
        let old = (plan.now + plan.soon).map { "a\($0.column)/\($0.row)" }
        feed.receipt(old)
        XCTAssertNotNil(feed.show(rider, route: route, now: t0))
        feed.update(plan) { "b\($0.column)/\($0.row)" }
        XCTAssertNil(feed.show(rider, route: route, now: t0 + 1))
        feed.receipt(old + ["b\(plan.now[0].column)/\(plan.now[0].row)"])
        guard case .list(let cells)? = feed.show(rider, route: route, now: t0 + 2)?["cells"] else { return XCTFail("no set") }
        let names = cells.map { c -> String in if case .list(let l) = c, case .text(let s) = l[0] { return s } else { return "" } }
        XCTAssertEqual(names.filter { $0.hasPrefix("b") }.count, 1)
        XCTAssertEqual(names.count, (plan.now + plan.soon).filter { $0.frame == plan.frame }.count)
    }
    func testALostPictureIsSentOnceMore() throws {
        let route = try route()
        var planner = MapPlanner(), feed = MapFeed()
        feed.update(planner.plan(rider(route, at: 500), route: route, now: t0)) { "\($0.column)/\($0.row)" }
        let (_, name) = try XCTUnwrap(feed.missing())
        feed.drawn(name, [1, 2, 3])
        XCTAssertNotNil(feed.next(t0))
        XCTAssertNil(feed.next(t0 + 1))
        XCTAssertNotNil(feed.next(t0 + 9))
        XCTAssertNil(feed.next(t0 + 30))
    }
    func testAMapWithHolesBeatsAWrongOne() throws {
        let route = try route()
        var planner = MapPlanner(), feed = MapFeed()
        let rider = rider(route, at: 500)
        let plan = planner.plan(rider, route: route, now: t0)
        feed.update(plan) { "\($0.column)/\($0.row)" }
        feed.receipt(["\(plan.now[0].column)/\(plan.now[0].row)"])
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
        half.paint(SIMD3(repeating: 1))
        XCTAssertEqual(half.pixels.reduce(0) { $0 + $1.x }, 16, accuracy: 0.05)
        var line = Raster(side: 8, background: .zero)
        line.stroke([SIMD2(-3, 4), SIMD2(12, 4)], width: 2)
        line.paint(SIMD3(repeating: 1))
        XCTAssertEqual(line.pixels.reduce(0) { $0 + $1.x }, 16, accuracy: 0.05)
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
        let cell = planner.plan(rider(route, at: 500), route: route, now: t0).now[0]
        let painter = MapPainter(), nothing = try XCTUnwrap(VectorTile([]))
        let all = Dictionary(uniqueKeysWithValues: cell.tiles.map { ($0, nothing) })
        let name = painter.name(cell, tiles: all, route: route)
        XCTAssertEqual(name, painter.name(cell, tiles: all, route: route))
        XCTAssertNotEqual(name, painter.name(cell, tiles: [:], route: route))
        XCTAssertLessThanOrEqual(name.count, 13)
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
