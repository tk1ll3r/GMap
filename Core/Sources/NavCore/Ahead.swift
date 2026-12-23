import Foundation

/// What a rider without a route can be told about.
public enum RoadTopic: String, Codable, CaseIterable, Sendable { case limit, camera, turn, hazard }

/// Something on the road ahead that the rider should know of.
public struct Ahead: Equatable, Sendable {
    public enum What: Equatable, Sendable {
        case camera(Place)
        /// A limit that is posted there, other than the one before it.
        case limit(Int)
        case sign(RoadSign.Kind)

        public var topic: RoadTopic {
            switch self {
            case .camera: return .camera
            case .limit: return .limit
            case .sign(let kind): return kind.isTurn ? .turn : .hazard
            }
        }
        public var title: String {
            switch self {
            case .camera(let place): return place.camera.title
            case .limit(let limit): return "Giới hạn \(limit)"
            case .sign(let kind): return kind.title
            }
        }
        /// Said after "Sau 150 mét".
        var spoken: String {
            switch self {
            case .camera(let place): return " có " + (Int(place.detail).map { "camera, tốc độ tối đa \($0)" } ?? Say.lower(place.camera.title))
            case .limit(let limit): return ", giới hạn \(limit)"
            case .sign(let kind): return (kind.isTurn ? " " : " có ") + Say.lower(kind.title)
            }
        }
        /// How far ahead it is said: time enough to do something about it. `speed`: metres per second.
        func lead(_ speed: Double) -> Double {
            func seconds(_ s: Double, _ least: Double, _ most: Double) -> Double { min(max(speed * s, least), most) }
            switch self {
            case .camera: return CameraWatch.lead(speed)
            case .limit: return LimitAhead.lead(speed)
            case .sign(.rail): return seconds(12, 120, 300)
            case .sign(.bump): return seconds(8, 70, 200)
            case .sign: return seconds(10, 100, 250)
            }
        }
    }
    public let what: What
    public let meters: Double
    /// The same thing keeps its name while the rider comes nearer.
    public let id: String
    public init(_ what: What, meters: Double, id: String = "") { self.what = what; self.meters = meters; self.id = id }
    public var spoken: String { "Sau \(Say.distance(meters))" + what.spoken }
}

/// What lies on the stretch of road ahead, and what to say about it: everything once, and not again for a while.
public struct RoadWatch: Sendable {
    private struct Thing { let id: String; let what: Ahead.What; let at: Double }
    /// Signs stand on the road itself; the lines of the map are a metre or two beside it.
    private static let reach = 9.0
    /// Seconds until the same thing may be said again, on the way back or on another round. Limits often change to and fro.
    private static let quiet = 600.0, quietLimits = 60.0
    /// Bumps come in rows: one word is enough for all of them.
    private static let quietBumps = 25.0
    /// Seconds a limit has to hold before it is said: a street that is only crossed has its own.
    private static let settled = 3.0
    private var fixed: [Thing] = [], limits: [Thing] = []
    private var told: [String: Date] = [:]
    private var bumped = Date.distantPast
    /// The posted limit that the rider knows to hold, the one told ahead of time, and one that has just begun.
    private var holds: Int?, coming: Int?, new: (limit: Int, since: Date)?
    public init() {}

