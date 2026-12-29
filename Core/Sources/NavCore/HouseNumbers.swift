import Foundation

/// Where the houses of TP.HCM stand: the numbers along every street, and the alleys that leave it. Works without a network.
///
/// The file, made by scripts/data/build_numbers.py: "GNSN", 1, its day; the names of the areas; then the streets by name. Numbers are LEB128,
/// with a sign zigzag, and places are whole metres, counted from the place before.
public struct HouseNumbers: Sendable {
    typealias Point = SIMD2<Double>
    private struct Anchor { let number: Int; let at: Point }
    /// `houses`: numbers in it, and how many metres along its line they stand.
    private struct Alley { let path: [String]; let line: [Point]; let houses: [(number: Int, along: Double)] }
    private struct Street {
        let name: String, key: String, area: String, middle: Point
        /// Which side the odd numbers have on the way up: 1 left, 2 right, 0 unknown.
        let side: Int
        let odd: [Anchor], even: [Anchor], alleys: [Alley]
    }
    private let streets: [Street]
    private let byKey: [String: [Int]]
    /// When the data was gathered.
    public let day: String
    public var count: Int { streets.count }

    /// Streets within these metres of the best one are the same search result.
    private static let apart = 200.0
    /// A house stands about so many metres into its alley: some for the way to the first one, some for each number.
    private static let first = 25.0, each = 2.3
    /// Numbers and metres between two known houses, above which nothing is said about the houses between them.
    private static let gap = 40, reach = 300.0
    /// The rider is on the street when they are within so many metres of its houses' line.
    private static let onStreet = 35.0
    /// Nobody means a street of the same name so far away.
    private static let farthest = 30_000.0

    public init?(_ data: Data) {
        var bytes = Reader(bytes: [UInt8](data))
        guard bytes.take(5) == Array("GNSN".utf8) + [1], let day = bytes.text(), let areaCount = bytes.count() else { return nil }
        self.day = day
        var areas = [""], streets: [Street] = [], byKey: [String: [Int]] = [:]
        for _ in 0..<areaCount { guard let area = bytes.text() else { return nil }; areas.append(area) }
        guard let count = bytes.count() else { return nil }
        streets.reserveCapacity(count)
        var name = "", key = ""
        for i in 0..<count {
            guard let own = bytes.text(), let area = bytes.count(), areas.indices.contains(area), let middle = bytes.point(from: .zero), let side = bytes.count() else { return nil }
            if !own.isEmpty { name = own; key = HouseAddress.key(own) }
            var rows: [[Anchor]] = []
            for _ in 0..<2 {
                guard let n = bytes.count() else { return nil }
                var row: [Anchor] = [], number = 0, at = middle
                row.reserveCapacity(n)
                for _ in 0..<n {
                    guard let more = bytes.number(), let next = bytes.point(from: at) else { return nil }
                    number += more
                    at = next
                    row.append(Anchor(number: number, at: at))
                }
                rows.append(row)
            }
            guard let n = bytes.count() else { return nil }
            var alleys: [Alley] = [], path: [String] = [], mouths: [Point] = []
            alleys.reserveCapacity(n)
            for _ in 0..<n {
                guard let same = bytes.count(), same <= path.count, let more = bytes.count() else { return nil }
                path.removeSubrange(same...)
                mouths.removeSubrange(min(same, mouths.count)...)
                for _ in 0..<more { guard let part = bytes.part() else { return nil }; path.append(part) }
                guard let points = bytes.count() else { return nil }
                // Places count from the mouth of the alley that this one leaves, or of the next one outwards that is known.
                var at = mouths.last { $0.x.isFinite } ?? middle, line: [Point] = []
                for _ in 0..<points { guard let next = bytes.point(from: at) else { return nil }; at = next; line.append(at) }
                guard let mouth = line.first, let known = bytes.count() else { return nil }
                var houses: [(number: Int, along: Double)] = [], number = 0, along = 0
                for _ in 0..<known {
                    guard let more = bytes.number(), let far = bytes.signed() else { return nil }
                    number += more
                    along += far
                    houses.append((number, Double(along)))
                }
                while mouths.count < path.count - 1 { mouths.append(Point(.nan, .nan)) }
                mouths.append(mouth)
                alleys.append(Alley(path: path, line: line, houses: houses))
            }
            byKey[key, default: []].append(i)
            streets.append(Street(name: name, key: key, area: areas[area], middle: middle, side: side, odd: rows[0], even: rows[1], alleys: alleys))
        }
        (self.streets, self.byKey) = (streets, byKey)
    }

