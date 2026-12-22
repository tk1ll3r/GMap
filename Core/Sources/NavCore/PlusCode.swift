import Foundation

/// Open Location Codes, the "7P28QPG4+4P" on shared places. Decoded here, without asking anyone.
public struct PlusCode: Equatable, Sendable {
    private static let digits = Array("23456789CFGHJMPQRVWX")
    /// Upper case, with its plus sign.
    public let code: String
    /// The words after a short code, "Quận 1, Hồ Chí Minh", which say where its missing first half is.
    public let locality: String

    /// The first plus code in the text, full or shortened.
    public static func find(in text: String) -> PlusCode? {
        let set = "[23456789CFGHJMPQRVWX]"
        guard let m = SharedLink.match("(?<![0-9A-Z])(\(set){4}|\(set){6}|\(set){8})\\+(\(set){2,7})?(?![0-9A-Z])", text) else { return nil }
        let code = (m[1] + "+" + m[2]).uppercased()
        // Four digits in front and nothing behind is too vague to be meant as a place.
        guard m[1].count == 8 || !m[2].isEmpty else { return nil }
        let rest = text.replacingOccurrences(of: m[0], with: " ").replacingOccurrences(of: "+", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return PlusCode(code: code, locality: rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,;-")))
    }

    public var isFull: Bool { code.firstIndex(of: "+").map { code.distance(from: code.startIndex, to: $0) == 8 } ?? false }

    /// The middle of the area. Short codes need a point in or near their locality.
    public func coordinate(near reference: Coord? = nil) -> Coord? {
        if isFull { return Self.decode(code)?.centre }
        guard let reference else { return nil }
        let missing = 8 - code.distance(from: code.startIndex, to: code.firstIndex(of: "+")!)
        guard let area = Self.decode(String(Self.encode(reference).prefix(missing)) + code) else { return nil }
        // The reference may lie across the edge of its cell: take the nearest of the neighbouring ones.
        let step = pow(20.0, Double(2 - missing / 2))
        func nearest(_ value: Double, _ wanted: Double, limit: Double) -> Double {
            if wanted - value > step / 2, value + step <= limit { return value + step }
            if value - wanted > step / 2, value - step >= -limit { return value - step }
            return value
        }
        let c = Coord(nearest(area.centre.lat, reference.lat, limit: 90), nearest(area.centre.lon, reference.lon, limit: 180))
        return c.isValid ? c : nil
    }

    static func decode(_ code: String) -> (centre: Coord, height: Double, width: Double)? {
        let values = code.filter { $0 != "+" }.compactMap { digits.firstIndex(of: $0) }
        guard values.count >= 8, values.count == code.count - 1 else { return nil }
        var lat = -90.0, lon = -180.0, height = 400.0, width = 400.0
        for i in stride(from: 0, to: min(values.count, 10) - 1, by: 2) {
            height /= 20
            width /= 20
            lat += Double(values[i]) * height
            lon += Double(values[i + 1]) * width
        }
        // From the eleventh digit on, each one picks a cell in a grid of 5 rows and 4 columns.
        for v in values.dropFirst(10) {
            height /= 5
            width /= 4
            lat += Double(v / 4) * height
            lon += Double(v % 4) * width
        }
        let c = Coord(lat + height / 2, lon + width / 2)
        return c.isValid ? (c, height, width) : nil
    }

    /// Eight digits, enough to complete a short code.
    static func encode(_ c: Coord) -> String {
        var lat = min(max(c.lat + 90, 0), 179.999999), lon = min(max(c.lon + 180, 0), 359.999999)
        var out = "", size = 20.0
        for _ in 0..<4 {
            out.append(digits[Int(lat / size)])
            out.append(digits[Int(lon / size)])
            lat.formTruncatingRemainder(dividingBy: size)
            lon.formTruncatingRemainder(dividingBy: size)
            size /= 20
        }
        return out
    }
}
