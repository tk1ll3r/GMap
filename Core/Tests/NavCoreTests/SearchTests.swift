import XCTest
@testable import NavCore

/// The order of the places that the search finds. The answers are those of the server for a rider in the middle of Ho Chi Minh City
/// (December 2026).
final class SearchTests: XCTestCase {
    private let here = Coord(10.78, 106.70)
    private func answers(_ words: String) throws -> [SearchHit] {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "search", withExtension: "json", subdirectory: "Fixtures"))
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [[Any]]])
        return try XCTUnwrap(all[words]).map { row in
            SearchHit(SavedPlace(name: try XCTUnwrap(row[0] as? String), address: "",
                                 coord: Coord(try XCTUnwrap((row[3] as? NSNumber)?.doubleValue), try XCTUnwrap((row[4] as? NSNumber)?.doubleValue))),
                      key: try XCTUnwrap(row[1] as? String), value: try XCTUnwrap(row[2] as? String))
        }
    }
    private func sorted(_ words: String) throws -> [(name: String, km: Double)] {
        SearchOrder.sort(try answers(words), words: words, near: here).map { ($0.name, Geo.distance(here, $0.coord) / 1000) }
    }

    func testTheParkNextDoorBeforeAVillageFarAway() throws {
        XCTAssertEqual(try answers("Suối Tiên").first.map { Geo.distance(here, $0.place.coord) / 1000 } ?? 0, 46, accuracy: 1, "the village")
        let found = try sorted("Suối Tiên")
        XCTAssertEqual(found.first?.name, "Khu du lịch Suối Tiên")
        XCTAssertLessThan(found.prefix(2).map(\.km).max() ?? 99, 16)
        XCTAssertLessThan(try XCTUnwrap(sorted("Đại học Bách Khoa").first?.km), 5, "not the campus in Dĩ An")
        XCTAssertLessThan(try XCTUnwrap(sorted("Vincom").first?.km), 3)
    }
    func testTownsAreMeantFromAfar() throws {
        XCTAssertEqual(try sorted("Đà Lạt").first?.name, "Đà Lạt")
        let town = try XCTUnwrap(sorted("Long Thành").first)
        XCTAssertEqual(town.name, "Long Thành")
        XCTAssertEqual(town.km, 27.6, accuracy: 0.5, "the town, not the quarter of that name")
        let more = SearchOrder.sort(try answers("Long Thành"), words: "Long Thành, Đồng Nai", near: here)
        XCTAssertEqual(more.first?.coord, SearchOrder.sort(try answers("Long Thành"), words: "Long Thành", near: here).first?.coord)
        XCTAssertEqual(try sorted("Chợ Đà Lạt").first?.name, "Chợ Đà Lạt", "not the yoghurt from there around the corner")
    }
    func testEverythingOnce() throws {
        XCTAssertGreaterThan(try answers("Lê Văn Việt").count, 1)
        XCTAssertEqual(try sorted("Lê Văn Việt").count, 1, "a street comes in pieces")
        // The market, not the bus stop in front of it.
        let market = SearchOrder.sort(try answers("chợ Bến Thành"), words: "chợ Bến Thành", near: here)
        XCTAssertEqual(market.filter { $0.name == "Chợ Bến Thành" }.count, 1)
        XCTAssertEqual(market.first?.coord, try answers("chợ Bến Thành").first { $0.value == "marketplace" }?.place.coord)
        XCTAssertEqual(SearchOrder.sort(try answers("Vincom"), words: "Vincom", near: here, most: 3).count, 3)
    }
    func testNamesThatAreNotThere() throws {
        XCTAssertFalse(SearchOrder.isFound("Hồ Tràm", in: try answers("Hồ Tràm")))
        XCTAssertTrue(SearchOrder.isFound("suoi ti", in: try answers("Suối Tiên")), "while typing, and without accents")
        XCTAssertFalse(SearchOrder.isFound("Suối Tiên", in: []))
    }
    func testWithoutAPlaceTheServerDecides() throws {
        let all = try answers("Vincom")
        XCTAssertEqual(SearchOrder.sort(all, words: "Vincom", near: nil).first, all.first?.place)
        XCTAssertEqual(SearchOrder.sort(try answers("Đà Lạt"), words: "Đà Lạt", near: nil).first?.name, "Đà Lạt")
    }
}
