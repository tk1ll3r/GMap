import Foundation

public enum Vehicle: String, Codable, CaseIterable, Sendable {
    case motorbike, car, moped

    public var title: String {
        switch self {
        case .motorbike: return "Xe máy"
        case .car: return "Ô tô"
        case .moped: return "Xe gắn máy, xe máy điện"
        }
    }
    /// Valhalla's name for it. `motor_scooter` is for engines up to 50 cc: many main roads are closed to those (`moped=no`)
    /// and open to motorbikes, so a motorbike that asks as a scooter is sent a long way round.
    public var costing: String {
        switch self {
        case .motorbike: return "motorcycle"
        case .car: return "auto"
        case .moped: return "motor_scooter"
        }
    }
}

public struct RouteOptions: Equatable, Sendable {
    public var avoidTolls = false
    public var avoidHighways = false
    public var avoidFerries = false
    /// Prefer smaller roads to big, fast ones.
    public var calm = false
    public init() {}
}

public enum Turn: String, Codable, Sendable {
    case depart, straight, slightLeft, left, sharpLeft, slightRight, right, sharpRight
    case uTurnLeft, uTurnRight, keepLeft, keepRight, merge, roundabout, ferry, stop, arrive

    /// Valhalla maneuver `type` numbers.
    init(valhalla type: Int) {
        switch type {
        case 1...3: self = .depart
        case 4...6: self = .arrive
        case 9, 18, 20: self = .slightRight
        case 10: self = .right
        case 11: self = .sharpRight
        case 12: self = .uTurnRight
        case 13: self = .uTurnLeft
        case 14: self = .sharpLeft
        case 15: self = .left
        case 16, 19, 21: self = .slightLeft
        case 23: self = .keepRight
        case 24: self = .keepLeft
        case 25, 37, 38: self = .merge
        case 26, 27: self = .roundabout
        case 28, 29: self = .ferry
        default: self = .straight
        }
    }

    public var isLeft: Bool { [.slightLeft, .left, .sharpLeft, .uTurnLeft, .keepLeft].contains(self) }

    public var label: String {
        switch self {
        case .depart: return "Bắt đầu đi"
        case .straight: return "Đi thẳng"
        case .slightLeft: return "Chếch trái"
        case .left: return "Rẽ trái"
        case .sharpLeft: return "Rẽ gắt trái"
        case .slightRight: return "Chếch phải"
        case .right: return "Rẽ phải"
        case .sharpRight: return "Rẽ gắt phải"
        case .uTurnLeft, .uTurnRight: return "Quay đầu"
        case .keepLeft: return "Đi về bên trái"
        case .keepRight: return "Đi về bên phải"
        case .merge: return "Nhập làn"
        case .roundabout: return "Vào vòng xuyến"
        case .ferry: return "Đi phà"
        case .stop: return "Đến điểm dừng"
        case .arrive: return "Đến nơi"
        }
    }
}

public struct Maneuver: Equatable, Sendable {
    public let turn: Turn
    public let street: String
    public let exit: Int?
    /// Metres from the start of the route.
    public let at: Double
    public let pointIndex: Int
    /// 1 for the first stop on the way; nil for ordinary turns.
    public var stop: Int?
    /// It leads along an expressway.
    var isHighway = false
    var seconds: Double

    public var text: String {
        if let stop { return "\(turn.label) \(stop)" }
        var t = turn.label
        if turn == .roundabout, let exit { t += ", ra lối thứ \(exit)" }
        if !street.isEmpty, turn != .arrive { t += (turn == .depart || turn == .straight ? " trên " : " vào ") + street }
        return t
    }
}

public enum RouteError: Error, Equatable {
    case server(String), badData
}

public struct Route: Equatable, Sendable {
    public let points: [Coord]
    /// Metres from the start at each point.
    public let along: [Double]
    public let maneuvers: [Maneuver]
    public let seconds: Double
    public let hasToll: Bool
    public let hasHighway: Bool
    public let hasFerry: Bool
    /// The encoded shape, sent back to ask for speed limits.
    public let shape: String
    /// Metres from the start at each stop on the way, without the destination.
    public let stops: [Double]
    public var length: Double { along.last ?? 0 }

