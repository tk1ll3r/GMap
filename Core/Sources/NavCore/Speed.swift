import Foundation

public struct SpeedSection: Equatable, Sendable {
    public let from: Double
    public let to: Double
    public let limit: Int
    /// true: tagged on OpenStreetMap. false: the default from Thông tư 38/2024/TT-BGTVT for this kind of road.
    public let posted: Bool
}

/// What the server knows about the roads of a route.
public struct RoadFacts: Equatable, Sendable {
    public let limits: [SpeedSection]
    /// The part of it on expressways, trunk and primary roads, 0...1.
    public let big: Double
}

public enum SpeedRules {
    /// Default limits of Thông tư 38/2024/TT-BGTVT, articles 6 to 8. nil on expressways, where signs decide.
    public static func fallback(vehicle: Vehicle, urban: Bool, divided: Bool, expressway: Bool) -> Int? {
        if expressway { return nil }
        if vehicle == .moped { return 40 }
        if urban { return divided ? 60 : 50 }
        if vehicle == .car { return divided ? 90 : 80 }
        return divided ? 70 : 60
    }

    /// Body for Valhalla `/trace_attributes`.
    public static func request(for route: Route, vehicle: Vehicle) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "encoded_polyline": route.shape, "costing": vehicle.costing, "shape_match": "walk_or_snap",
            "filters": ["action": "include", "attributes": attributes],
        ] as [String: Any])
    }
    /// The same question about a stretch of road: the last few places of a ride without a route, and where the road leads from there.
    public static func request(stretch: [Coord], vehicle: Vehicle) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "shape": stretch.map { ["lat": $0.lat, "lon": $0.lon] }, "costing": vehicle.costing, "shape_match": "map_snap",
            "filters": ["action": "include", "attributes": attributes + ["edge.names", "shape"]],
        ] as [String: Any])
    }
    private static let attributes = [
        "edge.speed_limit", "edge.road_class", "edge.begin_shape_index", "edge.end_shape_index",
        "edge.density", "edge.lane_count", "edge.traversability",
    ]

    private struct Reply: Decodable { let edges: [Edge]; let shape: String? }
    private struct Edge: Decodable {
        let names: [String]?
        let begin_shape_index: Int
        let end_shape_index: Int
        let road_class: String?
        let density: Int?
        let lane_count: Int?
        let traversability: String?
        /// Absent when untagged; Valhalla sends the text "unlimited" on some roads.
        let limit: Int?

        enum Keys: String, CodingKey {
            case names, begin_shape_index, end_shape_index, road_class, density, lane_count, traversability, speed_limit
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            names = try? c.decode([String].self, forKey: .names)
            begin_shape_index = try c.decode(Int.self, forKey: .begin_shape_index)
            end_shape_index = try c.decode(Int.self, forKey: .end_shape_index)
            road_class = try c.decodeIfPresent(String.self, forKey: .road_class)
            density = try c.decodeIfPresent(Int.self, forKey: .density)
            lane_count = try c.decodeIfPresent(Int.self, forKey: .lane_count)
            traversability = try c.decodeIfPresent(String.self, forKey: .traversability)
            limit = (try? c.decode(Double.self, forKey: .speed_limit)).map { Int($0.rounded()) }
        }

        func limit(_ vehicle: Vehicle) -> (value: Int, posted: Bool)? {
            var value = limit.flatMap { (5...130).contains($0) ? $0 : nil }
            let posted = value != nil
            if value == nil {
                // One-way roads with two or more lanes count like divided roads in the circular.
                let divided = traversability != "both" && (lane_count ?? 1) >= 2
                value = fallback(vehicle: vehicle, urban: (density ?? 0) >= 8, divided: divided, expressway: road_class == "motorway")
            }
            return value.map { (vehicle == .moped ? min($0, 40) : $0, posted) }
        }
    }

    /// From the answer to `request(stretch:)`.
    public static func stretch(_ data: Data, vehicle: Vehicle) throws -> Stretch {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), let shape = reply.shape, let points = Geo.decodePolyline6(shape),
              points.count >= 2, !reply.edges.isEmpty else { throw RouteError.badData }
        let track = Track(points)
        let names = reply.edges.compactMap { e in
            track.along.indices.contains(e.begin_shape_index) ? (track.along[e.begin_shape_index], e.names?.first.map(StreetName.clean) ?? "") : nil
        }
        return Stretch(track: track, sections: sections(reply.edges, track.along, vehicle), names: names)
    }
    public static func facts(_ data: Data, route: Route, vehicle: Vehicle) throws -> RoadFacts {
        guard let edges = try? JSONDecoder().decode(Reply.self, from: data).edges else { throw RouteError.badData }
        let big = edges.filter { ["motorway", "trunk", "primary"].contains($0.road_class) }.reduce(0.0) { sum, e in
            guard route.along.indices.contains(e.begin_shape_index), route.along.indices.contains(e.end_shape_index) else { return sum }
            return sum + max(route.along[e.end_shape_index] - route.along[e.begin_shape_index], 0)
        }
        return RoadFacts(limits: sections(edges, route.along, vehicle), big: min(big / max(route.length, 1), 1))
    }
    private static func sections(_ edges: [Edge], _ along: [Double], _ vehicle: Vehicle) -> [SpeedSection] {
        var result: [SpeedSection] = []
        for e in edges {
            guard along.indices.contains(e.begin_shape_index), along.indices.contains(e.end_shape_index), e.begin_shape_index < e.end_shape_index,
                  let (value, posted) = e.limit(vehicle) else { continue }
            let from = along[e.begin_shape_index], to = along[e.end_shape_index]
            if let last = result.last, last.limit == value, last.posted == posted, abs(last.to - from) < 1 {
                result[result.count - 1] = SpeedSection(from: last.from, to: to, limit: value, posted: posted)
            } else {
                result.append(SpeedSection(from: from, to: to, limit: value, posted: posted))
            }
        }
        return result
    }
}