    /// The road ahead is another one now, or reaches further.
    public mutating func follow(_ track: Track, cameras: PlaceStore, signs: RoadSignStore, vehicle: Vehicle, now: Date) {
        fixed = CameraWatch.along(track.points, track.along, cameras: cameras).map { Thing(id: $0.place.id, what: .camera($0.place), at: $0.at) }
        var seen: Set<Int> = []
        for i in track.points.indices.dropLast() {
            let a = track.points[i], b = track.points[i + 1], long = track.along[i + 1] - track.along[i], way = Geo.bearing(a, b)
            for n in signs.near(Coord((a.lat + b.lat) / 2, (a.lon + b.lon) / 2), meters: long / 2 + Self.reach) where !seen.contains(n) {
                let sign = signs.all[n], (away, part) = Geo.nearest(sign.coord, from: a, to: b)
                guard away <= Self.reach, sign.heading.map({ Geo.headingGap($0, way) <= 50 }) ?? true, sign.counts(for: vehicle, at: now) else { continue }
                seen.insert(n)
                fixed.append(Thing(id: "\(sign.kind.rawValue)\(n)", what: .sign(sign.kind), at: track.along[i] + part * long))
            }
        }
        fixed = Self.thin(fixed.sorted { $0.at < $1.at })
    }
    /// Two cameras on one junction, both rails of a railway and rows of bumps are one thing to a rider.
    private static func thin(_ all: [Thing]) -> [Thing] {
        var out: [Thing] = []
        for thing in all {
            let near = thing.what == .sign(.bump) ? 150.0 : 40
            guard let i = out.lastIndex(where: { Self.same($0.what, thing.what) }), thing.at - out[i].at <= near else { out.append(thing); continue }
            // The camera of which more is known.
            if case .camera(let old) = out[i].what, case .camera(let new) = thing.what, old.detail.isEmpty, !new.detail.isEmpty || old.camera == .other {
                out[i] = Thing(id: out[i].id, what: thing.what, at: out[i].at)
            }
        }
        return out
    }
    private static func same(_ a: Ahead.What, _ b: Ahead.What) -> Bool {
        if case .camera = a, case .camera = b { return true }
        return a == b
    }
    /// Where posted limits begin on that road, by metres from its start.
    public mutating func limits(_ all: [(limit: Int, at: Double)]) {
        limits = all.map { Thing(id: "limit\($0.limit)", what: .limit($0.limit), at: $0.at) }
    }

    /// The next things, nearest first. `along`: where the rider is on that road.
    public func ahead(_ along: Double, within: Double = 1000, topics: Set<RoadTopic>) -> [Ahead] {
        (fixed + limits).filter { $0.at > along + 3 && $0.at - along <= within && topics.contains($0.what.topic) }.sorted { $0.at < $1.at }
            .map { Ahead($0.what, meters: $0.at - along, id: $0.id) }
    }
    /// What has to be said now; nil most of the time. `speed`: metres per second.
    public mutating func say(_ along: Double, speed: Double, limit: Int?, topics: Set<RoadTopic>, now: Date) -> String? {
        guard speed >= 1.5 else { return nil }
        let due = (fixed + limits).filter { thing in
            let meters = thing.at - along, seconds = told[thing.id].map { now.timeIntervalSince($0) } ?? .infinity
            guard meters > 0, meters <= thing.what.lead(speed), topics.contains(thing.what.topic) else { return false }
            // Higher limits are told where they begin.
            if case .limit(let next) = thing.what { return seconds > Self.quietLimits && next < limit ?? .max }
            return seconds > Self.quiet
        }.sorted { $0.at < $1.at }
        guard let first = due.first else { return nil }
        var words = ""
        for thing in due where thing.at - first.at <= 30 {
            told[thing.id] = now
            if thing.what == .sign(.bump) {
                defer { bumped = now }
                if now.timeIntervalSince(bumped) < Self.quietBumps { continue }
            }
            // Too late to be of use: it is on the screen, but speaking would only begin when it is behind.
            guard thing.at - along > max(speed * 2.5, 20) else { continue }
            if case .limit(let limit) = thing.what { coming = limit }
            words += words.isEmpty ? Ahead(thing.what, meters: thing.at - along).spoken : "," + thing.what.spoken.replacingOccurrences(of: ",", with: "")
        }
        return words.isEmpty ? nil : words
    }
    /// To be asked with the limit of every place. Tells a posted one that has not been told ahead of time.
    public mutating func enters(_ section: SpeedSection?, now: Date) -> String? {
        guard let section, section.posted, section.limit != holds else { new = nil; return nil }
        guard let since = new, since.limit == section.limit else { new = (section.limit, now); return nil }
        guard now.timeIntervalSince(since.since) >= Self.settled else { return nil }
        let isTold = coming == section.limit
        (holds, coming, new) = (section.limit, nil, nil)
        return isTold ? nil : "Giới hạn \(section.limit)"
    }
}
