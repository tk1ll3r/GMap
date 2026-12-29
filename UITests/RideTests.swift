import CoreLocation
import NavCore
import XCTest

/// Uses the app like a rider would, in the simulator, and photographs every screen.
/// Needs the network: map, search and routes are the real ones.
///
/// Letters are as large as on the phone this app is made for; `testByDay` looks at the usual size, on white.
final class RideTests: XCTestCase {
    private static var wasAsked = false
    private var asked: Bool { get { Self.wasAsked } set { Self.wasAsked = newValue } }
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    /// In front of the Municipal Theatre in Ho Chi Minh City.
    private let home = Coord(10.7767, 106.7032)

    override func setUp() {
        continueAfterFailure = true
        stand(home)
    }

    private func shot(_ name: String, after seconds: TimeInterval = 0) {
        if seconds > 0 { Thread.sleep(forTimeInterval: seconds) }
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
    private func stand(_ c: Coord, course: Double = 0, speed: Double = 0) {
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon), altitude: 8, horizontalAccuracy: 5, verticalAccuracy: 5,
            course: course, speed: speed, timestamp: Date()))
    }
    private func tap(_ element: XCUIElement, _ what: String, wait: TimeInterval = 15) {
        XCTAssertTrue(element.waitForExistence(timeout: wait), "\(what) is missing")
        if element.exists { element.tap() }
    }
    /// A line or card, whose words go on with how things stand.
    private func line(_ start: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }
    private func text(_ part: String) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }
    private func tab(_ name: String) { tap(app.tabBars.buttons[name], "tab \(name)") }
    private func back() { app.navigationBars.buttons.firstMatch.tap() }
    /// Along a row that goes sideways, until the element is in sight. An element outside the screen cannot even be asked whether it can be touched.
    private func slide(to element: XCUIElement, beside other: XCUIElement) {
        let height = other.frame.midY / app.frame.height
        func spot(_ x: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: height)) }
        for _ in 0..<5 where element.frame.maxX > app.frame.maxX { spot(0.8).press(forDuration: 0.05, thenDragTo: spot(0.2)) }
    }
    /// Down the page until the element can be touched.
    private func scroll(back element: XCUIElement) { for _ in 0..<5 where !(element.exists && element.isHittable) { app.swipeDown() } }
    private func scroll(to element: XCUIElement) { for _ in 0..<5 where !(element.exists && element.isHittable) { app.swipeUp() } }

    private func launch(_ more: [String] = [], size: String = "XXXL", look: String = "dark") {
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)", "-appearance", look] + more
        app.launch()
        let allow = springboard.buttons["Allow While Using App"]
        // A simulator that has just started may lose the question. The app asks again when it comes back.
        for _ in 0..<4 where !asked {
            if allow.waitForExistence(timeout: 12) {
                allow.tap()
                asked = true
            } else {
                XCUIDevice.shared.press(.home)
                app.activate()
            }
        }
        stand(home)
    }

    /// The road the app is most likely to take: the same question to the same server.
    private func road(from start: Coord? = nil, to end: Coord) throws -> Route {
        var request = URLRequest(url: URL(string: "https://valhalla1.openstreetmap.de/route")!)
        request.httpMethod = "POST"
        request.httpBody = try Route.request([start ?? home, end], heading: nil, vehicle: .motorbike, options: RouteOptions(ferries: .never), alternates: 2)
        var answer: Data?
        let done = expectation(description: "route")
        URLSession.shared.dataTask(with: request) { data, _, _ in answer = data; done.fulfill() }.resume()
        wait(for: [done], timeout: 30)
        return try Route.parse(try XCTUnwrap(answer))[0]
    }
    private func ride(_ route: Route, from: Double, seconds: Int, speed: Double = 9) -> Double {
        var meters = from
        for _ in 0..<seconds {
            let here = route.position(at: meters).0
            stand(here, course: Geo.bearing(here, route.position(at: meters + 5).0), speed: speed)
            Thread.sleep(forTimeInterval: 0.9)
            meters += speed
        }
        return meters
    }

    /// Điện Biên Phủ from Lê Quý Đôn to Pasteur, both on the list of the police.
    private let lastCamera = Coord(10.782395, 106.689669), nextCamera = Coord(10.78436, 106.691657)
    private var cameraAhead: XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Camera AI sau'")).firstMatch }
    private func rideToTheCamera() {
        let (from, to) = (lastCamera, nextCamera)
        for step in 0..<18 {
            let done = (100 + 9 * Double(step)) / Geo.distance(from, to)
            stand(Coord(from.lat + (to.lat - from.lat) * done, from.lon + (to.lon - from.lon) * done), course: Geo.bearing(from, to), speed: 9)
            Thread.sleep(forTimeInterval: 0.9)
        }
    }

    private var search: XCUIElement { app.buttons["Tìm địa điểm hoặc địa chỉ"] }
    /// Opens the search, types and takes the first result that fits.
    private func find(_ words: String, _ part: String, pictures: Bool = false) {
        tap(search, "search bar")
        choose(words, part, pictures: pictures)
    }
    private func choose(_ words: String, _ part: String, pictures: Bool = false) {
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        if pictures { shot("02 tìm kiếm", after: 1) }
        // On a slow machine the letters would come before the field is ready for them.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 10) { field.tap() }
        field.typeText(words)
        // Until the answer comes, the list holds places of earlier rides, which may have the same name.
        Thread.sleep(forTimeInterval: 3)
        let results = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", part))
        XCTAssertTrue(results.firstMatch.waitForExistence(timeout: 20), "no search results")
        if pictures { shot("03 kết quả") }
        // The page below may have a button of the same name.
        let result = results.allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(result, "the result is covered")
        result?.tap()
    }

    func testARide() throws {
        launch()
        shot("01 mở app", after: 6)

        find("Dinh Độc Lập", "Dinh Độc Lập", pictures: true)
        XCTAssertTrue(app.buttons["Chỉ đường"].waitForExistence(timeout: 10))
        shot("04 địa điểm", after: 3)
        app.buttons["Chỉ đường"].tap()
        XCTAssertTrue(app.buttons["Bắt đầu"].waitForExistence(timeout: 30), "no route")
        shot("05 chọn tuyến", after: 3)
        app.buttons["Bắt đầu"].tap()
        XCTAssertTrue(app.buttons["Kết thúc"].waitForExistence(timeout: 10), "the ride does not start")

        let route = try road(to: Coord(10.7770, 106.6953))
        var meters = ride(route, from: 0, seconds: 12)
        shot("06 đang đi")
        // iOS closes the app in the middle of the ride: it has to offer to go on.
        app.terminate()
        app.launch()
        tap(app.buttons["Đi tiếp"], "offer to go on")
        XCTAssertTrue(app.buttons["Kết thúc"].waitForExistence(timeout: 30), "the ride does not go on")
        meters = ride(route, from: meters, seconds: 8)
        shot("07 đi tiếp")
        XCUIDevice.shared.orientation = .landscapeLeft
        meters = ride(route, from: meters, seconds: 4)
        shot("07b nằm ngang")
        XCUIDevice.shared.orientation = .portrait

        // In the background the ride goes on: Dynamic Island, then the lock screen.
        XCUIDevice.shared.press(.home)
        meters = ride(route, from: meters, seconds: 6)
        shot("08 app chạy nền")
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        Thread.sleep(forTimeInterval: 1)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        meters = ride(route, from: meters, seconds: 4)
        shot("09 màn hình khoá")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["Kết thúc"].waitForExistence(timeout: 10), "the ride did not survive the background")

        // Two streets away: a new route has to come.
        let away = Geo.move(route.position(at: meters).0, bearing: 45, meters: 180)
        for i in 0..<14 {
            stand(Geo.move(away, bearing: 45, meters: Double(i) * 8), course: 45, speed: 8)
            Thread.sleep(forTimeInterval: 0.9)
        }
        shot("10 lệch đường")

        end(picture: "11 hỏi kết thúc")
        tap(app.buttons["Nơi đã lưu và gần đây"], "open the panel")
        shot("11b khung mở", after: 1)
    }
    /// The question comes with a button of the same name as the one that asked it.
    private func end(picture: String? = nil) {
        let stop = app.buttons["Kết thúc"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "no stop button")
        let place = stop.frame
        stop.tap()
        Thread.sleep(forTimeInterval: 1.5)
        if let picture { shot(picture) }
        let answer = app.buttons.matching(identifier: "Kết thúc").allElementsBoundByIndex.first { abs($0.frame.midY - place.midY) > 20 }
        XCTAssertNotNil(answer, "no question")
        answer?.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 10), "the ride does not end")
    }

    /// Roads of another kind, another route in the middle of a ride, and a map that comes back to the rider by itself.
    func testOtherRoutes() throws {
        launch()
        let airport = Coord(10.8155, 106.664)
        share("https://www.google.com/maps/place/S%C3%A2n+bay/@10.77,106.70,17z/data=!4m6!3m5!1s0x1:0x2!8m2!3d\(airport.lat)!4d\(airport.lon)")
        tap(app.buttons["Chỉ đường"], "directions", wait: 20)
        XCTAssertTrue(app.buttons["Bắt đầu"].waitForExistence(timeout: 30), "no route")
        let cards = app.buttons.matching(NSPredicate(format: "label CONTAINS 'chỗ rẽ'"))
        XCTAssertTrue(app.descendants(matching: .any)["Đang tìm thêm tuyến"].firstMatch.waitForNonExistence(timeout: 40), "the search for more routes does not end")
        XCTAssertGreaterThan(cards.count, 2, "hardly a choice")
        XCTAssertTrue(cards.element(boundBy: 0).label.contains("Cân bằng"), "another kind of road leads: \(cards.element(boundBy: 0).label)")
        shot("80 các tuyến", after: 4)
        let small = app.buttons["Đường nhỏ"].firstMatch, balanced = app.buttons["Cân bằng"].firstMatch
        slide(to: small, beside: balanced)
        tap(small, "small roads")
        shot("81 đường nhỏ", after: 3)
        XCTAssertTrue(cards.element(boundBy: 0).label.contains("Đường nhỏ"), "small roads do not lead: \(cards.element(boundBy: 0).label)")
        tap(balanced, "balanced")
        tap(app.buttons["Bắt đầu"], "start")
        XCTAssertTrue(app.buttons["Kết thúc"].waitForExistence(timeout: 10), "the ride does not start")

        // A finger moves the map away; some seconds later it is back.
        let route = try road(to: airport), here = app.buttons["Về vị trí của tôi"]
        var meters = ride(route, from: 0, seconds: 8)
        XCTAssertTrue(here.isSelected, "the map does not follow")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.55)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.35)))
        XCTAssertFalse(here.isSelected, "the map does not let go")
        shot("82 bản đồ kéo tay")
        meters = ride(route, from: meters, seconds: 11)
        XCTAssertTrue(here.isSelected, "the map does not come back")
        shot("82b bản đồ tự về")

        // Slowly, so that no turn is behind the rider before it is chosen.
        tap(app.buttons["Đổi tuyến"], "other ways")
        let searching = app.descendants(matching: .any)["Đang tìm đường khác"].firstMatch
        let offer = app.buttons.matching(NSPredicate(format: "label CONTAINS ' km' AND label CONTAINS 'qua ' AND NOT label CONTAINS 'Tuyến đang đi'")).firstMatch
        for _ in 0..<16 where !offer.exists || searching.exists { meters = ride(route, from: meters, seconds: 1, speed: 3) }
        XCTAssertTrue(offer.exists, "no other way")
        shot("83 đổi tuyến")
        offer.tap()
        XCTAssertTrue(app.buttons["Đổi tuyến"].waitForExistence(timeout: 5), "the list does not close")
        _ = ride(route, from: meters, seconds: 3, speed: 3)
        XCTAssertTrue(here.isSelected, "the map does not go back to the rider")
        shot("84 tuyến mới")
        end()
    }

    func testATripWithAStop() {
        launch()
        find("Dinh Độc Lập", "Dinh Độc Lập")
        tap(app.buttons["Chỉ đường"], "directions")
        tap(app.buttons["Sửa điểm đi và điểm dừng"], "trip editor", wait: 30)
        tap(app.buttons["Thêm điểm dừng"], "add a stop")
        choose("Chợ Bến Thành", "Chợ Bến Thành")
        XCTAssertTrue(app.buttons["Tìm đường"].waitForExistence(timeout: 5))
        shot("12 điểm dừng", after: 1)
        app.buttons["Tìm đường"].tap()
        XCTAssertTrue(app.buttons["Bắt đầu"].waitForExistence(timeout: 30), "no route through the stop")
        shot("13 tuyến qua điểm dừng", after: 3)
    }

    /// Stores the map along a route. Then, without a network, map, search and routes have to come from the phone.
    func testWithoutANetwork() throws {
        // Every step needs the one before.
        continueAfterFailure = false
        let roads = try XCTUnwrap(Bundle(for: RideTests.self).path(forResource: "saigon", ofType: "tar"))
        launch(["-roads", roads])
        find("Dinh Độc Lập", "Dinh Độc Lập")
        tap(app.buttons["Chỉ đường"], "directions")
        tap(app.buttons["Tải bản đồ dọc tuyến"], "download of the map", wait: 30)
        shot("30 đang tải", after: 3)
        XCTAssertTrue(text("Bản đồ dọc tuyến đã có trên máy").waitForExistence(timeout: 90), "the download does not end")
        shot("31 đã tải")

        app.terminate()
        app.launchArguments += ["-pretendOffline", "YES"]
        app.launch()
        stand(home)
        shot("32 mất mạng", after: 5)
        find("dinh doc lap", "Dinh Độc Lập")
        XCTAssertTrue(app.buttons["Chỉ đường"].waitForExistence(timeout: 5), "no place without a network")
        shot("33 tìm được nơi đến")
        tap(app.buttons["Chỉ đường"], "directions")
        XCTAssertTrue(text("Tìm trên máy").waitForExistence(timeout: 20), "no route without a network")
        shot("34 tìm đường trên máy", after: 2)
        tap(app.buttons["Bắt đầu"], "start")
        let route = try road(to: Coord(10.7770, 106.6953))
        let meters = ride(route, from: 0, seconds: 10)
        shot("35 đang đi, không mạng")
        let away = Geo.move(route.position(at: meters).0, bearing: 45, meters: 180)
        for i in 0..<12 {
            stand(Geo.move(away, bearing: 45, meters: Double(i) * 8), course: 45, speed: 8)
            Thread.sleep(forTimeInterval: 0.9)
        }
        shot("36 tìm lại đường, không mạng")
        end()

        tab("Cài đặt")
        tap(line("Bản đồ offline"), "offline page")
        shot("37 bản đồ offline", after: 2)
        tap(app.buttons["Thêm vùng"], "add an area")
        shot("38 thêm vùng", after: 3)
    }

    /// At 30 km/h without moving: along the chosen route, then along the one that comes with the app.
    func testATrialRide() {
        launch()
        find("Dinh Độc Lập", "Dinh Độc Lập")
        tap(app.buttons["Chỉ đường"], "directions")
        tap(app.buttons["Chạy thử 30 km/h"], "trial", wait: 30)
        XCTAssertTrue(text("Đang chạy thử").waitForExistence(timeout: 10), "the trial does not start")
        shot("15 chạy thử", after: 14)
        end()
        tab("Đồng hồ")
        let trial = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Chạy thử 30 km/h'")).firstMatch
        scroll(to: trial)
        tap(trial, "sample trial")
        XCTAssertTrue(text("Đang chạy thử").waitForExistence(timeout: 10), "the sample trial does not start")
        shot("16 chạy thử tuyến mẫu", after: 10)
        end()
    }

    /// Half a minute for the README: past the cameras of Điện Biên Phủ and around a corner. Only for `film` in simulator.yml.
    func testFilm() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FILM"] != nil, "nobody is filming")
        launch()
        stand(Coord(10.78411, 106.691405), course: 45)
        find("Hồ Con Rùa", "Hồ Con Rùa")
        tap(app.buttons["Chỉ đường"], "directions")
        let trial = app.buttons["Chạy thử 30 km/h"]
        XCTAssertTrue(trial.waitForExistence(timeout: 30), "no routes")
        shot("80 chọn tuyến", after: 3)
        tap(trial, "trial")
        XCTAssertTrue(text("Đang chạy thử").waitForExistence(timeout: 10), "the trial does not start")
        // Not while the camera of the film runs: questions about the screen take the time of its frames.
        Thread.sleep(forTimeInterval: 12)
        shot("81 camera khi đang đi")
        Thread.sleep(forTimeInterval: 28)
        shot("82 sau chỗ rẽ")
        end()
    }

    /// The sample ride with the map moved the old way and the new way, 40 seconds each, three times in turn.
    /// The app writes down where map and arrow were in every frame, so a slow simulator shows fewer of them but does not spoil the numbers.
    func testSmoothRide() throws {
        for round in 1...3 {
            for (glides, name) in [("NO", "cũ"), ("YES", "mới")] {
                let file = "/tmp/gmap-khung-\(round)-\(glides).csv"
                try? FileManager.default.removeItem(atPath: file)
                launch(["-glides", glides, "-frameLog", file])
                tab("Đồng hồ")
                let trial = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Chạy thử 30 km/h'")).firstMatch
                scroll(to: trial)
                tap(trial, "sample trial")
                // From here on nobody asks the app anything: questions about its screen take the time of its frames.
                Thread.sleep(forTimeInterval: 20)
                if round == 1 { shot("70 chuyển động \(name)") }
                Thread.sleep(forTimeInterval: 20)
                for _ in 0..<60 where !FileManager.default.fileExists(atPath: file) { Thread.sleep(forTimeInterval: 1) }
                let log = try String(contentsOfFile: file, encoding: .utf8), line = String(log.prefix { $0 != "\n" })
                print("SMOOTH \(round) \(line)")
                let paper = XCTAttachment(string: log)
                paper.name = "khung-\(name)-\(round).csv"
                paper.lifetime = .keepAlways
                add(paper)
                // In the middle of a ride a slow simulator may take too long to end the app, which counts as a failure of the next launch.
                XCUIDevice.shared.press(.home)
                Thread.sleep(forTimeInterval: 2)
                app.terminate()
            }
        }
    }

    /// To a house in an alley: found by its number, the numbers beside the road on the last metres, and the way in at the end.
    func testAnAlley() throws {
        // Hẻm 15B Lê Thánh Tôn as it lies there; the numbers are made up. Metres from 106.7, 10.8: 1 to 41 stand every 40 m along the street.
        var bytes: [UInt8] = Array("GNSN".utf8) + [1]
        func put(_ v: Int) { var v = v; while v > 127 { bytes.append(UInt8(v & 127 | 128)); v >>= 7 }; bytes.append(UInt8(v)) }
        func meters(_ x: Int, _ y: Int) { for v in [x, y] { put(v >= 0 ? v * 2 : -v * 2 - 1) } }
        func words(_ s: String) { put(s.utf8.count); bytes += Array(s.utf8) }
        words("2026-12-25"); put(1); words("Quận 1"); put(1)
        words("Lê Thánh Tôn"); put(1); meters(500, -2170); put(1)
        put(11)
        for i in 0..<11 { put(i == 0 ? 1 : 4); if i == 0 { meters(100, 125) } else { meters(-26, -30) } }
        put(0); put(1)
        put(0); put(1); put(15 * 2 + 1); words("B")
        put(3); meters(-3, -8); meters(26, -23); meters(5, 7); put(0)
        let file = "/tmp/gmap-so-nha.bin"
        try Data(bytes).write(to: URL(fileURLWithPath: file))

        // From some 420 metres before the end.
        let end = Coord(10.7802, 106.70483), whole = try road(to: end), start = whole.position(at: max(0, whole.length - 420)).0
        stand(start)
        launch(["-houses", file])
        find("15B/6 Lê Thánh Tôn", "15B/6 Lê Thánh Tôn, Hẻm 15B", pictures: true)
        shot("90 địa chỉ trong hẻm", after: 3)
        tap(app.buttons["Chỉ đường"], "directions")
        tap(app.buttons["Bắt đầu"], "start", wait: 30)
        XCTAssertTrue(app.buttons["Kết thúc"].waitForExistence(timeout: 10), "the ride does not start")
        let route = try road(from: start, to: end)
        // On Lê Thánh Tôn, close to the alley.
        var meters = ride(route, from: 0, seconds: Int((route.length - 110) / 9))
        let beside = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'hẻm 15B trái'")).firstMatch
        XCTAssertTrue(beside.waitForExistence(timeout: 5), "no house numbers beside the road")
        shot("91 số nhà đang đi ngang")
        meters = ride(route, from: meters, seconds: Int((route.length - meters) / 9) + 2)
        for _ in 0..<6 where !app.alerts.firstMatch.exists {
            stand(end, speed: 0)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(app.alerts.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Lối vào: Hẻm 15B'")).firstMatch.waitForExistence(timeout: 10), "the way in is not said")
        shot("92 tới hẻm")
        app.alerts.buttons.firstMatch.tap()
    }

    func testRoaming() throws {
        launch()
        let roam = app.buttons["Chạy không có tuyến"]
        XCTAssertTrue(roam.waitForExistence(timeout: 10), "roaming is missing")
        slide(to: roam, beside: app.buttons["Nhà"])
        roam.tap()
        XCTAssertTrue(app.buttons["Kết thúc"].waitForExistence(timeout: 5))
        let meters = ride(try road(to: Coord(10.7770, 106.6953)), from: 60, seconds: 14)
        XCTAssertGreaterThan(meters, 100)
        shot("14 không có tuyến")
        end()
    }

    /// A camera on the map says who published it, one ahead is shown, and one on the road can be saved.
    func testCameras() {
        launch()
        stand(nextCamera)
        Thread.sleep(forTimeInterval: 6)
        let card = text("Phòng CSGT TP.HCM")
        // The camera is where the rider stands: in the middle of what the panel leaves free.
        for y in stride(from: 0.2, through: 0.62, by: 0.03) where !card.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).tap()
            _ = card.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(card.exists, "nothing opens for the camera")
        XCTAssertTrue(text("Camera AI").exists)
        XCTAssertTrue(text("18/11/2025").exists)
        shot("50 camera trên bản đồ", after: 1)
        tap(app.buttons["Đóng"].firstMatch, "close the camera")

        let roam = app.buttons["Chạy không có tuyến"]
        XCTAssertTrue(roam.waitForExistence(timeout: 10), "roaming is missing")
        slide(to: roam, beside: app.buttons["Nhà"])
        roam.tap()
        XCTAssertTrue(app.buttons["Kết thúc"].waitForExistence(timeout: 5))
        rideToTheCamera()
        XCTAssertTrue(cameraAhead.exists, "the camera ahead is not shown")
        shot("51 camera phía trước")
        tap(app.buttons["Đánh dấu camera"], "mark a camera")
        let red = app.buttons["Camera đèn đỏ"]
        XCTAssertTrue(red.waitForExistence(timeout: 5), "no red light to choose")
        shot("52 đánh dấu camera", after: 1)
        red.tap()
        tap(app.alerts.buttons["OK"], "saved")
        end()

        tab("Cài đặt")
        scroll(to: line("Camera của tôi"))
        tap(line("Camera của tôi"), "my cameras")
        XCTAssertTrue(text("Camera đèn đỏ").waitForExistence(timeout: 5), "the kind of the camera is lost")
        shot("53 camera của tôi")
        back()
        tap(line("Cảnh báo"), "warnings")
        shot("54 cảnh báo", after: 1)
        back()
        scroll(to: line("Nguồn dữ liệu"))
        tap(line("Nguồn dữ liệu"), "sources")
        let police = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Phòng CSGT TP.HCM'")).firstMatch
        scroll(to: police)
        XCTAssertTrue(police.exists, "the police is not named as a source")
        shot("55 nguồn dữ liệu", after: 1)
    }

    /// The tab of the Band: with one that is there, then the first set-up as far as it goes without Bluetooth.
    func testTheBand() {
        launch(["-sampleBand", "4"])
        tab("Đồng hồ")
        shot("22 đồng hồ", after: 2)
        app.swipeUp()
        shot("22b đồng hồ, cuối trang", after: 1)
        app.swipeDown()
        app.swipeDown()

        let look = app.buttons["Tuỳ chỉnh giao diện"]
        scroll(to: look)
        tap(look, "look of the Band")
        shot("23 mặt vòng, bản đồ", after: 2)
        for (i, name) in ["Bản đồ", "Cỡ & vị trí", "Thông tin", "Tốc độ", "Độ sáng", "Rung", "Tay đeo", "Tiết kiệm pin"].enumerated() {
            let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label != %@", name, name)).firstMatch
            scroll(to: card)
            tap(card, name)
            if name == "Cỡ & vị trí" {
                // The sign of the limit goes to the right and down, and stays chosen.
                let glass = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Hình mặt vòng'")).firstMatch
                XCTAssertTrue(glass.waitForExistence(timeout: 5), "no picture of the Band")
                glass.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.16)).press(forDuration: 0.1, thenDragTo: glass.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.3)))
                // Half of 228 pixels, and 14 percent of 536.
                let place = (glass.value as? String ?? "").split { !"-0123456789".contains($0) }.compactMap { Double($0) }
                XCTAssertEqual(place.first ?? 0, 114, accuracy: 4, "\(glass.value ?? "") in \(glass.frame)")
                XCTAssertEqual(place.last ?? 0, 75, accuracy: 4)
                XCTAssertTrue(app.buttons["Giới hạn tốc độ"].exists, "the sign is not the chosen piece")
            }
            shot("24\(Character(UnicodeScalar(97 + i)!)) \(name)", after: 1)
            back()
        }
        app.swipeDown()
        let letters = app.buttons["Chữ"].firstMatch
        tap(letters, "face without a map")
        shot("25 mặt vòng, chữ", after: 1)
        XCTAssertTrue(letters.isSelected, "the other face is not chosen")
        tap(app.buttons["HUD"].firstMatch, "face without a route")
        shot("25b mặt vòng, HUD", after: 1)
        back()
        for name in ["Ứng dụng", "Phần mềm"] {
            scroll(to: line(name))
            tap(line(name), name)
            shot("26 \(name)", after: 1)
            back()
        }
        // The picture of the Band must not catch taps above it.
        app.swipeDown()
        tap(app.buttons["Ngắt kết nối"], "let go of the Band")
        XCTAssertTrue(app.buttons["Kết nối"].waitForExistence(timeout: 5), "the Band is still held")

        app.terminate()
        launch()
        tab("Đồng hồ")
        shot("27 chưa có vòng", after: 1)
        tap(app.buttons["Nối vòng tay"], "set-up")
        shot("27b ghép vòng", after: 1)
        tap(app.buttons["Vòng đã ghép xong"], "paired")
        shot("27c chọn thư mục", after: 1)
        tap(app.buttons["Tôi đã có sẵn khoá"], "own key")
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no field for the key")
        field.tap()
        field.typeText(String(repeating: "0f", count: 16))
        app.buttons["Lưu khoá"].tap()
        shot("27d đóng Mi Fitness", after: 1)
        tap(app.buttons["Đã đóng, nối vòng"], "connect")
        shot("27e nối vòng", after: 4)
        tap(app.buttons["Đóng"], "close")
        shot("27f vòng chưa nối được", after: 1)
        tap(app.buttons["Việc khác"], "more")
        shot("27g việc khác", after: 1)
        tap(app.buttons["Quên vòng này"], "forget")
        tap(app.buttons["Quên vòng"], "forget, yes")
        XCTAssertTrue(app.buttons["Nối vòng tay"].waitForExistence(timeout: 5), "the Band is not forgotten")
    }

    /// Riding without a route: the switch in the tab of the Band, the choices of its face, a ride past a camera, and off again.
    func testTheHud() {
        launch(["-sampleBand", "6"])
        tab("Đồng hồ")
        let hud = app.switches["HUD khi không dẫn đường"].firstMatch, cameras = app.switches["Camera phạt nguội"].firstMatch
        scroll(to: hud)
        shot("60 HUD tắt", after: 1)
        tap(hud, "switch of the HUD")
        XCTAssertTrue(cameras.waitForExistence(timeout: 5), "the HUD does not go on")
        app.swipeDown()
        shot("61 HUD bật", after: 1)
        tap(app.buttons["HUD là gì"], "explanation")
        XCTAssertTrue(text("tự bật lại khi xe chạy").waitForExistence(timeout: 5), "nothing is explained")
        tap(app.buttons["Ẩn giải thích"], "explanation, close")
        let look = app.buttons["Giao diện HUD"]
        scroll(to: look)
        shot("62 HUD, lựa chọn")
        tap(look, "look of the HUD")
        XCTAssertTrue(app.buttons["HUD"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["HUD"].firstMatch.isSelected, "another face is open")
        shot("63 giao diện HUD", after: 1)
        for (i, name) in ["Kiểu", "Thông tin"].enumerated() {
            let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label != %@", name, name)).firstMatch
            scroll(to: card)
            tap(card, name)
            shot("63\(Character(UnicodeScalar(97 + i)!)) HUD, \(name)", after: 1)
            back()
        }
        back()

        tab("Dẫn đường")
        rideToTheCamera()
        XCTAssertTrue(cameraAhead.exists, "the HUD does not see the camera")
        shot("64 HUD bật, đang chạy")
        XCUIDevice.shared.press(.home)
        rideToTheCamera()
        shot("65 HUD, app chạy nền")
        app.activate()

        tab("Đồng hồ")
        scroll(to: hud)
        tap(hud, "switch of the HUD")
        XCTAssertTrue(cameras.waitForNonExistence(timeout: 5), "the HUD does not go off")

        let shake = app.switches["Lắc cổ tay để điều khiển"].firstMatch, deeds = line("Vòng đang chờ")
        scroll(to: shake)
        tap(shake, "switch for shaking")
        XCTAssertTrue(text("iPhone cứ để trong túi").waitForExistence(timeout: 5), "nobody says how to shake")
        scroll(to: deeds)
        shot("66 lắc cổ tay", after: 1)
        tap(deeds, "what a shake does")
        shot("66a việc cho cú lắc", after: 1)
        choose("Dẫn đường về nhà", for: "Vòng đang chờ")
        choose("Tắt HUD", for: "HUD đang bật")
        choose("Đọc lại chỉ dẫn", for: "Đang đi")
        shot("66b đã chọn", after: 1)
        // Home has no place yet: the way to it is right here.
        let home = line("Vị trí Nhà")
        scroll(back: home)
        tap(home, "where home is")
        placeHome()
        XCTAssertTrue(home.waitForExistence(timeout: 5), "saving does not lead back")
        XCTAssertFalse(home.label.contains("Chưa đặt"), "home is not saved")
        choose("Bật HUD", for: "Vòng đang chờ")
        XCTAssertTrue(home.waitForNonExistence(timeout: 5), "home is still asked for")
        app.swipeUp()
        shot("66c lực lắc và lắc thử", after: 1)
        back()
        XCTAssertTrue(deeds.waitForExistence(timeout: 5) && deeds.label.contains("Đọc lại chỉ dẫn"), "the choices are not kept")
        scroll(back: shake)
        tap(shake, "switch for shaking, off")
        XCTAssertTrue(deeds.waitForNonExistence(timeout: 5), "shaking does not go off")

        // Only there once a Band has told how its do-not-disturb stands.
        app.swipeUp()
        XCTAssertFalse(app.switches["Ẩn thông báo khi xem bản đồ"].firstMatch.exists, "a switch that no Band has answered for")
    }

    /// Pulls the map a little under the pin and saves.
    private func placeHome() {
        let save = app.buttons["Lưu vị trí Nhà"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "there is nothing to save with")
        shot("67a vị trí Nhà", after: 4)
        let map = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        map.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.32)))
        shot("67b kéo bản đồ dưới ghim", after: 3)
        XCTAssertTrue(save.isEnabled, "no place under the pin")
        tap(save, "save home")
    }
    /// A line that opens a menu, and one of its choices.
    private func choose(_ choice: String, for name: String) {
        scroll(to: line(name))
        tap(line(name), name)
        tap(app.buttons[choice].firstMatch, choice)
    }

    /// Home and work: set in the Settings, put right from the card on the map, and removed.
    func testHomeAndWork() {
        launch()
        tab("Cài đặt")
        tap(line("Nhà và cơ quan"), "home and work")
        shot("80 nhà và cơ quan", after: 1)
        tap(line("Nhà"), "home")
        placeHome()
        XCTAssertTrue(line("Nhà").waitForExistence(timeout: 5) && !line("Nhà").label.contains("Chưa đặt"), "home is not saved")
        shot("81 đã đặt Nhà", after: 1)
        back()
        tab("Dẫn đường")
        tap(app.buttons["Nhà"].firstMatch, "home on the map")
        let change = app.buttons["Sửa vị trí"]
        XCTAssertTrue(change.waitForExistence(timeout: 5), "the card of home has no way to change it")
        shot("82 thẻ Nhà", after: 2)
        tap(change, "change")
        placeHome()
        XCTAssertTrue(app.buttons["Chỉ đường"].waitForExistence(timeout: 5), "the card is gone")
        tap(app.buttons["Đóng"].firstMatch, "close the card")
        tab("Cài đặt")
        tap(line("Nhà và cơ quan"), "home and work")
        tap(line("Nhà"), "home")
        tap(app.buttons["Xoá"], "remove")
        tap(app.buttons["Xoá vị trí"], "remove, yes")
        // The line is there while the page before it still slides away, with its old words.
        let gone = expectation(for: NSPredicate(format: "label CONTAINS %@", "Chưa đặt"), evaluatedWith: line("Nhà"))
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed, "home is still there")
    }

    func testOtherScreens() {
        launch()
        tap(app.buttons["Trạm xăng"], "fuel")
        shot("17 trạm xăng", after: 4)
        tap(app.buttons["Thu gọn"], "close the panel")
        tap(app.buttons["Kiểu bản đồ"], "map styles")
        shot("18 kiểu bản đồ", after: 1)
        tap(app.buttons["Xanh đêm"], "night blue")
        tap(app.buttons["Xong"], "done")
        shot("19 xanh đêm", after: 4)
        tap(app.buttons["Kiểu bản đồ"], "map styles")
        tap(app.buttons["Tự động"], "automatic")
        tap(app.buttons["Xong"], "done")
        tap(app.buttons["Nhìn nghiêng"], "3D")
        shot("19b nhìn nghiêng", after: 3)
        tap(app.buttons["Nhìn nghiêng"], "flat")

        tab("Cài đặt")
        shot("20 cài đặt", after: 1)
        app.swipeUp()
        shot("20b cài đặt, cuối trang", after: 1)
        app.swipeDown()
        for (i, name) in ["Tuyến đường", "Giọng đọc", "Cảnh báo", "Camera của tôi", "Bản đồ và giao diện", "Thông báo", "Quyền truy cập", "Nguồn dữ liệu", "Nhật ký"].enumerated() {
            scroll(to: line(name))
            tap(line(name), name)
            shot("21\(Character(UnicodeScalar(97 + i)!)) \(name)", after: 1)
            back()
        }
    }

    /// Places as the share button hands them over: links of the kind Google Maps makes on an iPhone, without coordinates.
    func testASharedPlace() {
        launch()
        share("https://maps.google.com/?q=The+Hummingbird+Caf%C3%A9+%26+Roastery,+103BIS+V%C3%B5+Th%E1%BB%8B+S%C3%A1u,+Ph%C6%B0%E1%BB%9Dng+6,+Qu%E1%BA%ADn+3&ftid=0x31752f6a86db62e3:0x5e26be111bfd42e3&entry=gps")
        XCTAssertTrue(text("The Hummingbird").waitForExistence(timeout: 20), "the shared place is missing")
        XCTAssertTrue(app.buttons["Chỉ đường"].exists, "no card of the place")
        shot("50 nơi được chia sẻ", after: 3)
        tap(app.buttons["Chỉ đường"], "directions")
        XCTAssertTrue(app.buttons["Bắt đầu"].waitForExistence(timeout: 30), "no route to the shared place")
        shot("51 đường tới nơi được chia sẻ", after: 2)
        tap(app.buttons["Đóng"], "close the routes")
        tap(app.buttons["Đóng"], "close the place")

        // How it is done, from the search. The button has to be in sight above the keyboard and the results.
        tap(search, "search bar")
        let guide = app.buttons["Tìm bằng Google Maps"]
        if !app.keyboards.firstMatch.waitForExistence(timeout: 10) { app.textFields.firstMatch.tap() }
        XCTAssertTrue(guide.waitForExistence(timeout: 5) && guide.isHittable, "the way to Google Maps is out of sight")
        shot("52a tìm kiếm, có bàn phím", after: 1)
        tap(guide, "guide")
        shot("52 hướng dẫn chia sẻ", after: 1)
        XCTAssertTrue(app.buttons["Mở Google Maps"].isHittable, "the button is out of sight")
        // The place comes while both sheets are open, and has to be seen all the same.
        share("https://www.google.com/maps/place/Nh%C3%A0+h%C3%A1t+Th%C3%A0nh+ph%E1%BB%91/@10.77,106.70,17z/data=!4m6!3m5!1s0x1:0x2!8m2!3d10.7766128!4d106.7031715")
        XCTAssertTrue(app.buttons["Chỉ đường"].waitForExistence(timeout: 15), "the place is behind the sheets")
        shot("53 chia sẻ lúc đang mở tìm kiếm", after: 2)
        XCTAssertTrue(app.buttons["Chỉ đường"].isHittable, "the place is behind the sheets")
        tap(app.buttons["Đóng"], "close the place")

        // A number Google does not know.
        share("https://maps.google.com/?q=B%C3%A1nh+M%C3%AC+Huynh+Hoa,+26+%C4%90.+L%C3%AA+Th%E1%BB%8B+Ri%C3%AAng,+Qu%E1%BA%ADn+1,+H%E1%BB%93+Ch%C3%AD+Minh+700000&ftid=0x31752f:0x1&entry=gps")
        XCTAssertTrue(text("Liên kết không cho biết").waitForExistence(timeout: 20), "the search does not say why")
        XCTAssertTrue(line("Bánh Mì Hu").waitForExistence(timeout: 20), "nothing found for the words of the link")
        shot("54 liên kết không có vị trí", after: 1)
        // Without Google's app its website opens, with what was looked for.
        tap(app.buttons["Tìm bằng Google Maps"], "guide")
        tap(app.buttons["Tìm trên Google Maps"], "open Google Maps")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 20), "the website does not open")
        shot("55 trang Google Maps", after: 8)
    }
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")

    /// The share button of another app. Any page will do whose address holds a place.
    func testTheShareButton() {
        launch()
        safari.launch()
        safari.open(URL(string: "https://example.com/?q=10.7725,106.698")!)
        // Newer versions keep the button in a menu.
        let button = safari.buttons["Share"].firstMatch
        if !button.waitForExistence(timeout: 15) {
            tap(safari.buttons.matching(NSPredicate(format: "label IN {'More', 'Page Menu', 'Menu'} OR identifier CONTAINS[c] 'more'")).firstMatch, "Safari's menu")
        }
        tap(button, "Safari's share button")
        shot("56 bảng chia sẻ", after: 3)
        let gmap = safari.cells.matching(NSPredicate(format: "label == 'GMap'")).firstMatch
        if !gmap.waitForExistence(timeout: 10) {
            let tree = XCTAttachment(string: safari.debugDescription)
            tree.name = "cây giao diện Safari"
            tree.lifetime = .keepAlways
            add(tree)
        }
        tap(gmap, "GMap in the row of apps")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "GMap does not open")
        XCTAssertTrue(app.buttons["Chỉ đường"].waitForExistence(timeout: 20), "the shared place is missing")
        shot("57 sau khi bấm chia sẻ", after: 3)
    }
    private func share(_ link: String) {
        var url = URLComponents(string: "duongdi://share")!
        url.queryItems = [URLQueryItem(name: "text", value: link)]
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        app.open(url.url!)
    }

    /// White ground, letters of the usual size.
    func testByDay() {
        launch(["-sampleBand", "6"], size: "L", look: "light")
        shot("40 dẫn đường, sáng", after: 6)
        tab("Đồng hồ")
        shot("41 đồng hồ, sáng", after: 1)
        tap(app.buttons["Tuỳ chỉnh giao diện"], "look of the Band")
        shot("42 mặt vòng, sáng", after: 1)
        tab("Cài đặt")
        shot("43 cài đặt, sáng", after: 1)
        tab("Dẫn đường")
        find("Dinh Độc Lập", "Dinh Độc Lập")
        tap(app.buttons["Chỉ đường"], "directions")
        tap(app.buttons["Chạy thử 30 km/h"], "trial", wait: 30)
        shot("45 đang đi, sáng", after: 8)
        end()
    }
}
