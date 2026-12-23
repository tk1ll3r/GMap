import Foundation

public enum StreetName {
    /// One spelling for what OpenStreetMap writes in several: letters in one piece, the Vietnamese Đ
    /// instead of its Icelandic twin, and no "Đường" where the name stands by itself.
    public static func clean(_ raw: String) -> String {
        let name = raw.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "\u{D0}", with: "Đ")
            .replacingOccurrences(of: "\u{F0}", with: "đ").trimmingCharacters(in: .whitespaces)
        guard name.lowercased().hasPrefix("đường ") else { return name }
        let rest = name.dropFirst(6).trimmingCharacters(in: .whitespaces)
        // "Đường số 5", "Đường 3 Tháng 2" and "Đường D2" need the word.
        guard let first = rest.first, first.isLetter, first.isUppercase, rest.contains(" "), !rest.lowercased().hasPrefix("số ") else { return name }
        return rest
    }
}

/// Some entries on the map carry a city's English name only.
public enum CityName {
    private static let known = [
        "Ho Chi Minh City": "Thành phố Hồ Chí Minh", "Hanoi": "Hà Nội", "Da Nang": "Đà Nẵng", "Haiphong": "Hải Phòng", "Hai Phong": "Hải Phòng",
        "Can Tho": "Cần Thơ", "Hue": "Huế",
    ]
    public static func vietnamese(_ name: String) -> String { known[name] ?? name }
}

public struct Coord: Codable, Equatable, Hashable, Sendable {
    public var lat: Double
    public var lon: Double
    public init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }
    public var isValid: Bool { lat.isFinite && lon.isFinite && abs(lat) <= 90 && abs(lon) <= 180 }
}

public enum Geo {
    static let metersPerDegree = 111_195.0

    /// East/north metres of `b` seen from `a`. Accurate to well under 1% at route-matching distances.
    public static func offset(_ a: Coord, _ b: Coord) -> (x: Double, y: Double) {
        ((b.lon - a.lon) * metersPerDegree * cos(a.lat * .pi / 180), (b.lat - a.lat) * metersPerDegree)
    }

    public static func distance(_ a: Coord, _ b: Coord) -> Double {
        let o = offset(a, b)
        return (o.x * o.x + o.y * o.y).squareRoot()
    }

    /// The nearest place to `c` on the straight line from `a` to `b`: metres away from it, and the part of the line before it, 0...1.
    public static func nearest(_ c: Coord, from a: Coord, to b: Coord) -> (meters: Double, part: Double) {
        let p = offset(c, a), q = offset(c, b)
        let dx = q.x - p.x, dy = q.y - p.y, square = dx * dx + dy * dy
        let t = square > 0 ? min(max(-(p.x * dx + p.y * dy) / square, 0), 1) : 0
        let x = p.x + t * dx, y = p.y + t * dy
        return ((x * x + y * y).squareRoot(), t)
    }
    static func away(_ c: Coord, from a: Coord, to b: Coord) -> Double { nearest(c, from: a, to: b).meters }

    /// Degrees clockwise from north, 0..<360.
    public static func bearing(_ a: Coord, _ b: Coord) -> Double {
        let o = offset(a, b)
        return normalize(atan2(o.x, o.y) * 180 / .pi)
    }

    public static func normalize(_ degrees: Double) -> Double {
        let r = degrees.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// Smallest angle between two headings, 0...180.
    public static func headingGap(_ a: Double, _ b: Double) -> Double {
        let d = abs(normalize(a) - normalize(b))
        return min(d, 360 - d)
    }

    /// The point `meters` from `a` in the direction `bearing`.
    public static func move(_ a: Coord, bearing: Double, meters: Double) -> Coord {
        let r = bearing * .pi / 180
        return Coord(a.lat + meters * cos(r) / metersPerDegree,
                     a.lon + meters * sin(r) / (metersPerDegree * cos(a.lat * .pi / 180)))
    }

    public static func encodePolyline6(_ points: [Coord]) -> String {
        var out: [UInt8] = []
        var lat = 0, lon = 0
        func add(_ delta: Int) {
            var v = delta < 0 ? ~(delta << 1) : delta << 1
            while v >= 32 { out.append(UInt8(32 | v & 31) + 63); v >>= 5 }
            out.append(UInt8(v) + 63)
        }
        for p in points {
            let a = Int((p.lat * 1e6).rounded()), b = Int((p.lon * 1e6).rounded())
            add(a - lat)
            add(b - lon)
            (lat, lon) = (a, b)
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Google encoded polyline with 6 decimals, as Valhalla returns it. nil when truncated or corrupt.
    public static func decodePolyline6(_ text: String) -> [Coord]? {
        var points: [Coord] = []
        var lat = 0, lon = 0
        var bytes = text.utf8.makeIterator()
        var pending = bytes.next()
        func value() -> Int? {
            var result = 0, shift = 0
            while let byte = pending {
                guard (63...126).contains(byte), shift <= 30 else { return nil }
                pending = bytes.next()
                let chunk = Int(byte) - 63
                result |= (chunk & 31) << shift
                if chunk < 32 { return (result >> 1) ^ -(result & 1) }
                shift += 5
            }
            return nil
        }
        while pending != nil {
            guard let dLat = value(), let dLon = value() else { return nil }
            lat += dLat
            lon += dLon
            let point = Coord(Double(lat) / 1e6, Double(lon) / 1e6)
            guard point.isValid else { return nil }
            points.append(point)
        }
        return points
    }
}
