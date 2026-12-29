import XCTest
@testable import NavCore

/// The signs as the map shows them.
final class SignTests: XCTestCase {
    private let junction = Coord(10.7767, 106.7032)
    private func sign(_ kind: RoadSign.Kind, heading: Double? = 90, for vehicles: Set<Vehicle> = Set(Vehicle.allCases), _ hours: [[Int]] = []) -> RoadSign {
        RoadSign(kind, junction, heading: heading, vehicles: vehicles, hours: hours.map { .init(days: $0[0], from: $0[1], to: $0[2]) })
    }

    func testWordsForHours() {
        for (hours, words) in [
            ([], []),
            ([[127, 360, 1320]], ["Mỗi ngày 06:00–22:00"]),
            ([[127, 360, 480], [127, 660, 780], [127, 960, 1080]], ["Mỗi ngày 06:00–08:00, 11:00–13:00 và 16:00–18:00"]),
            ([[31, 360, 540], [31, 960, 1170]], ["Thứ Hai đến thứ Sáu 06:00–09:00 và 16:00–19:30"]),
            ([[16, 1140, 1440], [96, 0, 1440]], ["Thứ Sáu 19:00–24:00", "Thứ Bảy và Chủ nhật cả ngày"]),
            ([[127, 1320, 300]], ["Mỗi ngày 22:00–05:00 hôm sau"]),
            ([[112, 1080, 1440]], ["Thứ Sáu đến Chủ nhật 18:00–24:00"]),
            ([[97, 0, 1440]], ["Thứ Hai, thứ Bảy và Chủ nhật cả ngày"]),
            ([[64, 0, 720]], ["Chủ nhật 00:00–12:00"]),
        ] as [([[Int]], [String])] { XCTAssertEqual(sign(.noLeft, hours).when, words) }
    }
    func testWordsForVehicles() {
        XCTAssertEqual(sign(.noLeft).who, "Mọi loại xe")
        XCTAssertEqual(sign(.noLeft, for: [.car]).who, "Ô tô")
        XCTAssertEqual(sign(.noLeft, for: [.moped, .motorbike]).who, "Xe máy, xe gắn máy, xe máy điện")
    }
    func testSignsOfOneRoadStandTogether() {
        let store = RoadSignStore([sign(.noUTurn), sign(.noLeft, [[127, 360, 540]]), sign(.noLeft, heading: 180), sign(.noRight, for: [.car]),
                                   sign(.bump, heading: nil), sign(.rail, heading: nil)])
        let posts = store.posts(for: .motorbike)
        XCTAssertEqual(posts.map(\.kinds), [[.noLeft, .noUTurn], [.noLeft], [.bump], [.rail]])
        XCTAssertEqual(posts.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(store.posts(for: .car).map(\.kinds).filter { $0.contains(.noRight) }, [[.noLeft, .noRight, .noUTurn]])
        XCTAssertEqual(posts.filter(\.isTimed).count, 0, "the U-turn beside it is never allowed")
        XCTAssertTrue(RoadSignStore([sign(.noLeft, [[127, 360, 540]])]).posts(for: .car)[0].isTimed)
    }
    /// Traffic going east sees its signs west of the junction, on the southern side.
    func testTurnBansStandBeforeTheirJunction() {
        let ban = RoadSignStore([sign(.noLeft)]).posts(for: .car)[0], bump = RoadSignStore([sign(.bump)]).posts(for: .car)[0]
        XCTAssertEqual(Geo.distance(ban.coord, junction), 17, accuracy: 0.5)
        XCTAssertLessThan(ban.coord.lon, junction.lon)
        XCTAssertLessThan(ban.coord.lat, junction.lat)
        XCTAssertEqual(bump.coord, junction)
        XCTAssertEqual(RoadSignStore([sign(.noLeft, heading: nil)]).posts(for: .car)[0].coord, junction, "nobody knows the road")
    }
}

/// The rider's own signs, from a file as README.md describes it.
final class SignDataTests: XCTestCase {
    private func read(_ posts: String, kinds: String? = nil) throws -> SignData {
        let usual = """
        {"title": "Cấm rẽ trái", "show": "far", "picture": "iVBORw0KGgo="},
        {"title": "Cấm ô tô", "note": "Trừ xe buýt.", "show": "far", "vehicles": ["car"], "picture": ""},
        {"title": "Cấm đỗ xe", "show": "still", "picture": ""}
        """
        return try SignData(json: Data(#"{"source": "Tổ 5", "link": "https://example.org", "kinds": [\#(kinds ?? usual)], "posts": [\#(posts)]}"#.utf8))
    }

    func testReadsAFile() throws {
        let file = try read("[10.7767, 106.7032, [0, 202303, 202609], [2, 202609, 202609]], [10.78, 106.7, [1]]")
        XCTAssertEqual(file.source, "Tổ 5")
        XCTAssertEqual(file.about, "")
        XCTAssertEqual(file.link?.host, "example.org")
        XCTAssertEqual(file.count, 3)
        XCTAssertEqual(file.kinds.map(\.title), ["Cấm rẽ trái", "Cấm ô tô", "Cấm đỗ xe"])
        XCTAssertEqual(file.kinds[0].picture, Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))
        XCTAssertEqual(file.kinds.map(\.note), [nil, "Trừ xe buýt.", nil])
        XCTAssertEqual(file.posts[0].coord, Coord(10.7767, 106.7032))
        XCTAssertEqual(file.posts.map { $0.signs.map(\.seen) }, [["Thấy từ tháng 3/2023 đến tháng 9/2026", "Thấy tháng 9/2026"], [nil]])
    }
    func testMonthsThatMakeNoSense() throws {
        let file = try read("[10, 106, [0, 0, 202612], [0, 202600, 202601], [0, 202613, 202613], [0, 12, 12], [0, 202501]]")
        XCTAssertEqual(file.posts[0].signs.map(\.seen), ["Thấy tháng 12/2026", "Thấy tháng 1/2026", nil, nil, "Thấy tháng 1/2025"])
    }
    func testShowsWhatTheVehicleNeeds() throws {
        let file = try read("[10.7767, 106.7032, [0], [1], [2]], [10.78, 106.7, [1]]")
        XCTAssertEqual(file.posts(for: .car, .far).map { $0.signs.map(\.kind) }, [[0, 1], [1]])
        XCTAssertEqual(file.posts(for: .motorbike, .far).map { $0.signs.map(\.kind) }, [[0]], "nobody on a motorbike minds a ban for cars")
        XCTAssertEqual(file.posts(for: .motorbike, .still).map { $0.signs.map(\.kind) }, [[2]])
        XCTAssertTrue(file.posts(for: .car, .near).isEmpty)
    }
    /// Cameras have a switch of their own, so they are asked for without a vehicle too.
    func testCamerasAreNoSigns() throws {
        let file = try read("[10.7767, 106.7032, [0], [1]]", kinds: #"{"title": "Camera an ninh", "show": "camera", "picture": ""}, {"title": "Cấm ô tô", "show": "far", "vehicles": ["car"], "picture": ""}"#)
        XCTAssertEqual(file.posts(for: nil, .camera).map { $0.signs.map(\.kind) }, [[0]])
        XCTAssertEqual(file.posts(for: nil, .far).map { $0.signs.map(\.kind) }, [[1]])
        XCTAssertTrue(file.posts(for: .motorbike, .far).isEmpty)
    }
    func testLeavesOutWhatNobodyCanDraw() throws {
        let file = try read("[10.7767, 106.7032, [0], [7], [-1], []], [95, 106.7, [0]], [10.78, 106.7, [9]], [10.79, 106.7]")
        XCTAssertEqual(file.posts.map { $0.signs.map(\.kind) }, [[0]])
    }
    func testOtherFiles() {
        for text in ["", "{", "[]", "{}", #"{"date": "2026-12-22", "signs": {"noLeft": [[10.7, 106.7]]}}"#, #"{"type": "FeatureCollection", "features": []}"#] {
            XCTAssertThrowsError(try SignData(json: Data(text.utf8)), text)
        }
        XCTAssertThrowsError(try read(""), "no signs")
        XCTAssertThrowsError(try read("[10.7767, 106.7032, [0]]", kinds: #"{"title": "Cấm", "show": "always", "picture": ""}"#), "nobody knows when to show it")
        XCTAssertThrowsError(try read("[10.7767, 106.7032, [0]]", kinds: #"{"title": "Cấm", "show": "far", "picture": "không phải ảnh"}"#))
    }
}
