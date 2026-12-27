import Foundation

/// A traffic sign worth telling a rider about. Speed limits come with the road itself, not from here.
public struct RoadSign: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case noLeft, noRight, noStraight, noUTurn, onlyLeft, onlyRight, onlyStraight, rail, bump
        /// Forbids or orders a turn; the others warn.
        public var isTurn: Bool { self != .rail && self != .bump }
        public var title: String {
            switch self {
            case .noLeft: return "Cấm rẽ trái"
            case .noRight: return "Cấm rẽ phải"
            case .noStraight: return "Cấm đi thẳng"
            case .noUTurn: return "Cấm quay đầu"
            case .onlyLeft: return "Chỉ được rẽ trái"
            case .onlyRight: return "Chỉ được rẽ phải"
            case .onlyStraight: return "Chỉ được đi thẳng"
            case .rail: return "Đường sắt cắt ngang"
            case .bump: return "Gờ giảm tốc"
            }
        }
    }
    /// When a sign counts, for those that say so.
    public struct Hours: Equatable, Sendable {
        /// Bit 0 is Monday.
        public let days: Int
        /// Minutes after midnight; past the end of the day when `to` is before `from`.
        public let from: Int, to: Int
        public init(days: Int, from: Int, to: Int) { self.days = days; self.from = from; self.to = to }
        /// `day`: 0 for Monday.
        func counts(day: Int, minute: Int) -> Bool {
            func on(_ day: Int) -> Bool { days >> ((day + 7) % 7) & 1 == 1 }
            return from <= to ? on(day) && from <= minute && minute < to : on(day) && minute >= from || on(day - 1) && minute < to
        }
    }
    public let kind: Kind
    public let coord: Coord
    /// The way of the traffic it is meant for; nil when it counts for both ways.
    public let heading: Double?
    public let vehicles: Set<Vehicle>
    /// Empty: always.
    public let hours: [Hours]
    public init(_ kind: Kind, _ coord: Coord, heading: Double? = nil, vehicles: Set<Vehicle> = Set(Vehicle.allCases), hours: [Hours] = []) {
        self.kind = kind; self.coord = coord; self.heading = heading; self.vehicles = vehicles; self.hours = hours
    }
    /// The clock of Vietnam, wherever the phone thinks it is.
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 7 * 3600)!
        return c
    }()
    public func counts(for vehicle: Vehicle, at now: Date) -> Bool {
        guard vehicles.contains(vehicle) else { return false }
        guard !hours.isEmpty else { return true }
        let t = Self.calendar.dateComponents([.weekday, .hour, .minute], from: now)
        let day = ((t.weekday ?? 2) + 5) % 7, minute = (t.hour ?? 0) * 60 + (t.minute ?? 0)
        return hours.contains { $0.counts(day: day, minute: minute) }
    }
}

/// The signs of `signs.json`, which scripts/data/update_signs.py makes from OpenStreetMap.
public struct RoadSignStore: Sendable {
    public let all: [RoadSign]
    public let date: String
    private let grid: PlaceGrid

    public init(_ signs: [RoadSign], date: String = "") {
        all = signs
        self.date = date
        grid = PlaceGrid(signs.map(\.coord))
    }
    private struct File: Decodable { let date: String; let signs: [String: [Row]] }
    /// [lat, lon], then the heading or null, the vehicles as bits, and [days, from, to] for each span of time.
    private struct Row: Decodable {
        let coord: Coord, heading: Double?, who: Int, hours: [[Int]]
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            coord = Coord(try c.decode(Double.self), try c.decode(Double.self))
            heading = c.isAtEnd ? nil : try c.decodeIfPresent(Double.self)
            who = c.isAtEnd ? 7 : try c.decode(Int.self)
            var hours: [[Int]] = []
            while !c.isAtEnd { hours.append(try c.decode([Int].self)) }
            self.hours = hours
        }
    }
    private static let bits: [(Int, Vehicle)] = [(1, .motorbike), (2, .car), (4, .moped)]
    public init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        self.init(RoadSign.Kind.allCases.flatMap { kind in
            (file.signs[kind.rawValue] ?? []).map { row in
                RoadSign(kind, row.coord, heading: row.heading, vehicles: Set(Self.bits.filter { row.who & $0.0 != 0 }.map(\.1)),
                         hours: row.hours.compactMap { $0.count == 3 ? .init(days: $0[0], from: $0[1], to: $0[2]) : nil })
            }
        }, date: file.date)
    }
    func near(_ c: Coord, meters: Double) -> [Int] { grid.near(c, meters: meters).map(\.index) }
}
