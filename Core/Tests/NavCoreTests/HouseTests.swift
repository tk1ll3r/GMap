import Foundation
@testable import NavCore
import XCTest

final class HouseTests: XCTestCase {
    /// As people in TP.HCM write them: the words, the way in, the street, the area.
    func testSpellings() {
        let all: [(String, String, String, String)] = [
            ("391/31/9 Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("391/31/9 Trần Hưng Đạo, Quận 5", "391/31/9", "tran hung dao", "quan 5"),
            ("391/31/9 Tran Hung Dao, P.10, Q.5, TP.HCM", "391/31/9", "tran hung dao", "p 10 q 5 tp hcm"),
            ("391/31/9 đường Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("391/31/9 Đ. Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("391/31/9, Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("391 / 31 / 9 Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("391/ 31 /9 Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("391\\31\\9 Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("391 xẹt 31 xẹt 9 Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("391 xuyệt 31 Trần Hưng Đạo", "391/31", "tran hung dao", ""),
            ("391 xéc 31 Trần Hưng Đạo", "391/31", "tran hung dao", ""),
            ("9 xẹt 3 Lê Văn Sỹ", "9/3", "le van sy", ""),
            ("số 391/31/9 Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("Số nhà 391/31/9 Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("nhà số 391/31/9 Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("SỐ 9 HẺM 391/31 TRẦN HƯNG ĐẠO", "391/31/9", "tran hung dao", ""),
            ("9 hẻm 391/31 Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("9 Hẻm 391/31 Đường Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("nhà 9, hẻm 391/31, Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("hẻm 391/31 số 9 Trần Hưng Đạo", "391/31/9", "tran hung dao", ""),
            ("hẻm số 391 Trần Hưng Đạo", "hẻm 391", "tran hung dao", ""),
            ("391/9 Hẻm 391 Trần Hưng Đạo", "391/9", "tran hung dao", ""),
            ("hẻm 391 Trần Hưng Đạo", "hẻm 391", "tran hung dao", ""),
            ("Hẻm 391 Trần Hưng Đạo, phường Cầu Kho", "hẻm 391", "tran hung dao", "phuong cau kho"),
            ("hem 391/31 tran hung dao", "hẻm 391/31", "tran hung dao", ""),
            ("h. 391 Trần Hưng Đạo", "hẻm 391", "tran hung dao", ""),
            ("ngõ 12 Trần Phú", "hẻm 12", "tran phu", ""),
            ("kiệt 12 Trần Phú", "hẻm 12", "tran phu", ""),
            ("12B Nguyễn Trãi", "12B", "nguyen trai", ""),
            ("12b Nguyễn Trãi", "12B", "nguyen trai", ""),
            ("45/2A Lê Lợi", "45/2A", "le loi", ""),
            ("45A/2 Lê Lợi", "45A/2", "le loi", ""),
            ("12 bis Nguyễn Trãi", "12BIS", "nguyen trai", ""),
            ("12Bis Nguyễn Trãi", "12BIS", "nguyen trai", ""),
            ("18 Bis/43 Nguyễn Thị Minh Khai", "18BIS/43", "nguyen thi minh khai", ""),
            ("93/3Đ Tân Thắng", "93/3D", "tan thang", ""),
            ("70-72 Lê Thánh Tôn", "70", "le thanh ton", ""),
            ("70 - 72 Lê Thánh Tôn", "70", "le thanh ton", ""),
            ("70–72–74 Lê Thánh Tôn", "70", "le thanh ton", ""),
            ("70 & 72 Lê Thánh Tôn", "70", "le thanh ton", ""),
            ("Tầng 19, Tòa nhà Vincom, 72 Lê Thánh Tôn, Quận 1", "72", "le thanh ton", "quan 1"),
            ("Lầu 2, 72 Lê Thánh Tôn", "72", "le thanh ton", ""),
            ("120 CMT8", "120", "cach mang thang 8", ""),
            ("120 Cách Mạng Tháng Tám", "120", "cach mang thang 8", ""),
            ("120 Cách Mạng Tháng 8", "120", "cach mang thang 8", ""),
            ("8 3/2", "8", "3 thang 2", ""),
            ("8 Đường 3/2, Quận 10", "8", "3 thang 2", "quan 10"),
            ("8/118 3 Tháng 2", "8/118", "3 thang 2", ""),
            ("8/118 Ba Tháng Hai", "8/118", "3 thang 2", ""),
            ("15 XVNT", "15", "xo viet nghe tinh", ""),
            ("15 NKKN", "15", "nam ky khoi nghia", ""),
            ("20 QL13", "20", "quoc lo 13", ""),
            ("20 QL 13", "20", "quoc lo 13", ""),
            ("20 Quốc lộ 13", "20", "quoc lo 13", ""),
            ("20/5 QL1K", "20/5", "quoc lo 1k", ""),
            ("20 TL10", "20", "tinh lo 10", ""),
            ("20 Đường số 7", "20", "so 7", ""),
            ("20 Đường số 07", "20", "so 7", ""),
            ("20 số 7", "20", "so 7", ""),
            ("20 Đ. Số 7, KDC Bình Hưng", "20", "so 7", "kdc binh hung"),
            ("20 Đại lộ Bình Dương", "20", "binh duong", ""),
            ("985/71/12/37 Hương lộ 2", "985/71/12/37", "huong lo 2", ""),
            ("0391 Trần Hưng Đạo", "0391", "tran hung dao", ""),
        ]
        for (text, way, street, area) in all {
            guard let a = HouseAddress(text) else { XCTFail("\(text): nothing read"); continue }
            XCTAssertEqual((a.isAlley ? "hẻm " : "") + a.number, way, text)
            XCTAssertEqual(a.street, street, text)
            XCTAssertEqual(a.area, area, text)
        }
        XCTAssertGreaterThanOrEqual(all.count, 60)
    }
    /// Without a comma nobody knows yet where the name ends: the list of streets decides.
    func testTheAreaWithoutAComma() throws {
        XCTAssertEqual(HouseAddress("19/5 Nguyễn Ảnh Thủ phường Hiệp Thành quận 12")?.street, "nguyen anh thu phuong hiep thanh quan 12")
        let houses = try XCTUnwrap(HouseNumbers(Self.file()))
        XCTAssertEqual(houses.find(try XCTUnwrap(HouseAddress("105 Lê Thử quận 5")), near: nil).map(\.area), ["Quận 5"])
        XCTAssertEqual(houses.find(try XCTUnwrap(HouseAddress("105 Lê Thử Q5")), near: nil).map(\.area), ["Quận 5"])
        XCTAssertEqual(houses.find(try XCTUnwrap(HouseAddress("105 Lê Thử, bình thạnh")), near: nil).map(\.area), ["Quận Bình Thạnh"])
        // "15" is not "5".
        XCTAssertEqual(houses.find(try XCTUnwrap(HouseAddress("105 Lê Thử, phường 5")), near: nil).count, 2)
    }
    func testWordsThatAreNoAddress() {
        for text in ["", "9", "391/31/9", "Trần Hưng Đạo", "Chợ Bến Thành", "Landmark 81", "quán 391", "số 5 phường 1", "12 quận 5", "Tầng 3", "hẻm 391", "10.7769, 106.7009", "100000 Lê Lợi", "24h", "Hẻm 391 › 31 › số 9 · Quận 5"] {
            XCTAssertNil(HouseAddress(text), text)
        }
        // A name that begins with a number is one as well; no street has it, so nothing is found.
        XCTAssertEqual(HouseNumbers(Self.file())?.find(HouseAddress("7 Eleven")!, near: nil), [])
    }
    func testTheWayInWords() {
        XCTAssertEqual(HouseAddress("391/31/9 Trần Hưng Đạo")?.way, "Hẻm 391 › 31 › số 9")
        XCTAssertEqual(HouseAddress("391/31/9 Trần Hưng Đạo")?.brief, "Hẻm 391/31 · số 9")
        XCTAssertEqual(HouseAddress("hẻm 391/31 Trần Hưng Đạo")?.way, "Hẻm 391 › 31")
        XCTAssertEqual(HouseAddress("hẻm 391 Trần Hưng Đạo")?.brief, "Hẻm 391")
        XCTAssertEqual(HouseAddress("9 Trần Hưng Đạo")?.way, "Số 9")
        XCTAssertNil(HouseAddress("9 Trần Hưng Đạo")?.brief)
    }

    // MARK: A made-up town

    /// Lê Thử in Quận 5 runs east: 101, 111 … 191 on the left (north), 100 … 190 on the right, 40 m apart. At 151 an alley goes north, with a branch 12 of it.
    /// Lê Thử in Quận Bình Thạnh lies 6 km further north, with four houses.
    static func file(side: Int = 1) -> Data {
        var b: [UInt8] = Array("GNSN".utf8) + [1]
        func u(_ v: Int) { var v = v; while v > 127 { b.append(UInt8(v & 127 | 128)); v >>= 7 }; b.append(UInt8(v)) }
        func i(_ v: Int) { u(v >= 0 ? v * 2 : -v * 2 - 1) }
        func text(_ s: String) { u(s.utf8.count); b += Array(s.utf8) }
        text("2026-12-16")
        u(2); text("Quận 5"); text("Quận Bình Thạnh")
        u(2)
        // The middle of the first street is at 0, 0.
        text("Lê Thử"); u(1); i(0); i(0); u(side)
        for first in [101, 100] {
            u(10)
            for k in 0..<10 { u(k == 0 ? first : 10); i(k == 0 ? -180 : 40); i(k == 0 ? 0 : 0) }
        }
        u(3)
        // 151: from 20, 0 straight north for 200 m; house 10 stands 60 m in, house 20 at 90 m.
        u(0); u(1); u(151 * 2); u(2); i(20); i(0); i(0); i(200); u(2); u(10); i(60); u(10); i(30)
        // 151/12: from 100 m up that alley to the west, 80 m; no house known.
        u(1); u(1); u(12 * 2); u(2); i(0); i(100); i(-80); i(0); u(0)
        // 171B: only a point, 50 m north of the street.
        u(0); u(1); u(171 * 2 + 1); text("B"); u(1); i(60); i(50); u(0)
        text(""); u(2); i(0); i(6000); u(0)
        u(4)
        for k in 0..<4 { u(k == 0 ? 101 : 2); i(k == 0 ? -30 : 20); i(0) }
        u(0); u(0)
        return Data(b)
    }
    private func at(_ x: Double, _ y: Double) -> Coord { Coord(10.8 + y / 111_195, 106.7 + x / (111_195 * cos(10.8 * .pi / 180))) }
    private func find(_ words: String, near: Coord? = nil, file: Data = file()) throws -> [HouseNumbers.Spot] {
        try XCTUnwrap(HouseNumbers(file)).find(XCTUnwrap(HouseAddress(words)), near: near)
    }
    private func check(_ spot: HouseNumbers.Spot?, _ x: Double, _ y: Double, line: UInt = #line) {
        guard let spot else { return XCTFail("nothing found", line: line) }
        XCTAssertLessThan(Geo.distance(spot.coord, at(x, y)), 1.5, "\(spot)", line: line)
    }

    func testHousesAtTheStreet() throws {
        XCTAssertEqual(HouseNumbers(Self.file())?.count, 2)
        XCTAssertEqual(HouseNumbers(Self.file())?.day, "2026-12-16")
        let here = at(0, 300)
        check(try find("101 Lê Thử", near: here).first, -180, 0)
        // Between 121 and 131.
        check(try find("125 Lê Thử", near: here).first, -180 + 40 * 2.4, 0)
        // A little past the last one it is still there, far past it nobody knows.
        check(try find("199 Lê Thử", near: here).first, 180, 0)
        XCTAssertEqual(try find("260 Lê Thử", near: here), [])
        XCTAssertEqual(try find("101 Lê Lợi", near: here), [])
        let spot = try XCTUnwrap(find("125 Lê Thử", near: here).first)
        XCTAssertEqual(spot.name, "125 Lê Thử")
        XCTAssertEqual(spot.note, "Nhà mặt đường · Quận 5")
        XCTAssertTrue(spot.isSure)
    }
    func testTheSameNameInTwoDistricts() throws {
        XCTAssertEqual(try find("105 Lê Thử", near: at(0, 0)).map(\.area), ["Quận 5", "Quận Bình Thạnh"])
        XCTAssertEqual(try find("105 Lê Thử", near: at(0, 6000)).map(\.area), ["Quận Bình Thạnh", "Quận 5"])
        XCTAssertEqual(try find("105 Lê Thử, Quận 5", near: at(0, 6000)).map(\.area), ["Quận 5"])
        // Nobody means a street so far away, unless they name its district.
        XCTAssertEqual(try find("105 Lê Thử", near: at(0, 34_000)).map(\.area), ["Quận Bình Thạnh"])
        XCTAssertEqual(try find("105 Lê Thử", near: at(0, 90_000)), [])
        XCTAssertEqual(try find("105 Lê Thử, Quận 5", near: at(0, 90_000)).map(\.area), ["Quận 5"])
        // The rest of the name is still to be typed.
        XCTAssertEqual(try find("105 Lê Th", near: at(0, 0)).count, 2)
        XCTAssertEqual(try find("105 Lê", near: at(0, 0)), [])
    }
    func testHousesInAlleys() throws {
        let here = at(0, 300)
        // Its mouth; between two known houses; a little past them; the branch by the usual distances.
        check(try find("hẻm 151 Lê Thử", near: here).first, 20, 0)
        check(try find("151/15 Lê Thử", near: here).first, 20, 75)
        check(try find("151/22 Lê Thử", near: here).first, 20, 90 + 2.3 * 2)
        check(try find("151/12/3 Lê Thử", near: here).first, 20 - (25 + 2.3 * 3), 100)
        // Never past the end of the alley.
        check(try find("151/12/90 Lê Thử", near: here).first, -60, 100)
        let deep = try XCTUnwrap(find("151/12/3 Lê Thử", near: here).first)
        XCTAssertTrue(deep.isSure)
        XCTAssertEqual(deep.note, "Hẻm 151 › 12 › số 3 · Quận 5")
        // An alley that is only a point.
        check(try find("171B/4 Lê Thử", near: here).first, 60, 50)
    }
    /// What is not known has to be said.
    func testAlleysThatNobodyHasDrawn() throws {
        let branch = try XCTUnwrap(find("151/40/3 Lê Thử", near: at(0, 300)).first)
        XCTAssertFalse(branch.isSure)
        XCTAssertEqual(branch.note, "Chưa rõ hẻm 40, dẫn vào hẻm 151 · Quận 5")
        // Where the number 40 of the alley should be.
        check(branch, 20, 90 + 2.3 * 20)
        let mouth = try XCTUnwrap(find("131/3 Lê Thử", near: at(0, 300)).first)
        XCTAssertFalse(mouth.isSure)
        XCTAssertEqual(mouth.note, "Chưa rõ hẻm 131, dẫn tới chỗ số 131 ngoài đường · Quận 5")
        check(mouth, -60, 0)
        // A sure place comes before a nearer guess.
        let known = try find("151/10 Lê Thử", near: at(0, 6000))
        XCTAssertEqual(known.first?.area, "Quận 5")
        XCTAssertEqual(known.first?.isSure, true)
    }
    /// The server may know the very house. It comes first then, once.
    func testTheServersOwnHouses() {
        let own = [SavedPlace(name: "151/10 Lê Thử", address: "Hẻm 151 › số 10 · Quận 5", coord: at(20, 60)), SavedPlace(name: "151/10 Lê Thử", address: "Quận Bình Thạnh", coord: at(0, 6000))]
        let house = SavedPlace(name: "151/10 Lê Thử", address: "Phường 1, Quận 5", coord: at(24, 66)), shop = SavedPlace(name: "Tiệm Thử", address: "151/10 Đường Lê Thử, Quận 5", coord: at(25, 66))
        let street = SavedPlace(name: "Lê Thử", address: "Quận 5", coord: at(0, 0)), other = SavedPlace(name: "151/12 Lê Thử", address: "Quận 5", coord: at(20, 66))
        var (doors, found) = SearchOrder.merge(own, [street, house, other, shop], words: "151/10 lê thử, quận 5")
        XCTAssertEqual(doors, [house, shop, own[1]])
        XCTAssertEqual(found, [street, other])
        (doors, found) = SearchOrder.merge(own, [street, other], words: "151/10 Lê Thử")
        XCTAssertEqual(doors, own)
        XCTAssertEqual(found, [street, other])
        (doors, found) = SearchOrder.merge([], [street, house], words: "Chợ Lê Thử")
        XCTAssertEqual(found, [street, house])
    }
    func testNumbersBesideTheRider() throws {
        let houses = try XCTUnwrap(HouseNumbers(Self.file())), alley = try XCTUnwrap(HouseAddress("151/12/3 Lê Thử, Quận 5")), end = at(-12, 100)
        // Eastwards the numbers grow, and the odd ones are on the left.
        let east = try XCTUnwrap(houses.passing(at(-100, 4), heading: 90, to: alley, at: end))
        XCTAssertEqual(east, .init(number: 121, target: 151, side: .left))
        XCTAssertEqual(east.text(for: alley), "Số 121 · hẻm 151 trái")
        XCTAssertEqual(east.text(for: alley, isShort: true), "121 · hẻm 151 trái")
        XCTAssertEqual(houses.passing(at(20, 4), heading: 80, to: alley, at: end)?.text(for: alley), "Hẻm 151 bên trái")
        XCTAssertEqual(houses.passing(at(140, 4), heading: 90, to: alley, at: end)?.text(for: alley), "Số 181 · tới hẻm 151")
        XCTAssertEqual(houses.passing(at(140, 4), heading: 270, to: alley, at: end)?.text(for: alley), "Số 181 · hẻm 151 phải")
        let front = try XCTUnwrap(HouseAddress("160 Lê Thử"))
        XCTAssertEqual(houses.passing(at(-100, -4), heading: 90, to: front, at: at(60, 0))?.text(for: front), "Số 120 · số 160 phải")
        let letter = try XCTUnwrap(HouseAddress("171B/4 Lê Thử, Quận 5"))
        XCTAssertEqual(houses.passing(at(20, 4), heading: 90, to: letter, at: at(60, 50))?.text(for: letter), "Số 151 · hẻm 171B trái")
        // On another street, or where nobody knows the numbers.
        XCTAssertNil(houses.passing(at(-100, 60), heading: 90, to: alley, at: end))
        XCTAssertNil(houses.passing(at(400, 0), heading: 270, to: alley, at: end))
        // Nobody knows on which side the odd numbers are.
        let blind = try XCTUnwrap(HouseNumbers(Self.file(side: 0)))
        XCTAssertEqual(blind.passing(at(-100, 4), heading: 90, to: alley, at: end)?.text(for: alley), "Số 121 · tới hẻm 151")
        // The street of that name where the ride ends, not the other one.
        XCTAssertNil(houses.passing(at(-100, 4), heading: 90, to: alley, at: at(0, 6000)))
    }
    /// In the middle of a wide road there is a wall: past the alley, round its end and back on the other side.
    func testTheAlleyBeyondTheWall() throws {
        let houses = try XCTUnwrap(HouseNumbers(Self.file())), alley = try XCTUnwrap(HouseAddress("151/10 Lê Thử")), end = at(20, 60)
        let way = Track([at(-180, -8), at(100, -8), at(100, 6), at(20, 6), at(20, 60)])
        func words(_ x: Double, _ y: Double, _ heading: Double, after meters: Double) -> String? {
            houses.passing(at(x, y), heading: heading, to: alley, at: end, ahead: Track([at(x, y)] + way.part(from: meters, to: way.length).dropFirst()))?.text(for: alley)
        }
        // There and past it no word of the side: it is on the left now, and will be on the right.
        XCTAssertEqual(words(-100, -8, 90, after: 80), "Số 121 · tới hẻm 151")
        XCTAssertEqual(words(20, -8, 90, after: 200), "Hẻm 151")
        XCTAssertEqual(words(60, -8, 90, after: 240), "Số 161 · tới hẻm 151")
        XCTAssertEqual(words(70, 6, 270, after: 324), "Số 163 · hẻm 151 phải")
        XCTAssertEqual(words(24, 6, 270, after: 370), "Hẻm 151 bên phải")
        // Straight to it, and into it.
        let straight = Track([at(-100, -8), at(20, -8), at(20, 60)])
        XCTAssertEqual(houses.passing(at(-100, -8), heading: 90, to: alley, at: end, ahead: straight)?.text(for: alley), "Số 121 · hẻm 151 trái")
    }
    /// A broken file is no file.
    func testBrokenFiles() {
        let good = Self.file()
        XCTAssertNil(HouseNumbers(Data()))
        XCTAssertNil(HouseNumbers(Data("GNSN".utf8)))
        XCTAssertNil(HouseNumbers(Data([9]) + good))
        for n in 0..<good.count { XCTAssertNil(HouseNumbers(good.prefix(n)), "\(n) bytes") }
        var random = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            var bad = good
            for _ in 0..<3 { bad[Int.random(in: 5..<bad.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            // Whatever it says, it must not crash.
            if let houses = HouseNumbers(bad) {
                _ = houses.find(HouseAddress("151/12/3 Lê Thử")!, near: at(0, 0))
                _ = houses.passing(at(-100, 4), heading: 90, to: HouseAddress("151/12/3 Lê Thử")!, at: at(0, 100))
            }
        }
    }
}
