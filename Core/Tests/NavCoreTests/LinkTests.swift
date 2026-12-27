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
        XCTAssertEqual(SharedLink.read("Quán ở đây (https://maps.app.goo.gl/AbC123)."), .short(URL(string: "https://maps.app.goo.gl/AbC123")!))
        // What a short link from the iPhone app turns into: a name and a number, no coordinates.
        let phone = "https://maps.google.com/?q=Ch%E1%BB%A3+B%E1%BA%BFn+Th%C3%A0nh,+Qu%E1%BA%ADn+1&ftid=0x31752f:0x5e26be111bfd42e3&entry=gps"
        XCTAssertEqual(SharedLink.read(phone), .google(0x5e26be111bfd42e3, name: "Chợ Bến Thành, Quận 1"))
        XCTAssertEqual(SharedLink.read(phone, asksGoogle: false), .name("Chợ Bến Thành, Quận 1"))
        XCTAssertNil(SharedLink.read("https://example.com/hello"))
        XCTAssertNil(SharedLink.read("chợ bến thành"))
        XCTAssertNil(SharedLink.read("  "))
    }
    func testGoogleNumbers() {
        // A place without a pin: the middle of the map view must not be taken for it.
        let view = "https://www.google.com/maps/place/Lao+Chai/@22.3,103.8,14z/data=!4m2!3m1!1s0x36cd46db29177ed7:0xef48006267426244?entry=gps"
        XCTAssertEqual(SharedLink.read(view), .google(0xef48006267426244, name: "Lao Chai"))
        XCTAssertEqual(SharedLink.read(view, asksGoogle: false), .point(Coord(22.3, 103.8), name: "Lao Chai"))
        XCTAssertEqual(SharedLink.read("https://www.google.com.vn/maps?cid=12"), .google(12, name: ""))
        // The pin is there: nobody has to be asked.
        XCTAssertEqual(SharedLink.read("https://www.google.com/maps/place/X1/@10.7,106.6,17z/data=!4m6!3m5!1s0x1:0x2!8m2!3d10.7725!4d106.698"),
                       .point(Coord(10.7725, 106.698), name: "X1"))
        XCTAssertEqual(SharedLink.read("https://maps.google.com/maps?q=Lao+Chai&ll=22.3,103.8&cid=12"), .google(12, name: "Lao Chai"), "ll is the view")
        // Exact coordinates beside the number.
        XCTAssertEqual(SharedLink.read("https://maps.google.com/?q=10.7725,106.698&ftid=0x1:0x2"), .point(Coord(10.7725, 106.698), name: nil))
        // As websites link to a place: the same number in other letters.
        XCTAssertEqual(SharedLink.read("https://www.google.com/maps/search/?api=1&query=Ho%C3%A0n+Ki%E1%BA%BFm&query_place_id=ChIJlclXM5WrNTERDqL5tGu_ugE"),
                       .google(0x1babf6bb4f9a20e, name: "Hoàn Kiếm"))
        // What was looked at before the place itself.
        XCTAssertEqual(SharedLink.read("https://www.google.com/maps/place/X1/@10.7,106.6,14z/data=!4m18!1m12!4m11!1m6!1m2!1s0x3:0x4!2m2!1d106.75!2d10.9!3m5!1s0x1:0x2"),
                       .google(2, name: "X1"))
        XCTAssertNil(SharedLink.read("https://example.com/?ftid=0x1:0x2"), "not Google")
        XCTAssertNil(SharedLink.read("https://notgoogle.com/?ftid=0x1:0x2"), "not Google")
    }
    func testWays() {
        // The end counts, neither the start nor the middle of the map view.
        XCTAssertEqual(SharedLink.read("https://www.google.com/maps/dir/10.7798,106.699/10.7725,106.698/@10.776,106.69,15z/data=!3m1!4b1"),
                       .point(Coord(10.7725, 106.698), name: nil))
        XCTAssertEqual(SharedLink.read("https://www.google.com/maps/dir/10.7798,106.699/Nh%C3%A0+h%C3%A1t/@10.77,106.6,13z/data=!4m10!4m9!1m1!4e1!1m5!1m1!1s0x1:0x2!2m2!1d106.7031715!2d10.7766128!3e0?entry=tts"),
                       .point(Coord(10.7766128, 106.7031715), name: "Nhà hát"))
        XCTAssertEqual(SharedLink.read("https://www.google.com/maps/dir//Nh%C3%A0+h%C3%A1t"), .name("Nhà hát"))
        let known = "https://www.google.com/maps/dir//Nh%C3%A0+h%C3%A1t/data=!4m6!4m5!1m1!4e2!1m2!1m1!1s0x31752f4649e7ca29:0x55f531b6120cae3b?sa=X"
        XCTAssertEqual(SharedLink.read(known), .google(0x55f531b6120cae3b, name: "Nhà hát"))
        XCTAssertEqual(SharedLink.read(known, asksGoogle: false), .name("Nhà hát"))
        // Only the start is known here, and it must not be taken for the end.
        XCTAssertEqual(SharedLink.read("https://www.google.com/maps/dir/Ch%E1%BB%A3/Nh%C3%A0+h%C3%A1t/@10.77,106.6,13z/data=!4m8!4m7!1m5!1m1!1s0x1:0x2!2m2!1d106.698!2d10.7725!1m0"),
                       .name("Nhà hát"))
    }
    /// Pieces of Google's own answers.
    func testGoogleAnswers() throws {
        let cafe = #"[["0x31752f6a86db62e3:0x5e26be111bfd42e3","The Hummingbird Café \u0026 Roastery, 103BIS Võ Thị Sáu, Xuân Hòa, Hồ Chí Minh",[10.7864174,106.6910119],"6784318869373534947"],"The Hummingbird Café \u0026 Roastery",["103BIS Võ Thị Sáu"]"#
        let place = try XCTUnwrap(GooglePlace.read(cafe, id: 0x5e26be111bfd42e3, name: "The Hummingbird Café & Roastery, 103BIS Võ Thị Sáu"))
        XCTAssertEqual(place.name, "The Hummingbird Café & Roastery")
        XCTAssertEqual(place.address, "103BIS Võ Thị Sáu, Xuân Hòa, Hồ Chí Minh")
        XCTAssertEqual(place.coord, Coord(10.7864174, 106.6910119))
        XCTAssertNil(GooglePlace.read(cafe, id: 1, name: "The Hummingbird Café"), "another place")
        XCTAssertNil(GooglePlace.read("initEmbed([null,null,null,null,null,[],null,[\"vi\"]", id: 1, name: "X"), "no place at all")

        let circus = #"["0x31752f0044ed09dd:0xa7292212cfaecce","QMC4+63C Rạp Xiếc, Đ. Lữ Gia, Phú Thọ, Hồ Chí Minh",[10.7705747,106.6551327]],"Rạp Xiếc""#
        XCTAssertEqual(GooglePlace.read(circus, id: 0xa7292212cfaecce, name: "QMC4 63C Rạp Xiếc")?.address, "Đ. Lữ Gia, Phú Thọ, Hồ Chí Minh")
    }
    func testGoogleHouses() {
        let house = #"["0x1:0x2","25A Đặng Thai Mai, Cầu Kiệu, Hồ Chí Minh",[10.8,106.68]],"25A Đặng Thai Mai""#
        // Houses get new numbers at Google; the one on the door has to be the same.
        XCTAssertEqual(GooglePlace.read(house, id: 9, name: "25A Đặng Thai Mai, Phường 7, Phú Nhuận")?.name, "25A Đặng Thai Mai")
        XCTAssertNil(GooglePlace.read(house, id: 2, name: "25 Đặng Thai Mai, Phường 7, Phú Nhuận"))
        XCTAssertNil(GooglePlace.read(#"["0x1:0x2","Dĩ An, Bình Dương",[10.9,106.75]],"Dĩ An""#, id: 2, name: "76-5 Phạm Hồng Thái, Quận 1"), "the whole town")
    }
    func testWordsBesideALink() {
        XCTAssertEqual(SharedLink.words(in: "Google Maps\nNhà hát Thành phố\n7 Lam Sơn, Quận 1, TP.HCM\nhttps://maps.app.goo.gl/AbC123?g_st=ic"),
                       "Nhà hát Thành phố, 7 Lam Sơn, Quận 1, TP.HCM")
        XCTAssertEqual(SharedLink.words(in: "Gặp ở đây: https://maps.app.goo.gl/AbC123 nhé"), "Gặp ở đây, nhé")
        XCTAssertEqual(SharedLink.words(in: "https://maps.app.goo.gl/AbC123"), "")
        XCTAssertEqual(SharedLink.words(in: "  391/31/9 Trần Hưng Đạo "), "391/31/9 Trần Hưng Đạo")
    }
    func testWordsForTheSearch() {
        for (text, words) in [
            ("Bánh Mì Huynh Hoa, 26 Đ. Lê Thị Riêng, Phường Bến Thành, Quận 1, Thành phố Hồ Chí Minh 700000", "Bánh Mì Huynh Hoa, Hồ Chí Minh"),
            ("K-Timbers, 5 Ng. 1 P. Âu Cơ, Tây Hồ, Hanoi, Vietnam", "K-Timbers, Hà Nội"),
            ("Tuan Nam Homestay, Ninh Hải, Hoa Lư, Ninh Bình 430000, Việt Nam", "Tuan Nam Homestay, Ninh Bình"),
            ("Trường Đại học Bách khoa Hà Nội, 1 Đại Cồ Việt, Hà Nội", "Trường Đại học Bách khoa Hà Nội"), ("Nhà hát", "Nhà hát"),
            ("Nhà hát Thành phố, 7 Lam Sơn, Quận 1, TP.HCM", "Nhà hát Thành phố, Hồ Chí Minh"), ("391/31/9 Trần Hưng Đạo, Quận 1", "391/31/9 Trần Hưng Đạo, Quận 1"),
        ] { XCTAssertEqual(GooglePlace.search(for: text), words) }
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
        XCTAssertEqual(SharedLink.read("https://maps.google.com/?q=QMFX%2B2W+Qu%E1%BA%ADn+1&ftid=0x1:0x2", asksGoogle: false),
                       .plusCode(PlusCode(code: "QMFX+2W", locality: "Quận 1")))
        XCTAssertNil(PlusCode.find(in: "1+1 là 2, gọi 0903+123"))
        XCTAssertNil(PlusCode.find(in: "https://www.google.com/maps/@10.7,106.6,15z"))
    }
}
