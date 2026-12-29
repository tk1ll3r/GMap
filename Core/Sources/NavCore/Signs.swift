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
        /// "06:00–22:00", "22:00–05:00 hôm sau".
        var span: String {
            func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }
            return from == 0 && to == 1440 ? "cả ngày" : "\(clock(from))–\(clock(to))" + (to < from ? " hôm sau" : "")
        }
        private static let names = ["thứ Hai", "thứ Ba", "thứ Tư", "thứ Năm", "thứ Sáu", "thứ Bảy", "Chủ nhật"]
        /// "Mỗi ngày", "Thứ Hai đến thứ Sáu", "Thứ Bảy và Chủ nhật".
        static func name(_ days: Int) -> String {
            var runs: [ClosedRange<Int>] = []
            for day in names.indices where days >> day & 1 == 1 {
                if let last = runs.last, last.upperBound == day - 1 { runs[runs.count - 1] = last.lowerBound...day } else { runs.append(day...day) }
            }
            guard runs != [0...6] else { return "Mỗi ngày" }
            let words = Say.list(runs.flatMap { $0.count > 2 ? ["\(names[$0.lowerBound]) đến \(names[$0.upperBound])"] : $0.map { names[$0] } })
            return words.prefix(1).uppercased() + words.dropFirst()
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
    /// Who has to obey it: "Mọi loại xe", "Ô tô", "Xe máy, ô tô".
    public var who: String {
        guard vehicles.count < Vehicle.allCases.count else { return "Mọi loại xe" }
        let names = Vehicle.allCases.filter(vehicles.contains).map { Say.lower($0.title) }.joined(separator: ", ")
        return names.prefix(1).uppercased() + names.dropFirst()
    }
    /// When it counts, a line for each set of days: "Mỗi ngày 06:00–09:00 và 16:00–19:00". Empty: always.
    public var when: [String] {
        var days: [Int] = []
        for h in hours where !days.contains(h.days) { days.append(h.days) }
        return days.map { day in "\(Hours.name(day)) " + Say.list(hours.filter { $0.days == day }.map(\.span)) }
    }
}

/// Signs that stand together and are drawn as one picture: those for one road into one junction, or a single one by the road.
public struct SignPost: Equatable, Identifiable, Sendable {
    /// Its number among those of the same question.
    public let id: Int
    public let signs: [RoadSign]
    /// Where a map shows them. Turn bans lie on the junction itself, those of all its roads on one spot: so each goes back along its road, to the
    /// right-hand side, as it stands in the street.
    public let coord: Coord
    private static let before = 16.0, beside = 6.0

    init(id: Int, signs: [RoadSign]) {
        self.id = id
        self.signs = signs
        guard let heading = signs[0].heading, signs[0].kind.isTurn else { coord = signs[0].coord; return }
        coord = Geo.move(Geo.move(signs[0].coord, bearing: heading + 180, meters: Self.before), bearing: heading + 90, meters: Self.beside)
    }
    /// Every kind once.
    public var kinds: [RoadSign.Kind] { RoadSign.Kind.allCases.filter { kind in signs.contains { $0.kind == kind } } }
    /// None of them counts at all times.
    public var isTimed: Bool { signs.allSatisfy { !$0.hours.isEmpty } }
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

    /// What a map shows to somebody in this vehicle. Signs with hours are there at all hours, as in the street.
    public func posts(for vehicle: Vehicle) -> [SignPost] {
        struct Spot: Hashable { let coord: Coord, heading: Double? }
        var groups: [[RoadSign]] = [], known: [Spot: Int] = [:]
        for sign in all where sign.vehicles.contains(vehicle) {
            let spot = Spot(coord: sign.coord, heading: sign.heading)
            if sign.kind.isTurn, let i = known[spot] { groups[i].append(sign); continue }
            if sign.kind.isTurn { known[spot] = groups.count }
            groups.append([sign])
        }
        return groups.enumerated().map { SignPost(id: $0.offset, signs: $0.element) }
    }
}