    // MARK: Looking for a house

    public struct Spot: Equatable, Sendable {
        public let coord: Coord
        /// "391/31/9 Trần Hưng Đạo"
        public let name: String
        /// "Quận 5"; empty when nobody knows.
        public let area: String
        /// The way in: "Hẻm 391 › 31 › số 9".
        public let way: String
        /// How many alleys of the way are known, and how many there are.
        public let known: Int, all: Int
        /// The place is good to the house or to the last alley. Otherwise it is where the unknown one should begin.
        public var isSure: Bool { known == all }
        /// What to expect there, for the list of results.
        public var note: String {
            let parts = number.split(separator: "/")
            let way = all == 0 ? "Nhà mặt đường" : isSure ? self.way : known == 0 ? "Chưa rõ hẻm \(parts[0]), dẫn tới chỗ số \(parts[0]) ngoài đường"
                : "Chưa rõ hẻm \(parts[known]), dẫn vào hẻm \(parts[..<known].joined(separator: "/"))"
            return area.isEmpty ? way : way + " · " + area
        }
        let number: String
    }
    /// The places an address may mean, the most likely first: the same street name exists in many districts.
    public func find(_ address: HouseAddress, near rider: Coord?, most: Int = 3) -> [Spot] {
        let (keys, area) = named(address), wanted = area.isEmpty ? [] : keys.filter { Self.isIn(streets[$0].area, area) }
        let here = rider.map(Self.point)
        var found = (wanted.isEmpty ? keys : wanted).compactMap { i -> (spot: Spot, at: Point, away: Double)? in
            guard let (at, known) = place(address, in: streets[i]) else { return nil }
            let all = address.path.count - (address.isAlley ? 0 : 1), street = streets[i]
            let name = (address.isAlley ? "Hẻm " : "") + address.number + " " + street.name
            return (Spot(coord: Self.coord(at), name: name, area: street.area, way: address.way, known: min(known, all), all: all, number: address.number), at, here.map { Self.length(at - $0) } ?? 0)
        }
        if wanted.isEmpty { found.removeAll { $0.away > Self.farthest } }
        // What is known best comes first, then what is near.
        found.sort { ($0.spot.isSure ? 0 : 1, $0.away) < ($1.spot.isSure ? 0 : 1, $1.away) }
        var out: [(spot: Spot, at: Point, away: Double)] = []
        for f in found where out.count < most && !out.contains(where: { Self.length($0.at - f.at) < Self.apart }) { out.append(f) }
        return out.map(\.spot)
    }
    /// The streets of that name, and the words that belong to their area: as many words as possible are the name, "tran hung dao" of "tran hung dao quan 5".
    private func named(_ address: HouseAddress) -> (streets: [Int], area: String) {
        let words = address.street.split(separator: " ")
        for n in stride(from: words.count, to: 0, by: -1) {
            guard let found = byKey[HouseAddress.key(words[..<n].joined(separator: " "))] else { continue }
            return (found, (words[n...].joined(separator: " ") + " " + address.area).trimmingCharacters(in: .whitespaces))
        }
        // The rest of the name is still to be typed.
        guard address.street.count >= 4 else { return ([], "") }
        return (byKey.filter { $0.key.hasPrefix(address.street) }.flatMap(\.value), address.area)
    }
    /// "Quận 5" is meant by "phuong 1 quan 5", "q5" and "p 1 q 5"; "Quận Bình Thạnh" by "binh thanh".
    static func isIn(_ area: String, _ said: String) -> Bool {
        let name = HouseAddress.words(area).filter { !["quan", "huyen", "thanh", "pho", "tp"].contains($0) || area.hasPrefix("Thanh") }.joined(separator: " ")
        guard !name.isEmpty else { return false }
        let words = said.split(separator: " ").map { String($0) }
        if name.allSatisfy(\.isNumber) {
            return words.indices.contains { i in words[i] == "q" + name || (words[i] == name && i > 0 && ["q", "quan"].contains(words[i - 1])) }
        }
        return (" " + said + " ").contains(" " + name + " ")
    }
    private func place(_ address: HouseAddress, in street: Street) -> (at: Point, known: Int)? {
        let path = address.path, depth = address.isAlley ? path.count : path.count - 1
        for known in stride(from: depth, to: 0, by: -1) {
            let part = Array(path[0..<known])
            guard let alley = street.alleys.first(where: { $0.path == part }) else { continue }
            // The alley itself is meant: its mouth.
            guard known < path.count, let number = Self.number(path[known]) else { return (alley.line[0], known) }
            return (Self.along(alley.line, Self.metersIn(alley, number)), known)
        }
        guard let number = Self.number(path[0]), let at = front(number, in: street) else { return nil }
        return (at, 0)
    }
    /// How far into the alley a number stands: between its neighbours, or as far as in most alleys.
    private static func metersIn(_ alley: Alley, _ number: Int) -> Double {
        let above = alley.houses.firstIndex { $0.number >= number } ?? alley.houses.count
        if above > 0, above < alley.houses.count {
            let a = alley.houses[above - 1], b = alley.houses[above]
            if b.number - a.number <= 60 { return a.along + (b.along - a.along) * Double(number - a.number) / Double(b.number - a.number) }
        }
        let near = alley.houses.min { abs($0.number - number) < abs($1.number - number) }
        guard let near, abs(near.number - number) <= gap else { return first + each * Double(number) }
        return max(0, near.along + each * Double(number - near.number))
    }
    /// Where a number stands on the street, by its neighbours on the same side.
    private func front(_ number: Int, in street: Street) -> Point? {
        let row = number % 2 == 1 ? street.odd : street.even
        guard let above = row.firstIndex(where: { $0.number >= number }) else {
            return row.last.flatMap { number - $0.number <= Self.gap / 2 ? $0.at : nil }
        }
        if row[above].number == number { return row[above].at }
        guard above > 0 else { return row[above].number - number <= Self.gap / 2 ? row[above].at : nil }
        let a = row[above - 1], b = row[above]
        if b.number - a.number > Self.gap || Self.length(b.at - a.at) > Self.reach {
            if number - a.number <= Self.gap / 2 { return a.at }
            return b.number - number <= Self.gap / 2 ? b.at : nil
        }
        return a.at + (b.at - a.at) * (Double(number - a.number) / Double(b.number - a.number))
    }

