import XCTest
@testable import NavCore

final class RuleTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func route(_ name: String = "route") throws -> Route {
        try Route.parse(Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))))[0]
    }
    private func fix(_ c: Coord, at t: Double, course: Double? = nil, speed: Double? = 10, accuracy: Double = 8) -> Fix {
        Fix(coord: c, accuracy: accuracy, speed: speed, course: course, time: start + t)
    }
    private func beside(_ r: Route, _ along: Double, _ meters: Double) -> Coord {
        let (c, i) = r.position(at: along)
        return Geo.move(c, bearing: Geo.bearing(r.points[i], r.points[i + 1]) + 90, meters: meters)
    }

    // MARK: Leaving the route

    func testTwoFixesApartMeanOffRoute() {
        var w = OffRouteWatch()
        let c = Coord(10.77, 106.7)
        XCTAssertEqual(w.judge(fix(c, at: 0), distance: 20), .onRoute)
        XCTAssertEqual(w.judge(fix(c, at: 1), distance: 60), .waiting)
        XCTAssertEqual(w.judge(fix(c, at: 1.5), distance: 60), .waiting, "0.5 s later is the same moment")
        XCTAssertEqual(w.judge(fix(c, at: 2), distance: 60), .left)
    }
    func testBackOnTheRouteStartsOver() {
        var w = OffRouteWatch()
        let c = Coord(10.77, 106.7)
        XCTAssertEqual(w.judge(fix(c, at: 0), distance: 60), .waiting)
        XCTAssertEqual(w.judge(fix(c, at: 1), distance: 10), .onRoute)
        XCTAssertEqual(w.judge(fix(c, at: 2), distance: 60), .waiting)
    }
    func testVagueFixesAndStandingProveNothing() {
        var w = OffRouteWatch()
        let c = Coord(10.77, 106.7)
        for i in 0..<10 { XCTAssertEqual(w.judge(fix(c, at: Double(i), accuracy: 45), distance: 90), .waiting) }
        for i in 10..<20 { XCTAssertEqual(w.judge(fix(c, at: Double(i), speed: 0.5), distance: 80), .waiting) }
        XCTAssertEqual(w.judge(fix(c, at: 20, accuracy: 30), distance: 44), .onRoute, "1.5 times the accuracy")
        // Standing still 300 m away is not a stop beside the road.
        XCTAssertEqual(w.judge(fix(c, at: 21, speed: 0), distance: 300), .waiting)
        XCTAssertEqual(w.judge(fix(c, at: 22, speed: 0), distance: 300), .left)
    }

    // MARK: Wrong way

    func testRidingBackwardsIsNoticedOnce() throws {
        let r = try route()
        var guide = Guide(r)
        var t = 0.0, noticed: [Double] = []
        // The middle of the longest stretch: near a junction the crossing road could be the one ridden.
        let (from, to) = try XCTUnwrap(zip(r.maneuvers, r.maneuvers.dropFirst()).max { $0.1.at - $0.0.at < $1.1.at - $1.0.at })
        let middle = (from.at + to.at) / 2
        _ = guide.update(fix(r.position(at: middle).0, at: -1))
        for m in stride(from: middle, to: middle - 100, by: -10) {
            let (c, i) = r.position(at: m)
            let (state, prompt) = guide.update(fix(c, at: t, course: Geo.bearing(r.points[i], r.points[i + 1]) + 180))
            guard case .onRoute = state else { return XCTFail("\(state)") }
            if guide.wrongWay { noticed.append(m); XCTAssertNil(prompt) }
            t += 1
        }
        XCTAssertEqual(noticed.first, middle - 10)
        let (c, i) = r.position(at: middle - 90)
        _ = guide.update(fix(c, at: t, course: Geo.bearing(r.points[i], r.points[i + 1])))
        XCTAssertFalse(guide.wrongWay)
    }
    func testWrongWayNeedsSpeedAndAccuracy() {
        var w = WrongWayWatch()
        for i in 0..<5 { w.judge(fix(Coord(10, 106), at: Double(i), course: 180, speed: 1.5), headings: [0]) }
        for i in 5..<10 { w.judge(fix(Coord(10, 106), at: Double(i), course: 180, accuracy: 35), headings: [0]) }
        for i in 10..<15 { w.judge(fix(Coord(10, 106), at: Double(i), course: 130), headings: [0]) }
        // The route uses this road both ways.
        for i in 15..<20 { w.judge(fix(Coord(10, 106), at: Double(i), course: 180), headings: [0, 178]) }
        XCTAssertFalse(w.active)
    }

    // MARK: GPS

    func testJumpsAreHeldBack() {
        var f = FixFilter()
        let home = Coord(10.77, 106.7)
        func away(_ m: Double) -> Coord { Geo.move(home, bearing: 90, meters: m) }
        XCTAssertTrue(f.accept(fix(home, at: 0)))
        XCTAssertFalse(f.accept(fix(home, at: -1)), "older than the last one")
        XCTAssertFalse(f.accept(fix(away(300), at: 1, accuracy: 60)))
        XCTAssertTrue(f.accept(fix(away(60), at: 2, accuracy: 60)))
        XCTAssertTrue(f.accept(fix(away(400), at: 3, accuracy: 10)), "a sharp fix is believed")
        XCTAssertFalse(f.accept(fix(away(900), at: 4, accuracy: 60)))
        XCTAssertTrue(f.accept(fix(away(900), at: 9, accuracy: 60)), "after a gap anything can be true")
        XCTAssertTrue(f.accept(fix(home, at: 10, accuracy: 25)), "much sharper than the last one")
        XCTAssertFalse(f.accept(fix(home, at: 11, accuracy: -1)))
    }

    // MARK: Speaking

    func testPromptDistances() throws {
        let r = try route()
        // The longest stretch between two turns.
        let pairs = zip(r.maneuvers, r.maneuvers.dropFirst())
        let (from, to) = try XCTUnwrap(pairs.max { $0.1.at - $0.0.at < $1.1.at - $1.0.at })
        XCTAssertGreaterThan(to.at - from.at, 700)
        for (speed, far, near, now) in [(10.0, 400.0, 120.0, 25.0), (20, 600, 240, 50), (3, 400, 100, 20)] {
            var guide = Guide(r)
            var heard: [(Double, Prompt)] = [], t = 0.0
            for m in stride(from: from.at + 6, to: to.at, by: 1) {
                let (c, i) = r.position(at: m)
                if let p = guide.update(fix(c, at: t, course: Geo.bearing(r.points[i], r.points[i + 1]), speed: speed)).1 { heard.append((to.at - m, p)) }
                t += 1
            }
            XCTAssertEqual(heard.count, 3, "\(speed) m/s")
            guard heard.count == 3 else { continue }
            XCTAssertEqual(heard[0].0, far, accuracy: 1.5)
            XCTAssertEqual(heard[1].0, near, accuracy: 1.5)
            XCTAssertEqual(heard[2].0, now, accuracy: 1.5)
            XCTAssertEqual(heard.map { $0.1.urgent }, [false, false, true])
        }
    }
    func testSpokenDistancesAreRoundedDown() {
        XCTAssertEqual(Say.distance(399), "350 mét")
        XCTAssertEqual(Say.distance(100), "100 mét")
        XCTAssertEqual(Say.distance(99), "90 mét")
        XCTAssertEqual(Say.distance(4), "10 mét")
        XCTAssertEqual(Say.distance(1240), "1,2 ki lô mét")
    }
    func testMapStylesSpeakVietnamese() throws {
        for style in MapStyle.allCases {
            let raw = try XCTUnwrap(style.bundled, style.rawValue)
            for (buildings, terrain) in [(true, true), (false, false)] {
                let text = try style.adapted(raw, buildings: buildings, terrain: terrain)
                XCTAssertFalse(text.contains("name_en"), style.rawValue)
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
                let layers = try XCTUnwrap(json["layers"] as? [[String: Any]]), sources = try XCTUnwrap(json["sources"] as? [String: Any])
                let ids = layers.compactMap { $0["id"] as? String }
                XCTAssertEqual(Set(ids).count, layers.count, "a style with a name twice does not load")
                for layer in layers { if let source = layer["source"] as? String { XCTAssertNotNil(sources[source], source) } }
                XCTAssertEqual(layers.contains { $0["type"] as? String == "fill-extrusion" }, buildings)
                XCTAssertEqual(layers.contains { $0["type"] as? String == "hillshade" }, terrain)
                XCTAssertEqual(sources["terrain"] != nil, terrain)
                XCTAssertTrue(ids.contains("vietnam-seas"))
                // Labels of other countries' claims are kept off the islands.
                for layer in layers where layer["source-layer"] as? String == "place" {
                    let filter = String(decoding: try JSONSerialization.data(withJSONObject: layer["filter"] ?? []), as: UTF8.self)
                    XCTAssertTrue(filter.contains("within"), layer["id"] as? String ?? "")
                }
                // Houses stand on the streets, names float above the houses.
                if buildings, let house = ids.firstIndex(of: "buildings-3d") {
                    XCTAssertFalse(layers[(house + 1)...].contains { ["fill", "line"].contains($0["type"] as? String) }, style.rawValue)
                }
                // The map puts routes and signs right below the first name of a street.
                let street = try XCTUnwrap(layers.firstIndex { $0["source-layer"] as? String == "transportation_name" }, style.rawValue)
                XCTAssertEqual(layers[street...].filter { $0["type"] as? String != "symbol" }.map { $0["id"] as? String }, ["vietnam-island-marks"], style.rawValue)
            }
        }
        XCTAssertThrowsError(try MapStyle.dark.adapted(Data("[]".utf8), buildings: true, terrain: true))
        XCTAssertThrowsError(try MapStyle.dark.adapted(Data("<html>".utf8), buildings: true, terrain: true))
    }
    func testOneSpellingOfStreetNames() {
        XCTAssertEqual(StreetName.clean("Đường Ðiện Biên Phủ"), "Điện Biên Phủ")
        XCTAssertEqual(StreetName.clean("Đường Lê Lợi"), "Lê Lợi")
        XCTAssertEqual(CityName.vietnamese("Ho Chi Minh City"), "Thành phố Hồ Chí Minh")
        XCTAssertEqual(CityName.vietnamese("Thủ Đức"), "Thủ Đức")
        XCTAssertEqual(StreetName.clean("Le\u{302} Lo\u{31B}\u{323}i").unicodeScalars.count, 6)
        for name in ["Đường số 5", "Đường Số 5", "Đường 3 Tháng 2", "Đường D2", "Đường sách Nguyễn Văn Bình", "Hẻm 202 Võ Văn Tần", "QL1A", ""] {
            XCTAssertEqual(StreetName.clean(name), name)
        }
    }
    func testAStretchOfRoad() throws {
        // 100 m to the east, 200 m to the north, 100 m to the east again.
        let a = Coord(10.77, 106.70), b = Geo.move(a, bearing: 90, meters: 100), c = Geo.move(b, bearing: 0, meters: 200), d = Geo.move(c, bearing: 90, meters: 100)
        let shape = String(decoding: try JSONEncoder().encode(Geo.encodePolyline6([a, b, c, d])), as: UTF8.self)
        let answer = #"{"shape":\#(shape),"edges":[{"names":["Pasteur"],"begin_shape_index":0,"end_shape_index":1,"speed_limit":60,"road_class":"secondary"},"#
            + #"{"names":["Pasteur"],"begin_shape_index":1,"end_shape_index":2,"speed_limit":40,"road_class":"secondary"},"#
            + #"{"density":15,"lane_count":3,"traversability":"forward","begin_shape_index":2,"end_shape_index":3,"road_class":"tertiary","names":["Nguyễn Huệ","Đường Nguyễn Huệ"]}]}"#
        let s = try SpeedRules.stretch(Data(answer.utf8), vehicle: .motorbike)
        XCTAssertEqual(s.track.length, 400, accuracy: 1)
        XCTAssertEqual([50, 250, 350].map { s.name(at: $0) }, ["Pasteur", "Pasteur", "Nguyễn Huệ"])
        XCTAssertEqual([50, 250, 350].map { s.limit(at: $0)?.limit }, [60, 40, 60], "one way with three lanes in town")
        XCTAssertEqual([50, 250, 350].map { s.limit(at: $0)?.posted }, [true, true, false])
        XCTAssertEqual(s.posts.map(\.limit), [40], "a guess is not a sign")
        XCTAssertEqual(s.posts.first?.at ?? 0, 100, accuracy: 1)
        XCTAssertEqual(try SpeedRules.stretch(Data(answer.utf8), vehicle: .moped).limit(at: 350)?.limit, 40)
        for broken in [#"{"error":"no path"}"#, #"{"edges":[]}"#, #"{"shape":"","edges":[]}"#] {
            XCTAssertThrowsError(try SpeedRules.stretch(Data(broken.utf8), vehicle: .car))
        }
        let body = try JSONSerialization.jsonObject(with: SpeedRules.request(stretch: [a, b], vehicle: .car)) as? [String: Any]
        XCTAssertEqual((body?["shape"] as? [[String: Double]])?.count, 2)
        XCTAssertTrue(((body?["filters"] as? [String: Any])?["attributes"] as? [String])?.contains("shape") ?? false)
    }
    func testSpeedWarningRepeatsEveryMinute() {
        var w = SpeedWatch()
        func over(_ kph: Double, _ t: Double) -> Bool { w.update(kph: kph, limit: 50, now: start + t) }
        XCTAssertFalse(over(53, 0)); XCTAssertFalse(over(53, 10), "3 km/h over is still the speedometer")
        XCTAssertFalse(over(54, 11)); XCTAssertFalse(over(54, 13)); XCTAssertTrue(over(54, 14))
        XCTAssertFalse(over(54, 73)); XCTAssertTrue(over(54, 74))
        XCTAssertFalse(over(50, 75)); XCTAssertFalse(over(54, 76)); XCTAssertTrue(over(54, 79))
        XCTAssertFalse(w.update(kph: 54, limit: nil, now: start + 200))
    }
    func testLowerPostedLimitIsToldOnce() {
        let s = [SpeedSection(from: 0, to: 1000, limit: 60, posted: true), SpeedSection(from: 1000, to: 1500, limit: 40, posted: true),
                 SpeedSection(from: 1500, to: 2000, limit: 60, posted: true), SpeedSection(from: 2000, to: 3000, limit: 50, posted: false)]
        var w = LimitAhead()
        XCTAssertNil(w.update(along: 800, speed: 10, sections: s))
        XCTAssertEqual(w.update(along: 901, speed: 10, sections: s)?.limit, 40)
        XCTAssertNil(w.update(along: 950, speed: 10, sections: s))
        XCTAssertNil(w.update(along: 1450, speed: 10, sections: s), "60 is higher")
        XCTAssertNil(w.update(along: 1950, speed: 10, sections: s), "a guess is not worth saying")
    }
    func testBrakingForACamera() {
        let now = Date(timeIntervalSince1970: 0)
        func camera(_ meters: Double, _ limit: String = "", id: String = "a") -> CameraAlert {
            CameraAlert(camera: Place(id: id, kind: .camera, coord: Coord(0, 0), name: "", detail: limit), meters: meters)
        }
        var w = BrakeWatch()
        XCTAssertNil(w.update(nil, kph: 70, limit: 50, now: now))
        XCTAssertNil(w.update(camera(300), kph: 70, limit: 50, now: now), "too early")
        XCTAssertNil(w.update(camera(100), kph: 52, limit: 50, now: now), "GPS is not that exact")
        XCTAssertNil(w.update(camera(100), kph: 70, limit: nil, now: now), "nobody knows the limit")
        XCTAssertNil(w.update(camera(30), kph: 70, limit: 50, now: now), "too late")
        XCTAssertEqual(w.update(camera(120), kph: 60, limit: 50, now: now), "Giảm tốc. Camera sau 100 mét, tối đa 50")
        XCTAssertNil(w.update(camera(80), kph: 60, limit: 50, now: now), "once is enough")
        XCTAssertEqual(w.update(camera(120, "40", id: "b"), kph: 60, limit: 80, now: now), "Giảm tốc. Camera sau 100 mét, tối đa 40", "its own limit counts")
        XCTAssertNotNil(w.update(camera(120), kph: 60, limit: 50, now: now.addingTimeInterval(400)), "on the way back")
    }
    func testCameraLeadFollowsSpeed() throws {
        let r = try route()
        let store = PlaceStore([Place(id: "c", kind: .camera, coord: r.position(at: 3000).0, name: "")])
        for (speed, lead) in [(5.0, 150.0), (20, 300), (40, 500)] {
            var w = CameraWatch()
            w.setRoute(r, cameras: store)
            XCTAssertNil(w.ahead(along: 3000 - lead - 2, speed: speed))
            XCTAssertEqual(w.ahead(along: 3000 - lead + 2, speed: speed)?.announce, true)
        }
        var late = CameraWatch()
        late.setRoute(r, cameras: store)
        XCTAssertEqual(late.ahead(along: 2965, speed: 10)?.announce, false)
        XCTAssertTrue(CameraWatch.faces(Place(id: "", kind: .camera, coord: Coord(0, 0), name: "", heading: 0), travel: 45))
        XCTAssertFalse(CameraWatch.faces(Place(id: "", kind: .camera, coord: Coord(0, 0), name: "", heading: 0), travel: 46))
    }
    /// The published list, and a real road past nine of its junctions.
    func testJunctionCamerasOnDienBienPhu() throws {
        let store = try PlaceStore(json: Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "cameras", withExtension: "json", subdirectory: "Fixtures"))))
        let listed = store.all.filter { $0.source?.name.hasPrefix("Phòng CSGT TP.HCM") == true }
        XCTAssertEqual(listed.count, 28)
        XCTAssertTrue(listed.allSatisfy { $0.camera == .ai && !$0.name.isEmpty && $0.source?.day == "18/11/2025" })
        let expected = Set(listed.filter { $0.name.hasPrefix("Điện Biên Phủ") }.map(\.name))
        XCTAssertEqual(expected.count, 9)

        let r = try route("dienbienphu")
        var w = CameraWatch(), free = CameraWatch()
        w.setRoute(r, cameras: store)
        var told: [String] = [], toldFree: [String] = []
        for m in stride(from: 0.0, to: r.length, by: 5) {
            if let hit = w.ahead(along: m, speed: 9), hit.announce { told.append(hit.0.camera.name) }
            let here = r.position(at: m).0
            if let hit = free.ahead(fix(here, at: m / 9, course: Geo.bearing(here, r.position(at: m + 5).0), speed: 9), cameras: store), hit.announce {
                toldFree.append(hit.0.camera.name)
            }
        }
        XCTAssertEqual(told.count, 9, "each one once: \(told)")
        XCTAssertEqual(Set(told), expected, "only those of this road")
        XCTAssertEqual(toldFree.count, Set(toldFree).count)
        XCTAssertTrue(Set(toldFree).isSubset(of: expected), "without a route: \(toldFree)")
        XCTAssertGreaterThanOrEqual(toldFree.count, 8, "\(toldFree)")
    }
    func testWideJunctionsReachFurther() throws {
        let r = try route()
        let (spot, i) = r.position(at: 2000)
        let side = Geo.bearing(r.points[i], r.points[i + 1]) + 90
        let off = Coord(spot.lat + 42 * cos(side * .pi / 180) / Geo.metersPerDegree,
                        spot.lon + 42 * sin(side * .pi / 180) / Geo.metersPerDegree / cos(spot.lat * .pi / 180))
        for (reach, isMet) in [(Place.usualReach, false), (50, true)] {
            var w = CameraWatch()
            w.setRoute(r, cameras: PlaceStore([Place(id: "c", kind: .camera, coord: off, name: "", reach: reach)]))
            XCTAssertEqual(w.next(along: 1900) != nil, isMet)
        }
    }
    func testPlacesOldAndNew() throws {
        let old = try PlaceStore(json: Data(#"{"date":"2026-12-22","source":"x","places":[{"k":"camera","a":10.9,"o":106.8,"d":"60"},{"k":"fuel","a":10.8,"o":106.7,"n":"A"}]}"#.utf8))
        XCTAssertEqual(old.all.map(\.camera), [.speed, .other])
        XCTAssertNil(old.all[0].source)
        XCTAssertEqual(old.all[0].reach, 30)
        let new = try PlaceStore(json: Data(#"{"date":"2026-12-23","sources":[{"name":"N","link":"https://a.vn","date":"2025-11-18"}],"places":[{"k":"camera","a":1,"o":2,"t":"red","h":90,"r":50,"s":0},{"k":"camera","a":1,"o":2,"t":"laser","s":7}]}"#.utf8))
        XCTAssertEqual(new.all.map(\.camera), [.red, .other], "a kind of a later version is still a camera")
        XCTAssertEqual(new.all[0].source?.name, "N")
        XCTAssertNil(new.all[1].source)
        XCTAssertEqual(new.reach, 50)
    }
    func testOldSources() {
        func old(_ date: String) -> Bool { PlaceSource(name: "", link: "", date: date).isOld(on: Date(timeIntervalSince1970: 1_798_000_000)) }  // 23/12/2026
        XCTAssertEqual(["2021-03-11", "2023-12-01", "2024-12-20", "2024-12-30", "2025-11-18", ""].map(old), [true, true, true, false, false, false])
    }
    func testWhatTheVoiceSaysAboutCameras() {
        func says(_ kind: CameraKind, _ limit: String = "") -> String {
            CameraAlert(camera: Place(id: "", kind: .camera, coord: Coord(0, 0), name: "", detail: limit, camera: kind), meters: 310).spoken
        }
        XCTAssertEqual(says(.red), "Sau 300 mét có camera đèn đỏ")
        XCTAssertEqual(says(.ai), "Sau 300 mét có camera AI")
        XCTAssertEqual(says(.other), "Sau 300 mét có camera")
        XCTAssertEqual(says(.speed, "60"), "Sau 300 mét có camera, tốc độ tối đa 60")
    }

    // MARK: Trips

    func testRouteWithStops() throws {
        let r = try route("stops")
        XCTAssertEqual(r.stops.count, 2)
        XCTAssertEqual(r.length, 5986, accuracy: 40)
        XCTAssertEqual(r.stops[0], 746, accuracy: 10)
        XCTAssertEqual(r.stops[1], 746 + 2717, accuracy: 25)
        XCTAssertEqual(r.maneuvers.filter { $0.turn == .stop }.map(\.text), ["Đến điểm dừng 1", "Đến điểm dừng 2"])
        XCTAssertEqual(r.maneuvers.filter { $0.turn == .depart }.count, 1)
        XCTAssertEqual(r.maneuvers.filter { $0.turn == .arrive }.count, 1)
        XCTAssertEqual(r.secondsLeft(from: 0), r.seconds, accuracy: 1)
        XCTAssertEqual(Geo.decodePolyline6(r.shape), r.points)

        var guide = Guide(r)
        var heard: [String] = [], passed: [Int] = [], arrived = false, t = 0.0
        for m in stride(from: 0, through: r.length, by: 8) {
            let (c, i) = r.position(at: m)
            let (state, prompt) = guide.update(fix(c, at: t, course: Geo.bearing(r.points[i], r.points[i + 1]), speed: 8))
            if let prompt { heard.append(prompt.text) }
            if guide.stopsPassed != passed.last ?? 0 { passed.append(guide.stopsPassed) }
            if state == .arrived { arrived = true; break }
            guard case .onRoute = state else { return XCTFail("\(state) at \(m)") }
            t += 1
        }
        XCTAssertTrue(arrived)
        XCTAssertEqual(passed, [1, 2])
        XCTAssertTrue(heard.contains { $0.hasPrefix("Đến điểm dừng 1") }, "\(heard)")
        XCTAssertFalse(heard.contains("Đến nơi"), "arriving has its own message")
    }
    func testStandingAtAStopCounts() throws {
        let r = try route("stops")
        var guide = Guide(r)
        _ = guide.update(fix(r.position(at: 600).0, at: 0))
        let door = Geo.move(r.position(at: r.stops[0]).0, bearing: 45, meters: 30)
        _ = guide.update(fix(door, at: 60, speed: 6))
        let rolling = guide.stopsPassed
        _ = guide.update(fix(door, at: 61, speed: 0))
        XCTAssertLessThanOrEqual(rolling, 1)
        XCTAssertEqual(guide.stopsPassed, 1)
    }
    func testRequestBody() throws {
        func body(_ n: Int, _ v: Vehicle, _ o: RouteOptions) throws -> [String: Any] {
            let places = (0..<n).map { Coord(10 + Double($0), 106) }
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Route.request(places, heading: -90, vehicle: v, options: o, alternates: 2)) as? [String: Any])
        }
        var o = RouteOptions()
        o.style = .small
        o.avoidTolls = true
        let bike = try body(4, .motorbike, o), car = try body(2, .car, o)
        XCTAssertEqual((bike["locations"] as? [[String: Any]])?.count, 4)
        XCTAssertEqual((bike["locations"] as? [[String: Any]])?[0]["heading"] as? Int, 270)
        XCTAssertEqual(bike["alternates"] as? Int, 0)
        XCTAssertEqual(car["alternates"] as? Int, 2)
        XCTAssertThrowsError(try Route.request([Coord(1, 1)], heading: nil, vehicle: .car, options: o, alternates: 0))
    }

    func testResumeLastsTwentyMinutes() throws {
        let trip = Trip(to: SavedPlace(name: "A", address: "", coord: Coord(10, 106)))
        let r = RideResume(trip: trip, savedAt: start)
        XCTAssertTrue(r.isFresh(start + 1200))
        XCTAssertFalse(r.isFresh(start + 1201))
        XCTAssertFalse(r.isFresh(start - 1))
        XCTAssertEqual(try JSONDecoder().decode(RideResume.self, from: JSONEncoder().encode(r)), r)
    }
    func testPassedStopsDropOut() {
        let p = (0..<4).map { SavedPlace(name: "\($0)", address: "", coord: Coord(10 + Double($0), 106)) }
        let trip = Trip(to: p[3], stops: [p[1], p[2]], start: p[0])
        XCTAssertEqual(trip.points(from: Coord(0, 1)).map(\.lat), [10, 11, 12, 13])
        XCTAssertEqual(trip.rest(after: 1).points(from: Coord(0, 1)).map(\.lat), [0, 12, 13])
    }

    // MARK: Roads on the phone

    private func tar(_ files: [(String, Data)], cut: Int = 0) throws -> URL {
        var out = Data()
        for (name, body) in files {
            var head = [UInt8](repeating: 0, count: 512)
            head.replaceSubrange(0..<name.utf8.count, with: Array(name.utf8))
            head.replaceSubrange(124..<135, with: Array(String(format: "%011o", body.count).utf8))
            head.replaceSubrange(257..<262, with: Array("ustar".utf8))
            out += Data(head) + body + Data(count: (512 - body.count % 512) % 512)
        }
        out += Data(count: 1024)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tar")
        try out.dropLast(cut).write(to: url)
        return url
    }
    func testRoadFile() throws {
        let about = Data(#"{"name":"Miền Nam","date":"2026-12-22","box":[104,8,110,12.75]}"#.utf8)
        let files = [("index.bin", Data(count: 48)), ("0/002/906.gph", Data(count: 700)), ("2/000/519/120.gph", Data(count: 512)), ("about.json", about)]
        let road = try RoadData.read(tar(files))
        XCTAssertEqual(road.name, "Miền Nam")
        XCTAssertTrue(road.covers(Coord(10.77, 106.7)))
        XCTAssertFalse(road.covers(Coord(21.03, 105.85)))
        func problem(_ url: URL) -> RoadData.Problem? {
            do { _ = try RoadData.read(url); return nil } catch { return error as? RoadData.Problem }
        }
        XCTAssertEqual(problem(try tar(files, cut: 1500)), .cutShort)
        XCTAssertEqual(problem(try tar(files, cut: 1024)), .cutShort)
        XCTAssertEqual(problem(try tar(files, cut: 100_000)), .notRoads)
        // Some other tar, one without tiles, one without a word about itself, and no tar at all.
        XCTAssertEqual(problem(try tar([("photo.jpg", Data(count: 9))])), .notRoads)
        XCTAssertEqual(problem(try tar([files[0], files[3]])), .notRoads)
        XCTAssertEqual(problem(try tar(Array(files.prefix(3)))), .notRoads)
        let text = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(repeating: 65, count: 5000).write(to: text)
        XCTAssertEqual(problem(text), .notRoads)
    }
}
