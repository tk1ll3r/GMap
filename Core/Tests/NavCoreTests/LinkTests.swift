import XCTest
@testable import NavCore

final class LinkTests: XCTestCase {
    func testLinksWithAPoint() {
        let c = Coord(10.7725, 106.698)
        for text in ["https://www.google.com/maps/search/10.7725,+106.698?entry=tts", "https://maps.apple.com/?ll=10.7725,106.698&q=Ch%E1%BB%A3",
                     "https://maps.apple.com/place?coordinate=10.7725,106.698&name=X", "geo:10.7725,106.698?z=16",
                     "geo:0,0?q=10.7725,106.698(Ben%20Thanh)", "Gặp ở đây: https://maps.google.com/?q=10.7725,106.698 nhé"] {
            guard case .point(let p, _)? = SharedLink.read(text) else { XCTFail(text); continue }
            XCTAssertEqual(p, c, text)
        }
        XCTAssertEqual(SharedLink.read("https://www.google.com/maps/place/Ch%E1%BB%A3+B%E1%BA%BFn+Th%C3%A0nh/@10.77,106.69,17z/data=!3d10.7725!4d106.698"),
                       .point(c, name: "Chợ Bến Thành"))
    }
    func testLinksWithoutAPoint() {
        XCTAssertEqual(SharedLink.read("Chợ Bến Thành\nhttps://maps.app.goo.gl/AbC123?g_st=ic"),
                       .short(URL(string: "https://maps.app.goo.gl/AbC123?g_st=ic")!))
        XCTAssertEqual(SharedLink.read("https://goo.gl/maps/xyz"), .short(URL(string: "https://goo.gl/maps/xyz")!))
        // What a short link from the iPhone app turns into: a name and an id, no coordinates.
        XCTAssertEqual(SharedLink.read("https://maps.google.com/?q=Ch%E1%BB%A3+B%E1%BA%BFn+Th%C3%A0nh,+Qu%E1%BA%ADn+1&ftid=0x31752f:0x1&entry=gps"),
                       .name("Chợ Bến Thành, Quận 1"))
        XCTAssertNil(SharedLink.read("https://example.com/hello"))
        XCTAssertNil(SharedLink.read("chợ bến thành"))
        XCTAssertNil(SharedLink.read("  "))
    }
    func testDegrees() throws {
        let c = try XCTUnwrap(SharedLink.coordinate(in: "10°46'37.0\"N 106°41'43.0\"E"))
        XCTAssertEqual(c.lat, 10.776944, accuracy: 1e-5)
        XCTAssertEqual(c.lon, 106.695278, accuracy: 1e-5)
    }

    /// Rows of decoding.csv and shortCodeTests.csv in google/open-location-code.
    func testPlusCodes() throws {
        for (code, south, west, north, east) in [
            ("7FG49QCJ+2V", 20.37, 2.782125, 20.370125, 2.78225), ("7FG49QCJ+2VX", 20.3701, 2.78221875, 20.370125, 2.78225),
            ("7FG49QCJ+2VXGJ", 20.370113, 2.782234375, 20.370114, 2.78223632813), ("8FVC2222+22", 47.0, 8.0, 47.000125, 8.000125),
            ("4VCPPQGP+Q9", -41.273125, 174.785875, -41.273, 174.786), ("6FH56C22+22", 1.2, 3.4, 1.200125, 3.400125),
            ("5PVX2JXR+R6G29VC", -12.95044812, 119.640568847656, -12.95044808, 119.640568969727),
        ] {
            let c = try XCTUnwrap(PlusCode.find(in: code)?.coordinate(), code)
            XCTAssertEqual(c.lat, (south + north) / 2, accuracy: 1e-7, code)
            XCTAssertEqual(c.lon, (west + east) / 2, accuracy: 1e-7, code)
        }
        for (full, lat, lon, short) in [
            ("9C3W9QCJ+2VX", 51.3852125, -1.217765625, "9QCJ+2VX"), ("9C3W9QCJ+2VX", 51.3701125, -1.202665625, "9QCJ+2VX"),
            ("8FVC2GGG+GG", 46.976, 8.526, "2GGG+GG"), ("8FRCXGGG+GG", 47.026, 8.526, "XGGG+GG"), ("8FR9GXGG+GG", 46.526, 8.026, "GXGG+GG"),
            ("8FRCG2GG+GG", 46.526, 7.976, "G2GG+GG"), ("CFX22222+22", 89.6, 0.0, "2222+22"), ("2CXXXXXX+XX", -81.0, 0.0, "XXXXXX+XX"),
            ("8FRCG2GG+GG", 46.526, 7.976, "8frCG2GG+gG"),
        ] {
            let c = try XCTUnwrap(PlusCode.find(in: short)?.coordinate(near: Coord(lat, lon)), short), wanted = try XCTUnwrap(PlusCode.decode(full)).centre
            XCTAssertEqual(c.lat, wanted.lat, accuracy: 1e-7, "\(short) \(lat)")
            XCTAssertEqual(c.lon, wanted.lon, accuracy: 1e-7, "\(short) \(lat)")
        }
        XCTAssertNil(PlusCode.find(in: "9QCJ+2VX")?.coordinate(), "a short code alone has no place")
    }
    func testPlusCodeInText() {
        XCTAssertEqual(PlusCode.find(in: "QMFX+2W Quận 1, Hồ Chí Minh"), PlusCode(code: "QMFX+2W", locality: "Quận 1, Hồ Chí Minh"))
        XCTAssertEqual(SharedLink.read("https://maps.google.com/?q=QMFX%2B2W+Qu%E1%BA%ADn+1&ftid=0x1:0x2"),
                       .plusCode(PlusCode(code: "QMFX+2W", locality: "Quận 1")))
        XCTAssertNil(PlusCode.find(in: "1+1 là 2, gọi 0903+123"))
        XCTAssertNil(PlusCode.find(in: "https://www.google.com/maps/@10.7,106.6,15z"))
    }
}
