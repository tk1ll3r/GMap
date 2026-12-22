import CoreLocation
import NavCore
import XCTest

/// Uses the app like a rider would, in the simulator, and photographs every screen.
/// Needs the network: map, search and routes are the real ones.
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

    private func shot(_ name: String) {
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
    private func launch() {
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
    private func text(_ part: String) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }

    /// The road the app is most likely to take: the same question to the same server.
    private func road(to end: Coord) throws -> Route {
        var request = URLRequest(url: URL(string: "https://valhalla1.openstreetmap.de/route")!)
        request.httpMethod = "POST"
        request.httpBody = try Route.request([home, end], heading: nil, vehicle: .motorbike, options: RouteOptions(), alternates: 2)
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

    /// Opens the search, types and takes the first result that fits.
    private func find(_ words: String, _ part: String, pictures: Bool = false) {
        tap(app.buttons["Bạn muốn đi đâu?"], "search bar")
        choose(words, part, pictures: pictures)
    }
    private func choose(_ words: String, _ part: String, pictures: Bool = false) {
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        if pictures { shot("02 tìm kiếm") }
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
        Thread.sleep(forTimeInterval: 6)
        shot("01 mở app")

        find("Dinh Độc Lập", "Dinh Độc Lập", pictures: true)
        XCTAssertTrue(app.buttons["Chỉ đường"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 3)
        shot("04 địa điểm")
        app.buttons["Chỉ đường"].tap()
        XCTAssertTrue(app.buttons["Bắt đầu"].waitForExistence(timeout: 30), "no route")
        Thread.sleep(forTimeInterval: 3)
        shot("05 chọn tuyến")
        app.buttons["Bắt đầu"].tap()
        XCTAssertTrue(app.buttons["Kết thúc"].waitForExistence(timeout: 10), "the ride does not start")

        let route = try road(to: Coord(10.7770, 106.6953))
        var meters = ride(route, from: 0, seconds: 12)
        shot("06 đang đi")
        // iOS closes the app in the middle of the ride: it has to offer to go on. Also a look at the dark side.
        app.terminate()
        app.launchArguments = ["-appearance", "dark"]
        app.launch()
        tap(app.buttons["Đi tiếp"], "offer to go on")
        XCTAssertTrue(app.buttons["Kết thúc"].waitForExistence(timeout: 30), "the ride does not go on")
        meters = ride(route, from: meters, seconds: 8)
        shot("07 đi tiếp, nền tối")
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
        XCTAssertTrue(app.buttons["Bạn muốn đi đâu?"].waitForExistence(timeout: 10), "the ride does not end")
    }

    func testATripWithAStop() {
        launch()
        find("Dinh Độc Lập", "Dinh Độc Lập")
        tap(app.buttons["Chỉ đường"], "directions")
        tap(app.buttons["Sửa điểm đi và điểm dừng"], "trip editor", wait: 30)
        tap(app.buttons["Thêm điểm dừng"], "add a stop")
        choose("Chợ Bến Thành", "Chợ Bến Thành")
        XCTAssertTrue(app.buttons["Tìm đường"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        shot("12 điểm dừng")
        app.buttons["Tìm đường"].tap()
        XCTAssertTrue(app.buttons["Bắt đầu"].waitForExistence(timeout: 30), "no route through the stop")
        Thread.sleep(forTimeInterval: 3)
        shot("13 tuyến qua điểm dừng")
    }

    /// Stores the map along a route. Then, without a network, map, search and routes have to come from the phone.
    func testWithoutANetwork() throws {
        // Every step needs the one before.
        continueAfterFailure = false
        let roads = try XCTUnwrap(Bundle(for: RideTests.self).path(forResource: "saigon", ofType: "tar"))
        app.launchArguments = ["-roads", roads]
        launch()
        find("Dinh Độc Lập", "Dinh Độc Lập")
        tap(app.buttons["Chỉ đường"], "directions")
        tap(app.buttons["Tải bản đồ dọc tuyến"], "download of the map", wait: 30)
        Thread.sleep(forTimeInterval: 3)
        shot("30 đang tải")
        XCTAssertTrue(text("Bản đồ dọc tuyến đã có trên máy").waitForExistence(timeout: 90), "the download does not end")
        shot("31 đã tải")

        app.terminate()
        app.launchArguments += ["-pretendOffline", "YES"]
        app.launch()
        stand(home)
        Thread.sleep(forTimeInterval: 5)
        shot("32 mất mạng")
        find("dinh doc lap", "Dinh Độc Lập")
        XCTAssertTrue(app.buttons["Chỉ đường"].waitForExistence(timeout: 5), "no place without a network")
        shot("33 tìm được nơi đến")
        tap(app.buttons["Chỉ đường"], "directions")
        XCTAssertTrue(text("Tìm trên máy").waitForExistence(timeout: 20), "no route without a network")
        Thread.sleep(forTimeInterval: 2)
        shot("34 tìm đường trên máy")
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

        tap(app.buttons["Cài đặt"], "settings")
        app.swipeUp()
        tap(app.buttons["Khi mất mạng"], "offline page")
        Thread.sleep(forTimeInterval: 2)
        shot("37 trang khi mất mạng")
        tap(app.buttons["Thêm vùng"], "add an area")
        Thread.sleep(forTimeInterval: 3)
        shot("38 thêm vùng")
    }

    /// At 30 km/h without moving: along the chosen route, then along the one that comes with the app.
    func testATrialRide() {
        launch()
        find("Dinh Độc Lập", "Dinh Độc Lập")
        tap(app.buttons["Chỉ đường"], "directions")
        tap(app.buttons["Chạy thử 30 km/h, không cần di chuyển"], "trial", wait: 30)
        XCTAssertTrue(text("Đang chạy thử").waitForExistence(timeout: 10), "the trial does not start")
        Thread.sleep(forTimeInterval: 14)
        shot("15 chạy thử")
        end()
        tap(app.buttons["Kết nối vòng tay"], "band")
        app.swipeUp()
        tap(app.buttons["Chạy thử 30 km/h"], "sample trial")
        XCTAssertTrue(text("Đang chạy thử").waitForExistence(timeout: 10), "the sample trial does not start")
        Thread.sleep(forTimeInterval: 10)
        shot("16 chạy thử tuyến mẫu")
        end()
    }

    func testRoaming() throws {
        launch()
        tap(app.buttons["Chạy không có tuyến"], "roaming")
        XCTAssertTrue(app.buttons["Kết thúc"].waitForExistence(timeout: 5))
        let meters = ride(try road(to: Coord(10.7770, 106.6953)), from: 60, seconds: 14)
        XCTAssertGreaterThan(meters, 100)
        shot("14 không có tuyến")
        end()
    }

    func testOtherScreens() {
        launch()
        tap(app.buttons["Kiểu bản đồ"], "map styles")
        Thread.sleep(forTimeInterval: 1)
        shot("18 kiểu bản đồ")
        tap(app.buttons["Xanh đêm"], "night blue")
        tap(app.buttons["Xong"], "done")
        Thread.sleep(forTimeInterval: 4)
        shot("19 xanh đêm")
        tap(app.buttons["Kiểu bản đồ"], "map styles")
        tap(app.buttons["Tự động"], "automatic")
        tap(app.buttons["Xong"], "done")
        tap(app.buttons["Cài đặt"], "settings")
        Thread.sleep(forTimeInterval: 1)
        shot("20 cài đặt")
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        shot("21 cài đặt, cuối trang")
        tap(app.buttons["Nguồn dữ liệu và giấy phép"], "credits")
        Thread.sleep(forTimeInterval: 1)
        shot("21b nguồn dữ liệu")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Xong"], "done")
        tap(app.buttons["Kết nối vòng tay"], "band")
        Thread.sleep(forTimeInterval: 1)
        shot("22 vòng tay")
        app.swipeUp()
        tap(app.buttons["Mặt vòng và rung"], "band options")
        Thread.sleep(forTimeInterval: 3)
        shot("23 mặt vòng")
        for (i, what) in ["bản đồ", "rung", "pin"].enumerated() {
            app.swipeUp()
            Thread.sleep(forTimeInterval: 1)
            shot("\(24 + i) mặt vòng, \(what)")
        }
    }
}
