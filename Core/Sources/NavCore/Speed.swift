import Foundation

public struct SpeedSection: Equatable, Sendable {
    public let from: Double
    public let to: Double
    public let limit: Int
    /// true: tagged on OpenStreetMap. false: the default from Thông tư 38/2024/TT-BGTVT for this kind of road.
    public let posted: Bool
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
            "filters": ["action": "include", "attributes": [
                "edge.speed_limit", "edge.road_class", "edge.begin_shape_index", "edge.end_shape_index",
                "edge.density", "edge.lane_count", "edge.traversability",
            ]],
        ] as [String: Any])
    }

    private struct Reply: Decodable { let edges: [Edge] }
    private struct Edge: Decodable {
        let begin_shape_index: Int
        let end_shape_index: Int
        let road_class: String?
        let density: Int?
        let lane_count: Int?
        let traversability: String?
        /// Absent when untagged; Valhalla sends the text "unlimited" on some roads.
        let limit: Int?

        enum Keys: String, CodingKey {
            case begin_shape_index, end_shape_index, road_class, density, lane_count, traversability, speed_limit
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            begin_shape_index = try c.decode(Int.self, forKey: .begin_shape_index)
            end_shape_index = try c.decode(Int.self, forKey: .end_shape_index)
            road_class = try c.decodeIfPresent(String.self, forKey: .road_class)
            density = try c.decodeIfPresent(Int.self, forKey: .density)
            lane_count = try c.decodeIfPresent(Int.self, forKey: .lane_count)
            traversability = try c.decodeIfPresent(String.self, forKey: .traversability)
            limit = (try? c.decode(Double.self, forKey: .speed_limit)).map { Int($0.rounded()) }
        }
    }

    public static func sections(_ data: Data, route: Route, vehicle: Vehicle) throws -> [SpeedSection] {
        guard let edges = try? JSONDecoder().decode(Reply.self, from: data).edges else { throw RouteError.badData }
        var result: [SpeedSection] = []
        for e in edges {
            guard route.along.indices.contains(e.begin_shape_index), route.along.indices.contains(e.end_shape_index),
                  e.begin_shape_index < e.end_shape_index else { continue }
            var limit = e.limit.flatMap { (5...130).contains($0) ? $0 : nil }
            let posted = limit != nil
            if limit == nil {
                // One-way roads with two or more lanes count like divided roads in the circular.
                let divided = e.traversability != "both" && (e.lane_count ?? 1) >= 2
                limit = fallback(vehicle: vehicle, urban: (e.density ?? 0) >= 8, divided: divided,
                                 expressway: e.road_class == "motorway")
            }
            guard var value = limit else { continue }
            if vehicle == .moped { value = min(value, 40) }
            let from = route.along[e.begin_shape_index], to = route.along[e.end_shape_index]
            if let last = result.last, last.limit == value, last.posted == posted, abs(last.to - from) < 1 {
                result[result.count - 1] = SpeedSection(from: last.from, to: to, limit: value, posted: posted)
            } else {
                result.append(SpeedSection(from: from, to: to, limit: value, posted: posted))
            }
        }
        return result
    }
}

/// Decides when to warn about speeding: once per spell, and only after it lasts a few seconds.
public struct SpeedWatch {
    private var since: Date?
    private var warned = false
    public init() {}

    public mutating func update(kph: Double, limit: Int?, now: Date) -> Bool {
        // Phone GPS and speedometers disagree by a few km/h, so allow 5% + 2.
        guard let limit, kph > Double(limit) * 1.05 + 2 else {
            if limit.map({ kph <= Double($0) }) ?? true { since = nil; warned = false }
            return false
        }
        let start = since ?? now
        since = start
        guard !warned, now.timeIntervalSince(start) >= 3 else { return false }
        warned = true
        return true
    }
}
