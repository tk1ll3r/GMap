import BandLink
import NavCore
import XCTest
@testable import BandMap

/// Roads drawn by hand, in metres east and north of one place, and packed into squares of the map like the real ones.
private struct HandMap {
    static let home = Coord(10.80, 106.70)
    struct Road { var name = "", type = "secondary", oneWay = false, points: [(Double, Double)] }
    var roads: [Road]

    static func at(_ east: Double, _ north: Double) -> Coord {
        Coord(home.lat + north / 111_195, home.lon + east / (111_195 * cos(home.lat * .pi / 180)))
    }
    private static func varint(_ n: Int) -> Bytes {
        var n = UInt64(n), out: Bytes = []
        repeat { out.append(UInt8(n & 127) | (n > 127 ? 128 : 0)); n >>= 7 } while n > 0
        return out
    }
    private static func field(_ n: Int, _ v: Int) -> Bytes { varint(n << 3) + varint(v) }
    private static func field(_ n: Int, _ b: Bytes) -> Bytes { varint(n << 3 | 2) + varint(b.count) + b }
    private static func field(_ n: Int, _ s: String) -> Bytes { field(n, Bytes(s.utf8)) }

    /// Every line ends a little outside its square, as on the real map.
    func square(_ place: VectorTile.Place) -> VectorTile {
        func layer(_ title: String, _ feature: (Road) -> [(String, String)]?) -> Bytes {
            var keys: [String] = [], values: [String] = [], features: [Bytes] = []
            func number(_ s: String, _ all: inout [String]) -> Int {
                if let i = all.firstIndex(of: s) { return i }
                all.append(s)
                return all.count - 1
            }
            for road in roads {
                guard let tags = feature(road) else { continue }
                var last = (0, 0), pen: Bytes = [], line: [(Int, Int)] = []
                func zig(_ n: Int) -> Bytes { Self.varint(n < 0 ? -2 * n - 1 : 2 * n) }
                func draw() {
                    if line.count > 1 {
                        for (i, p) in line.enumerated() {
                            if i == 0 { pen += Self.varint(1 << 3 | 1) } else if i == 1 { pen += Self.varint((line.count - 1) << 3 | 2) }
                            pen += zig(p.0 - last.0) + zig(p.1 - last.1)
                            last = p
                        }
                    }
                    line = []
                }
                // In steps, so that the line can be cut near the edge.
                for (a, b) in zip(road.points, road.points.dropFirst()) {
                    let n = max(Int(hypot(b.0 - a.0, b.1 - a.1) / 20), 1)
                    for i in 0...n {
                        let t = Double(i) / Double(n), flat = MapFrame.flat(Self.at(a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t)) * Double(1 << 14)
                        let p = (Int(((flat.x - Double(place.x)) * 4096).rounded()), Int(((flat.y - Double(place.y)) * 4096).rounded()))
                        if (-64...4160).contains(p.0), (-64...4160).contains(p.1) { if line.last.map({ $0 != p }) ?? true { line.append(p) } } else { draw() }
                    }
                }
                draw()
                let packed = tags.flatMap { Self.varint(number($0.0, &keys)) + Self.varint(number($0.1, &values)) }
                if !pen.isEmpty { features.append(Self.field(2, packed) + Self.field(3, 2) + Self.field(4, pen)) }
            }
            return Self.field(1, title) + features.flatMap { Self.field(2, $0) } + keys.flatMap { Self.field(3, $0) }
                + values.flatMap { Self.field(4, Self.field(1, $0)) } + Self.field(5, 4096)
        }
        let lines = layer("transportation") { [("class", $0.type)] + ($0.oneWay ? [("oneway", "1")] : []) }
        let names = layer("transportation_name") { $0.name.isEmpty ? nil : [("class", $0.type), ("name", $0.name)] }
        return VectorTile(Self.field(3, lines) + Self.field(3, names))!
    }
    func squares(_ around: Coord...) -> [VectorTile.Place: VectorTile] {
        Dictionary(uniqueKeysWithValues: Set(around.map { VectorTile.Place(at: $0) }).map { ($0, square($0)) })
    }
    var all: [VectorTile.Place: VectorTile] {
        var out: [VectorTile.Place: VectorTile] = [:]
        for x in -1...1 { for y in -1...1 { out.merge(squares(Self.at(Double(x) * 2000, Double(y) * 2000))) { a, _ in a } } }
        return out
    }
}