/// A stretch of road as Valhalla knows it: its line, its limits and the names of its streets.
public struct Stretch: Equatable, Sendable {
    public let track: Track
    public let sections: [SpeedSection]
    private let names: [Name]
    private struct Name: Equatable, Sendable { let from: Double, name: String }
    init(track: Track, sections: [SpeedSection], names: [(Double, String)]) {
        self.track = track
        self.sections = sections
        self.names = names.map(Name.init)
    }
    public func limit(at along: Double) -> SpeedSection? { sections.last { $0.from <= along && along <= $0.to } }
    public func name(at along: Double) -> String? { names.last { $0.from <= along }?.name.nonEmpty }
    /// Where a posted limit begins that differs from the one before.
    public var posts: [(limit: Int, at: Double)] {
        zip(sections, sections.dropFirst()).compactMap { $1.posted && $1.limit != $0.limit ? ($1.limit, $1.from) : nil }
    }
}
private extension String { var nonEmpty: String? { isEmpty ? nil : self } }

/// Decides when to warn about speeding: after 3 seconds over the limit, then once a minute while it lasts.
public struct SpeedWatch {
    private var since: Date?
    private var warned: Date?
    public init() {}

    /// `margin`: phone GPS and speedometers disagree by a few km/h.
    public mutating func update(kph: Double, limit: Int?, margin: Double = 3, now: Date) -> Bool {
        guard let limit, kph > Double(limit) + margin else {
            if limit.map({ kph <= Double($0) }) ?? true { since = nil; warned = nil }
            return false
        }
        let start = since ?? now
        since = start
        guard now.timeIntervalSince(start) >= 3, warned.map({ now.timeIntervalSince($0) >= 60 }) ?? true else { return false }
        warned = now
        return true
    }
}

/// Tells once about each lower limit that is posted ahead, in time to slow down.
public struct LimitAhead {
    private var told = -1.0
    public init() {}

    public mutating func update(along: Double, speed: Double, sections: [SpeedSection]) -> SpeedSection? {
        guard let now = sections.first(where: { $0.from <= along && along < $0.to }),
              let next = sections.first(where: { $0.from > along }), next.posted, next.limit < now.limit,
              next.from - along <= Self.lead(speed), next.from != told else { return nil }
        told = next.from
        return next
    }
    /// Metres ahead at which a lower limit is told. `speed`: metres per second.
    static func lead(_ speed: Double) -> Double { min(max(speed * 10, 100), 300) }
}