    // MARK: On the way there

    public struct Passing: Equatable, Sendable {
        public enum Side: Sendable { case left, right }
        /// The house beside the rider, on the same side as the one they look for.
        public let number: Int
        /// The number they look for: the house, or the mouth of its alley.
        public let target: Int
        /// Where it will come; nil when nobody knows, or when the rider has to turn round first and will find it on the other side.
        public let side: Side?

        /// "Số 345 · hẻm 391 phải"; `isShort`: without the first word, for the watch.
        public func text(for address: HouseAddress, isShort: Bool = false) -> String {
            let isAlley = address.brief != nil, name = address.path[0], way = side.map { $0 == .left ? "trái" : "phải" }
            if abs(number - target) <= 2 { return (isAlley ? "Hẻm " : "Số ") + name + (way.map { " bên " + $0 } ?? "") }
            let place = (isAlley ? "hẻm " : "số ") + name
            return (isShort ? "" : "Số ") + "\(number) · " + (way.map { place + " " + $0 } ?? "tới " + place)
        }
    }
    /// The numbers beside a rider on the street of their destination. nil on any other street, and where too few houses are known.
    /// `ahead`: the rest of the way there.
    public func passing(_ rider: Coord, heading: Double, to address: HouseAddress, at destination: Coord, ahead: Track? = nil) -> Passing? {
        guard let target = Self.number(address.path[0]) else { return nil }
        let keys = named(address).streets
        let p = Self.point(rider), end = Self.point(destination)
        // The street of this name that the destination belongs to.
        guard let street = keys.map({ streets[$0] }).min(by: { away($0, end) < away($1, end) }) else { return nil }
        let row = Self.steady(target % 2 == 1 ? street.odd : street.even)
        var best: (meters: Double, number: Double, way: Point)?
        for i in row.indices.dropLast() {
            let a = row[i], b = row[i + 1], way = b.at - a.at
            guard b.number - a.number <= Self.gap, a.at != b.at, Self.length(way) <= Self.reach / 2 else { continue }
            let t = min(max(((p - a.at) * way).sum() / (way * way).sum(), 0), 1), meters = Self.length(p - a.at - way * t)
            guard meters < best?.meters ?? Self.onStreet else { continue }
            // Which way the numbers go is clearer over a longer piece of the street.
            let from = i > 0 && Self.length(a.at - row[i - 1].at) <= Self.reach / 2 ? row[i - 1].at : a.at
            let to = i + 2 < row.count && Self.length(row[i + 2].at - b.at) <= Self.reach / 2 ? row[i + 2].at : b.at
            best = (meters, Double(a.number) + Double(b.number - a.number) * t, to == from ? way : to - from)
        }
        guard let best else { return nil }
        // Numbers of one side only.
        let number = target % 2 + 2 * Int(((best.number - Double(target % 2)) / 2).rounded())
        let up = best.way.x * sin(heading * .pi / 180) + best.way.y * cos(heading * .pi / 180) > 0
        let isLeft = (street.side == 1) == ((target % 2 == 1) == up), isAhead = number == target || (target > number) == up
        let knows = street.side != 0 && isAhead && !comesBack(ahead, heading: heading, to: target, address, in: street)
        return Passing(number: number, target: target, side: knows ? isLeft ? .left : .right : nil)
    }
    /// The way goes past the house, or up to the next gap in the middle of the road, and comes back on the other side.
    private func comesBack(_ ahead: Track?, heading: Double, to target: Int, _ address: HouseAddress, in street: Street) -> Bool {
        let mouth = street.alleys.first { $0.path == [address.path[0]] }?.line.first ?? front(target, in: street)
        guard let ahead, let mouth, let spot = ahead.nearest(Self.coord(mouth)), spot.along > 20 else { return false }
        // Just before it, because the way may turn into the alley there.
        let way = Geo.bearing(ahead.position(at: spot.along - 20), ahead.position(at: spot.along - 5))
        return Geo.headingGap(way, heading) > 90
    }
    /// Numbers grow along a street: without the houses that lead back again. They are still good enough to find one of them.
    private static func steady(_ row: [Anchor]) -> [Anchor] {
        var out: [Anchor] = []
        for house in row {
            out.append(house)
            while out.count > 2, case let n = out.count, ((out[n - 2].at - out[n - 3].at) * (out[n - 1].at - out[n - 2].at)).sum() < 0 { out.remove(at: n - 2) }
        }
        return out
    }
    private func away(_ street: Street, _ p: Point) -> Double {
        (street.odd + street.even).lazy.map { Self.length($0.at - p) }.min() ?? street.alleys.lazy.map { Self.length($0.line[0] - p) }.min() ?? .infinity
    }