final class RoadTests: XCTestCase {
    private func at(_ east: Double, _ north: Double) -> Coord { HandMap.at(east, north) }
    private func ahead(_ map: HandMap, _ from: (Double, Double), _ heading: Double, trail: [(Double, Double)] = []) -> Track? {
        RoadNet(map.all, around: at(from.0, from.1)).ahead((trail + [from]).map { at($0.0, $0.1) }, heading: heading)
    }
    private func passes(_ track: Track?, _ places: [(Double, Double)], line: UInt = #line) {
        for (x, y) in places { XCTAssertLessThan(track?.nearest(at(x, y))?.away ?? .infinity, 3, "\(x), \(y)", line: line) }
    }

    func testTheRoadGoesOnAcrossSquaresAndBends() throws {
        // To the east with a bend, over the edges of the squares, then a street that begins where another ends.
        let map = HandMap(roads: [.init(points: [(-300, 0), (500, 0), (700, 150)]), .init(points: [(700, 150), (1500, 300)]),
                                  .init(type: "minor", points: [(700, 150), (700, 900)]), .init(type: "minor", points: [(200, -300), (200, 300)])])
        let track = try XCTUnwrap(ahead(map, (-100, 4), 90))
        XCTAssertEqual(track.length, 1200, accuracy: 3)
        passes(track, [(0, 0), (500, 0), (600, 75), (1000, 206)])
        XCTAssertEqual(track.nearest(at(500, 0))?.along ?? 0, 600, accuracy: 5)
        // The other way, against the points of the line.
        let back = try XCTUnwrap(ahead(map, (600, 75), 230))
        passes(back, [(500, 0), (0, 0), (-300, 0)])
        XCTAssertEqual(back.length, 125 + 800, accuracy: 5, "the road ends there")
        XCTAssertNil(ahead(map, (0, 200), 90), "no road here goes that way")
        XCTAssertNil(ahead(map, (0, 45), 90), "too far away")
    }
    func testAtTheEndNobodyKnowsLeftOrRight() throws {
        let map = HandMap(roads: [.init(points: [(0, 0), (400, 0)]), .init(points: [(400, -500), (400, 500)])])
        XCTAssertEqual(ahead(map, (100, 0), 90)?.length ?? 0, 300, accuracy: 3)
        XCTAssertEqual(ahead(map, (399, 0), 90)?.length ?? 0, 0, accuracy: 3)
    }
    func testTheMainRoadBeforeTheStraightestOne() {
        let map = HandMap(roads: [.init(type: "primary", points: [(0, 0), (400, 0)]), .init(type: "primary", points: [(400, 0), (1300, 150)]),
                                  .init(type: "service", points: [(400, 0), (1300, 0)])])
        passes(ahead(map, (100, 0), 90), [(850, 75), (1200, 133)])
    }
    func testItsOwnSideOfADividedRoad() throws {
        // One road that parts into two one-way sides, 14 m from each other. Traffic keeps to the right.
        let map = HandMap(roads: [.init(points: [(-500, 0), (0, 0)]), .init(oneWay: true, points: [(0, 0), (60, -7), (1500, -7)]),
                                  .init(oneWay: true, points: [(1500, 7), (60, 7), (0, 0)])])
        passes(ahead(map, (-200, 0), 90), [(60, -7), (900, -7)])
        passes(ahead(map, (900, 7), 270), [(60, 7), (-200, 0)])
        // The GPS says the other side; the direction knows better.
        passes(ahead(map, (300, 2), 90, trail: [(270, 1), (280, 2), (290, 2)]), [(600, -7), (900, -7)])
        passes(ahead(map, (900, 9), 90), [(1200, -7)])
        // Against the traffic, where there is no other side: warnings still make sense.
        passes(ahead(HandMap(roads: [.init(oneWay: true, points: [(700, 0), (0, 0)]), .init(oneWay: true, points: [(1500, 0), (700, 0)])]), (100, 4), 90), [(1200, 0)])
    }
    func testTwoRoadsSideBySide() {
        let map = HandMap(roads: [.init(type: "primary", points: [(-500, 0), (1500, 0)]), .init(type: "minor", points: [(-500, 20), (1500, 20)])])
        // One place alone would say the other one.
        passes(ahead(map, (0, 11), 90, trail: [(-50, 1), (-40, 0), (-30, 2), (-20, 3), (-10, 6)]), [(800, 0)])
    }
    func testARoundaboutIsNotRiddenForEver() {
        let ring = (0...24).map { i -> (Double, Double) in (400 + 40 * cos(Double(i) * .pi / 12 + .pi), 40 * sin(Double(i) * .pi / 12 + .pi)) }
        let map = HandMap(roads: [.init(points: [(0, 0), (360, 0)]), .init(oneWay: true, points: ring), .init(points: [(440, 0), (1400, 0)])])
        XCTAssertLessThan(ahead(map, (100, 0), 90)?.length ?? .infinity, 260 + 2 * .pi * 40 + 20)
    }

