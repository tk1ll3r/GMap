import BandLink
import Foundation
import NavCore
import XCTest
@testable import BandMap

final class OfflineTests: XCTestCase {
    private func file(_ name: String, _ kind: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "Fixtures/" + name, withExtension: kind)))
    }

    // MARK: Areas

    func testFrame() {
        let center = Coord(10.7767, 106.7032)
        let small = OfflineArea(name: "Quận 1", Coord(10.79, 106.69), Coord(10.76, 106.72))
        let tiles = small.tiles
        XCTAssertEqual(tiles.count, small.count)
        XCTAssertEqual(Set(tiles).count, tiles.count)
        XCTAssertEqual(tiles.first, .init(zoom: 0, x: 0, y: 0))
        XCTAssertTrue(tiles.contains(.init(at: center)))
        XCTAssertEqual(tiles.map(\.zoom), tiles.map(\.zoom).sorted())
        // Every tile has its parent, or zooming out would show holes.
        let all = Set(tiles)
        for t in tiles where t.zoom > 0 { XCTAssertTrue(all.contains(.init(zoom: t.zoom - 1, x: t.x / 2, y: t.y / 2))) }
        // The corners may come in any order.
        XCTAssertEqual(OfflineArea(name: "", Coord(10.76, 106.72), Coord(10.79, 106.69)).tiles, tiles)
        // About 100 km across fit into one download; all of Vietnam does not, and must not be listed to find out.
        XCTAssertLessThan(OfflineArea(name: "", Coord(11.2, 106.2), Coord(10.25, 107.15)).count, OfflineArea.mostTiles)
        XCTAssertGreaterThan(OfflineArea(name: "", Coord(23.4, 102.1), Coord(8.3, 109.6)).count, OfflineArea.mostEver)
        XCTAssertGreaterThan(OfflineArea(name: "", Coord(90, -180), Coord(-90, 180)).count, 300_000_000)
    }
    func testAlongARoute() throws {
        let route = try Route.parse(file("stops", "json"))[0]
        let area = OfflineArea(name: "Tuyến", along: route)
        let tiles = Set(area.tiles)
        XCTAssertEqual(area.count, tiles.count)
        // What the Band will ask for, and nothing much beyond.
        let band = Set(MapRoute(route).tiles(from: 0, to: .infinity))
        XCTAssertLessThanOrEqual(band.subtracting(tiles).count, 2)
        XCTAssertLessThan(tiles.filter { $0.zoom == 14 }.count, band.count * 3 / 2)
        XCTAssertEqual(try JSONDecoder().decode(OfflineArea.self, from: JSONEncoder().encode(area)), area)
    }
    func testLifeOfAnArea() {
        var area = OfflineArea(name: "", Coord(11.2, 106.2), Coord(10.25, 107.15))
        XCTAssertEqual(area.rounds, 1)
        XCTAssertEqual(area.size.0, 103_900, accuracy: 1000)
        XCTAssertEqual(area.size.1, 105_600, accuracy: 1000)
        XCTAssertEqual(OfflineArea(name: "", Coord(11.8, 105.6), Coord(10.0, 107.6)).rounds, 4)
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        area.finish(day)
        XCTAssertEqual(area.finishedAt, day)
        XCTAssertEqual(area.since, .distantPast)
        area.renew(day + 100)
        XCTAssertNil(area.finishedAt)
        XCTAssertEqual(area.since, day + 100)
    }

    // MARK: What the map asks for

    func testAddresses() throws {
        func read(_ text: String) -> MapResource? { URL(string: text).flatMap(MapResource.init) }
        XCTAssertEqual(read("https://tiles.openfreemap.org/planet/20261220_080001_pt/14/13047/7698.pbf"), .tile(.init(zoom: 14, x: 13047, y: 7698)))
        XCTAssertEqual(read("https://tiles.openfreemap.org/planet"), .part("planet"))
        XCTAssertEqual(read("https://tiles.openfreemap.org/fonts/Noto%20Sans%20Regular/7680-7935.pbf"), .part("fonts_Noto Sans Regular_7680-7935.pbf"))
        XCTAssertEqual(read("https://tiles.openfreemap.org/sprites/ofm_f384/ofm@2x.png"), .part("sprites_ofm_f384_ofm@2x.png"))
        XCTAssertEqual(read("https://tiles.openfreemap.org/natural_earth/ne2sr/3/6/3.png"), .part("natural_earth_ne2sr_3_6_3.png"))
        XCTAssertNil(read("https://tiles.openfreemap.org/"))
        XCTAssertNil(read("https://s3.amazonaws.com/elevation-tiles-prod/terrarium/1/1/1.png"))
        // Nothing that could leave the folder.
        for part in [read("https://tiles.openfreemap.org/../../etc/passwd"), read("https://tiles.openfreemap.org/a/%2e%2e%2fb")] {
            if case .part(let name)? = part { XCTAssertFalse(name.contains("/"), name) }
        }
    }
    func testPartsOfTheStyles() throws {
        let urls = MapResource.parts(MapStyle.allCases.compactMap(\.bundled)).map(\.absoluteString)
        XCTAssertEqual(Set(urls).count, urls.count)
        XCTAssertTrue(urls.contains("https://tiles.openfreemap.org/planet"))
        XCTAssertTrue(urls.contains("https://tiles.openfreemap.org/fonts/Noto%20Sans%20Bold/7680-7935.pbf"))
        XCTAssertTrue(urls.contains { $0.contains("/sprites/") && $0.hasSuffix("@2x.png") })
        // Three fonts of six ranges, four icon files, one note.
        XCTAssertEqual(urls.count, 3 * 6 + 4 + 1, urls.joined(separator: "\n"))
        XCTAssertTrue(urls.allSatisfy { URL(string: $0).flatMap(MapResource.init) != nil })
    }

    // MARK: Search

    func testSearchWithoutANetwork() throws {
        var index = PlaceIndex()
        index.add(Bytes(try file("sample", "pbf")), at: .init(zoom: 14, x: 13047, y: 7698))
        let raw = index.entries.count
        index.tidy()
        XCTAssertLessThan(index.entries.count, raw)
        XCTAssertGreaterThan(index.entries.count, 100)
        let here = Coord(10.7767, 106.6890)
        let found = index.find("nam ky khoi", near: here)
        XCTAssertEqual(found.first?.name, "Nam Kỳ Khởi Nghĩa")
        XCTAssertEqual(found.first?.kind, "Đường")
        XCTAssertLessThan(Geo.distance(try XCTUnwrap(found.first).coord, here), 3000)
        XCTAssertEqual(index.find("Nam Kỳ Khởi Nghĩa", near: here).first, found.first)
        // Letters inside a word do not count, nor does half a match.
        XCTAssertTrue(index.find("khoi xyz", near: here).isEmpty)
        XCTAssertTrue(index.find("", near: here).isEmpty)
        XCTAssertTrue(index.find("  ,", near: here).isEmpty)
        XCTAssertLessThanOrEqual(index.find("a", near: nil).count, 15)
        // To disk and back.
        var copy = PlaceIndex()
        copy.add(index.data)
        XCTAssertEqual(copy.entries.map(\.name), index.entries.map(\.name))
        XCTAssertEqual(copy.find("nam ky khoi", near: here).first?.name, "Nam Kỳ Khởi Nghĩa")
        copy.add(Data("rubbish\n\t\t\nname\tkind\tx\ty".utf8))
        XCTAssertEqual(copy.entries.count, index.entries.count)
        // The tile is deleted: its names go too.
        copy.remove([.init(zoom: 14, x: 1, y: 1)])
        XCTAssertGreaterThan(copy.entries.count, 100)
        copy.remove([.init(zoom: 14, x: 13047, y: 7698)])
        XCTAssertLessThan(copy.entries.count, index.entries.count / 50)
        print(index.entries.filter { $0.kind != "Đường" }.prefix(12).map { "\($0.name) (\($0.kind))" })
    }
    func testPlacesOfInterest() throws {
        var index = PlaceIndex()
        index.add(Bytes(try file("places", "pbf")), at: .init(zoom: 14, x: 13047, y: 7698))
        index.tidy()
        let palace = Coord(10.7770, 106.6953), theatre = Coord(10.7767, 106.7032)
        // The palace, then the bus stop of the same name, then what only begins like it.
        let found = index.find("dinh doc lap", near: theatre)
        XCTAssertEqual(found.first?.name, "Dinh Độc Lập")
        XCTAssertEqual(found.first?.kind, "Điểm tham quan")
        XCTAssertLessThan(Geo.distance(try XCTUnwrap(found.first).coord, palace), 150)
        XCTAssertEqual(found.dropFirst().first?.kind, "Trạm xe buýt")
        XCTAssertTrue(found.contains { $0.name == "Dinh Độc Lập Cafe" && $0.kind == "Quán cà phê" })
        XCTAssertEqual(index.find("chợ bến thành", near: palace).first?.kind, "Chợ")
    }
    func testPlainWords() {
        XCTAssertEqual(PlaceIndex.plain("Đường Điện Biên Phủ, 12/3"), " duong dien bien phu 12 3")
        XCTAssertEqual(PlaceIndex.plain("ĐẠI HỌC"), " dai hoc")
        XCTAssertEqual(PlaceIndex.plain(" "), "")
    }
}