    // MARK: Small things

    static func number(_ part: String) -> Int? { Int(part.prefix(while: \.isNumber)) }
    private static func along(_ line: [Point], _ meters: Double) -> Point {
        var left = meters
        for (a, b) in zip(line, line.dropFirst()) {
            let long = length(b - a)
            if long >= left, long > 0 { return a + (b - a) * (left / long) }
            left -= long
        }
        return line[line.count - 1]
    }
    private static func length(_ v: Point) -> Double { (v * v).sum().squareRoot() }
    private static let lon = 106.7, lat = 10.8, north = 111_195.0, east = 111_195.0 * cos(10.8 * .pi / 180)
    private static func point(_ c: Coord) -> Point { Point((c.lon - lon) * east, (c.lat - lat) * north) }
    private static func coord(_ p: Point) -> Coord { Coord(lat + p.y / north, lon + p.x / east) }

    private struct Reader {
        let bytes: [UInt8]
        var at = 0
        mutating func take(_ n: Int) -> [UInt8]? {
            guard n >= 0, n <= bytes.count - at else { return nil }
            defer { at += n }
            return Array(bytes[at..<at + n])
        }
        mutating func number() -> Int? {
            var value = 0, shift = 0
            while at < bytes.count, shift < 35 {
                let b = Int(bytes[at])
                at += 1
                value |= (b & 127) << shift
                if b < 128 { return value }
                shift += 7
            }
            return nil
        }
        /// How many things follow: never more than there are bytes left.
        mutating func count() -> Int? { number().flatMap { $0 <= bytes.count - at ? $0 : nil } }
        mutating func text() -> String? { count().flatMap { take($0) }.map { String(decoding: $0, as: UTF8.self) } }
        mutating func part() -> String? {
            guard let n = number() else { return nil }
            if n % 2 == 0 { return String(n / 2) }
            return text().map { String(n / 2) + $0 }
        }
        mutating func point(from p: Point) -> Point? {
            guard let x = signed(), let y = signed() else { return nil }
            return p + Point(Double(x), Double(y))
        }
        mutating func signed() -> Int? { number().map { $0 % 2 == 0 ? $0 / 2 : -($0 + 1) / 2 } }
    }
}