    private struct Reply: Decodable {
        struct Alternate: Decodable { let trip: Answer }
        let trip: Answer?
        let alternates: [Alternate]?
        let error: String?
    }
    private struct Answer: Decodable {
        struct Summary: Decodable {
            let time: Double
            let has_toll: Bool?, has_highway: Bool?, has_ferry: Bool?
        }
        struct Leg: Decodable { let shape: String; let maneuvers: [Step] }
        struct Step: Decodable {
            let type: Int
            let begin_shape_index: Int
            let street_names: [String]?
            let roundabout_exit_count: Int?
            let time: Double?
            let highway: Bool?
        }
        let summary: Summary
        let legs: [Leg]
    }

    /// The best route first, then alternatives.
    public static func parse(_ data: Data) throws -> [Route] {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw RouteError.badData }
        guard let trip = reply.trip else { throw RouteError.server(reply.error ?? "") }
        let best = try Route(trip)
        // A broken alternative must not cost the rider the good route.
        return [best] + (reply.alternates ?? []).compactMap { try? Route($0.trip) }
    }

    private init(_ trip: Answer) throws {
        var points: [Coord] = []
        var steps: [(step: Answer.Step, index: Int, stop: Int?)] = []
        for (n, leg) in trip.legs.enumerated() {
            guard let part = Geo.decodePolyline6(leg.shape), part.count >= 2, !leg.maneuvers.isEmpty else { throw RouteError.badData }
            // Legs share the point where they meet.
            let joined = points.last == part[0]
            let offset = joined ? points.count - 1 : points.count
            points += joined ? Array(part.dropFirst()) : part
            for (i, step) in leg.maneuvers.enumerated() {
                guard part.indices.contains(step.begin_shape_index) else { throw RouteError.badData }
                // Setting off again after a stop is not a turn; its time goes to the stop.
                if n > 0, i == 0 { continue }
                let atStop = n < trip.legs.count - 1 && i == leg.maneuvers.count - 1
                steps.append((step, offset + step.begin_shape_index, atStop ? n + 1 : nil))
            }
        }
        guard points.count >= 2, zip(steps, steps.dropFirst()).allSatisfy({ $0.index <= $1.index }) else { throw RouteError.badData }
        var along = [0.0]
        along.reserveCapacity(points.count)
        for i in 1..<points.count { along.append(along[i - 1] + Geo.distance(points[i - 1], points[i])) }
        self.points = points
        self.along = along
        maneuvers = steps.map { step, index, stop in
            let restart = stop.flatMap { trip.legs[$0].maneuvers[0].time } ?? 0
            return Maneuver(turn: stop == nil ? Turn(valhalla: step.type) : .stop, street: step.street_names?.first.map(StreetName.clean) ?? "",
                            exit: step.roundabout_exit_count, at: along[index], pointIndex: index, stop: stop,
                            isHighway: step.highway ?? false, seconds: (step.time ?? 0) + restart)
        }
        stops = maneuvers.filter { $0.stop != nil }.map(\.at)
        seconds = trip.summary.time
        hasToll = trip.summary.has_toll ?? false
        hasHighway = trip.summary.has_highway ?? false
        hasFerry = trip.summary.has_ferry ?? false
        shape = trip.legs.count == 1 ? trip.legs[0].shape : Geo.encodePolyline6(points)
    }

    /// Body for Valhalla `/route`. `places`: start, stops in order, destination. `closed`: the roads there are left out.
    /// `offExpressways`: asks for a motorbike as for a scooter, which is kept off every expressway, though also off some open roads.
    public static func request(_ places: [Coord], heading: Double?, vehicle: Vehicle, options: RouteOptions,
                               alternates: Int, closed: [Coord] = [], offExpressways: Bool = false) throws -> Data {
        guard places.count >= 2 else { throw RouteError.badData }
        var locations: [[String: Any]] = places.map { ["lat": $0.lat, "lon": $0.lon] }
        if let heading {
            locations[0]["heading"] = Int(Geo.normalize(heading))
            locations[0]["heading_tolerance"] = 60
        }
        let costing = offExpressways && vehicle == .motorbike ? Vehicle.moped.costing : vehicle.costing
        var body: [String: Any] = [
            "locations": locations, "costing": costing, "costing_options": [costing: weights(vehicle, options)],
            // Valhalla only offers alternatives between two points.
            "alternates": places.count == 2 ? alternates : 0, "units": "kilometers", "language": "vi-VN",
        ]
        if !closed.isEmpty { body["exclude_locations"] = closed.map { ["lat": $0.lat, "lon": $0.lon] } }
        return try JSONSerialization.data(withJSONObject: body)
    }
    /// What makes a road dear or cheap. The numbers for two wheels were chosen on 315 trips in five cities, 47 of them compared with
    /// Google Maps (December 2026): on average as long as Google's shortest, where the scooter's usual ones were up to half as long again.
    private static func weights(_ vehicle: Vehicle, _ options: RouteOptions) -> [String: Any] {
        guard vehicle != .car else {
            var car: [String: Any] = [:]
            if options.avoidTolls { car["use_tolls"] = 0 }
            if options.avoidFerries { car["use_ferry"] = 0 }
            if options.avoidHighways { car["use_highways"] = 0 } else if options.calm { car["use_highways"] = 0.2 }
            return car
        }
        // In towns two wheels are hardly quicker on big roads: a kilometre counts for more than a minute. A ferry comes first only
        // where the road is far longer, as from Cát Lái to Nhơn Trạch; elsewhere it is one of the other choices.
        var bike: [String: Any] = ["use_distance": 0.6, "ferry_cost": 600, "use_ferry": options.avoidFerries ? 0 : 0.42]
        if vehicle == .motorbike {
            // Motorbikes pay no toll in Vietnam and may not ride faster than 70 km/h anywhere.
            bike.merge(["top_speed": 70, "speed_penalty_factor": 0.2, "use_highways": options.calm ? 0.2 : 0.4, "use_trails": 0.4,
                        "toll_booth_cost": 0, "toll_booth_penalty": 0]) { $1 }
        } else {
            bike.merge(["top_speed": 40, "speed_penalty_factor": 0.01]) { $1 }
            if options.calm { bike["use_primary"] = 0.1 }
        }
        return bike
    }

    /// What is still to be ridden.
    public func rest(from meters: Double) -> Track {
        let (here, i) = position(at: meters)
        return Track([here] + points[(i + 1)...])
    }
    /// Point and segment index at `meters` along the route.
    public func position(at meters: Double) -> (Coord, Int) {
        let m = min(max(meters, 0), length)
        var low = 0, high = along.count - 1
        while low < high - 1 {
            let mid = (low + high) / 2
            if along[mid] <= m { low = mid } else { high = mid }
        }
        let span = along[low + 1] - along[low]
        let t = span > 0 ? (m - along[low]) / span : 0
        let a = points[low], b = points[low + 1]
        return (Coord(a.lat + (b.lat - a.lat) * t, a.lon + (b.lon - a.lon) * t), low)
    }

    public func secondsLeft(from meters: Double) -> Double {
        guard let i = maneuvers.lastIndex(where: { $0.at <= meters }) else { return seconds }
        let total = maneuvers.reduce(0) { $0 + $1.seconds }
        guard total > 0 else { return seconds * (1 - meters / max(length, 1)) }
        let end = i + 1 < maneuvers.count ? maneuvers[i + 1].at : length
        let part = end > maneuvers[i].at ? (end - meters) / (end - maneuvers[i].at) : 0
        let rest = maneuvers[(i + 1)...].reduce(0) { $0 + $1.seconds }
        return max(0, (maneuvers[i].seconds * part + rest) * seconds / total)
    }
}