    // MARK: Riding

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func fix(_ east: Double, _ north: Double, _ second: Double, course: Double = 90, speed: Double = 10, accuracy: Double = 5) -> Fix {
        Fix(coord: at(east, north), accuracy: accuracy, speed: speed, course: course, time: start + second)
    }
    private func stretch(_ points: [(Double, Double)], _ limits: [Int?]) throws -> Stretch {
        let shape = String(decoding: try JSONEncoder().encode(Geo.encodePolyline6(points.map { at($0.0, $0.1) })), as: UTF8.self)
        let edges = limits.enumerated().map { i, limit in
            #"{"names":["Trần Phú"],"begin_shape_index":\#(i),"end_shape_index":\#(i + 1),"density":15"# + (limit.map { #","speed_limit":\#($0)"# } ?? "") + "}"
        }
        return try SpeedRules.stretch(Data(#"{"shape":\#(shape),"edges":[\#(edges.joined(separator: ","))]}"#.utf8), vehicle: .motorbike)
    }
    private let map = HandMap(roads: [.init(name: "Trần Phú", points: [(-300, 0), (3000, 0)]), .init(name: "Lê Lợi", points: [(1500, -900), (1500, 900)])])
    private var cameras: PlaceStore {
        PlaceStore([Place(id: "red", kind: .camera, coord: at(700, 12), name: "", camera: .red), Place(id: "back", kind: .camera, coord: at(500, 5), name: "", heading: 270),
                    Place(id: "side", kind: .camera, coord: at(600, 60), name: "")])
    }
    private var signs: RoadSignStore {
        RoadSignStore([RoadSign(.noLeft, at(400, 0), heading: 90), RoadSign(.noUTurn, at(400, 0), heading: 90), RoadSign(.noRight, at(300, 0), heading: 270),
                   RoadSign(.noStraight, at(350, 0), heading: 90, vehicles: [.car]), RoadSign(.rail, at(1000, 1)), RoadSign(.rail, at(1006, 1)),
                   RoadSign(.bump, at(1200, 2)), RoadSign(.bump, at(1215, 2)), RoadSign(.bump, at(900, 30)),
                   RoadSign(.noRight, at(1400, 0), heading: 90, hours: [.init(days: 127, from: 0, to: 1)])])
    }

    func testARideWithoutARoute() throws {
        var scout = RoadScout(cameras: cameras, signs: signs, vehicle: .motorbike)
        let all = Set(RoadTopic.allCases)
        var spoken: [String] = [], asked: [Double] = []
        for second in 0..<140 {
            let x = Double(second) * 10, here = fix(x, Double(second % 3) * 2 - 2, Double(second))
            let wants = scout.update(here, tiles: map.all)
            XCTAssertTrue(wants.tiles.contains(VectorTile.Place(at: here.coord)))
            if let question = wants.stretch {
                asked.append(x)
                XCTAssertLessThan(Track(question).length, 1100)
                // Limits: 60 posted, 50 posted from 600 m on, none known from 1100 m on, 60 posted from 1300 m on.
                scout.learn(try stretch([(-300, 0), (600, 0), (1100, 0), (1300, 0), (2600, 0)], [60, 50, nil, 60]), now: here.time)
            }
            if let words = scout.say(here, all) { spoken.append(words) }
            if second == 5 {
                XCTAssertEqual(scout.street, "Trần Phú")
                XCTAssertEqual(scout.limit?.limit, 60)
                XCTAssertEqual(scout.ahead(all).map(\.what.title), ["Cấm rẽ trái", "Cấm quay đầu", "Giới hạn 50", "Camera đèn đỏ", "Đường sắt cắt ngang"])
                XCTAssertEqual(scout.ahead(all).map { Int(($0.meters / 10).rounded()) * 10 }, [350, 350, 550, 650, 950])
                XCTAssertEqual(scout.ahead([.camera]).count, 1)
            }
            if second == 70 { XCTAssertEqual(scout.limit?.limit, 50) }
        }
        // Rounded down, as on a route.
        XCTAssertEqual(spoken, ["Giới hạn 60", "Sau 90 mét cấm rẽ trái, cấm quay đầu", "Sau 90 mét, giới hạn 50", "Sau 100 mét có camera đèn đỏ",
                                "Sau 100 mét có đường sắt cắt ngang", "Sau 70 mét có gờ giảm tốc", "Giới hạn 60"])
        XCTAssertLessThanOrEqual(asked.count, 4, "\(asked)")
        XCTAssertEqual(asked.first ?? -1, 0, accuracy: 30)
    }
    func testTurningIntoAnotherStreet() throws {
        var scout = RoadScout(cameras: cameras, signs: signs, vehicle: .motorbike), asked: [Double] = []
        for second in 0..<60 {
            // East to the crossing at 1500 m, then north.
            let m = 1200 + Double(second) * 10, isPast = m > 1500
            let here = isPast ? fix(1500, m - 1500, Double(second), course: 0) : fix(m, 0, Double(second))
            if scout.update(here, tiles: map.all).stretch != nil {
                asked.append(m)
                scout.learn(try isPast ? stretch([(1500, 0), (1500, 900)], [40]) : stretch([(1000, 0), (2200, 0)], [60]), now: here.time)
            }
            if second == 29 { XCTAssertEqual(scout.limit?.limit, 60) }
            if second == 45 {
                XCTAssertEqual(scout.street, "Lê Lợi")
                XCTAssertEqual(scout.limit?.limit, 40)
                XCTAssertEqual(scout.track?.length ?? 0, 750, accuracy: 100)
            }
        }
        XCTAssertEqual(asked.count, 2, "\(asked)")
    }
    /// Alleys have no name on the map: the street before them must not stay, and one bad place must not take a name away.
    func testARoadWithoutAName() {
        let map = HandMap(roads: [.init(name: "Trần Phú", points: [(-300, 0), (900, 0)]), .init(type: "minor", points: [(200, 0), (200, 900)])])
        let tiles = map.squares(at(0, 0), at(200, 500), at(200, 900))
        var scout = RoadScout(cameras: PlaceStore([]), signs: RoadSignStore([]), vehicle: .motorbike)
        XCTAssertNil(scout.street)
        for i in 0...20 { _ = scout.update(fix(Double(i) * 10, i == 9 ? 60 : 0, Double(i)), tiles: tiles) }
        XCTAssertEqual(scout.street, "Trần Phú")
        for i in 1...12 { _ = scout.update(fix(200, Double(i) * 10, 20 + Double(i), course: 0), tiles: tiles) }
        XCTAssertEqual(scout.street, "")
        // Without the map nobody knows, and nothing is claimed.
        for i in 13...20 { _ = scout.update(fix(200, Double(i) * 10, 20 + Double(i), course: 0), tiles: [:]) }
        XCTAssertEqual(scout.street, "")
        for i in 0...3 { _ = scout.update(fix(300 + Double(i) * 10, 0, 60 + Double(i)), tiles: tiles) }
        XCTAssertEqual(scout.street, "Trần Phú")
    }

    func testStandingStillAndPoorSignalsChangeNothing() throws {
        var scout = RoadScout(cameras: cameras, signs: signs, vehicle: .motorbike)
        for second in 0..<10 {
            if scout.update(fix(Double(second) * 10, 0, Double(second)), tiles: map.all).stretch != nil { scout.learn(try stretch([(-300, 0), (900, 0)], [60]), now: start) }
        }
        let before = scout.ahead(Set(RoadTopic.allCases))
        XCTAssertFalse(before.isEmpty)
        for second in 10..<200 { XCTAssertNil(scout.update(fix(95, 3, Double(second), speed: 0.3), tiles: map.all).stretch) }
        for second in 200..<220 { XCTAssertNil(scout.update(fix(95, 80, Double(second), course: 200, accuracy: 70), tiles: map.all).stretch) }
        XCTAssertEqual(scout.street, "Trần Phú")
        XCTAssertEqual(scout.limit?.limit, 60)
        XCTAssertEqual(scout.ahead(Set(RoadTopic.allCases)), before)
    }
    func testWithoutAMapThereAreStillCamerasAndLimits() throws {
        var scout = RoadScout(cameras: cameras, signs: signs, vehicle: .motorbike), asked: [Double] = [], words: [String] = []
        for second in 0..<120 {
            let x = Double(second) * 10, here = fix(x, 0, Double(second)), wants = scout.update(here, tiles: [:])
            if let question = wants.stretch {
                asked.append(x)
                XCTAssertLessThan(Track(question).length, 100, "only what has been ridden")
                scout.learn(try stretch([(max(x - 30, 0), 0), (x, 0)], [60]), now: here.time)
            }
            if second > 5 { XCTAssertEqual(scout.limit?.limit, 60, "\(second)") }
            if let word = scout.say(here, [.camera]) { words.append(word) }
        }
        XCTAssertEqual(scout.street, "Trần Phú")
        XCTAssertEqual(words, ["Sau 100 mét có camera đèn đỏ"])
        XCTAssertLessThanOrEqual(asked.count, 4, "\(asked)")
        // No answer: not again and again.
        var quiet = RoadScout(cameras: cameras, signs: signs, vehicle: .car), times = 0
        for second in 0..<100 {
            let here = fix(Double(second) * 10, 0, Double(second))
            if quiet.update(here, tiles: [:]).stretch != nil { times += 1; quiet.learn(nil, now: here.time) }
        }
        XCTAssertLessThanOrEqual(times, 4)
    }
    /// The real streets of District 3, along the route that comes with the app.
    func testTheRealRoadAhead() throws {
        func file(_ name: String, _ kind: String) throws -> Data { try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: kind, subdirectory: "Fixtures"))) }
        let route = try Route.parse(file("sample", "json"))[0], tile = try XCTUnwrap(VectorTile(Bytes(file("sample", "pbf")))), start = route.points[0]
        let net = RoadNet([VectorTile.Place(at: start): tile], around: start)
        var metres = 0.0
        for (from, to) in zip(route.maneuvers, route.maneuvers.dropFirst()) where to.at - from.at > 80 {
            let at = from.at + 40, (c, i) = route.position(at: at)
            let track = try XCTUnwrap(net.ahead([c], heading: Geo.bearing(route.points[i], route.points[i + 1])), from.text)
            for m in stride(from: at, to: min(to.at, at + 1190), by: 10) { XCTAssertLessThan(track.nearest(route.position(at: m).0)?.away ?? .infinity, 8, "\(from.text), \(Int(m)) m") }
            metres += to.at - at
        }
        XCTAssertGreaterThan(metres, 800)
    }
}
