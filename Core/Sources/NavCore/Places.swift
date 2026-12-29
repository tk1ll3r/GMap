import Foundation

public enum PlaceKind: String, Codable, CaseIterable, Sendable { case fuel, charging, camera }

/// What a camera looks for.
public enum CameraKind: String, Codable, CaseIterable, Sendable {
    case speed, red, ai, other
    public var title: String {
        switch self {
        case .speed: return "Camera tốc độ"
        case .red: return "Camera đèn đỏ"
        case .ai: return "Camera AI"
        case .other: return "Camera"
        }
    }
    /// For the narrow pill on the Band.
    public var short: String {
        switch self {
        case .speed, .other: return "Camera"
        case .red: return "Đèn đỏ"
        case .ai: return "Cam AI"
        }
    }
}

/// Who published where a camera is, and when.
public struct PlaceSource: Codable, Equatable, Sendable {
    public let name: String
    public let link: String
    /// 2025-11-18
    public let date: String
    public init(name: String, link: String, date: String) { self.name = name; self.link = link; self.date = date }
    /// 18/11/2025
    public var day: String { Self.day(date) }
    public static func day(_ date: String) -> String { date.split(separator: "-").reversed().joined(separator: "/") }
    /// More than two years old: the cameras may have changed since.
    public func isOld(on now: Date = Date()) -> Bool {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return false }
        let day = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(secondsFromGMT: 7 * 3600),
                                 year: parts[0], month: parts[1], day: parts[2]).date
        return day.map { now.timeIntervalSince($0) > 2 * 365 * 86400 } ?? false
    }
}

/// One row of the bundled `places.json`.
public struct Place: Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: PlaceKind
    public let coord: Coord
    public let name: String
    /// Opening hours, sockets or a camera's speed limit.
    public let detail: String
    public let heading: Double?
    public let camera: CameraKind
    /// Metres from the point that still count as passing it: more at wide junctions.
    public let reach: Double
    /// nil: from OpenStreetMap, or the rider's own.
    public let source: PlaceSource?
    public init(id: String, kind: PlaceKind, coord: Coord, name: String, detail: String = "", heading: Double? = nil,
                camera: CameraKind = .other, reach: Double = Place.usualReach, source: PlaceSource? = nil) {
        self.id = id; self.kind = kind; self.coord = coord; self.name = name; self.detail = detail; self.heading = heading
        self.camera = camera; self.reach = reach; self.source = source
    }
    public static let usualReach = 30.0
}

public struct PlaceStore: Sendable {
    public private(set) var all: [Place]
    public let date: String
    public let sources: [PlaceSource]
    /// The widest `reach` of all.
    let reach: Double
    private let grid: PlaceGrid

    private struct File: Decodable { let date: String; let sources: [PlaceSource]?; let places: [Row] }
    private struct Row: Decodable {
        let k: PlaceKind, a: Double, o: Double, n: String?, d: String?, h: Double?, t: String?, r: Double?, s: Int?
    }

    public init(_ places: [Place], date: String = "", sources: [PlaceSource] = []) {
        all = places
        self.date = date
        self.sources = sources
        reach = places.map(\.reach).max() ?? Place.usualReach
        grid = PlaceGrid(places.map(\.coord))
    }
    public init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        let sources = file.sources ?? []
        self.init(file.places.enumerated().map { i, r in
            // Files without kinds hold speed cameras only.
            Place(id: "osm\(i)", kind: r.k, coord: Coord(r.a, r.o), name: r.n ?? "", detail: r.d ?? "", heading: r.h,
                  camera: r.t.map { CameraKind(rawValue: $0) ?? .other } ?? (r.k == .camera ? .speed : .other),
                  reach: r.r ?? Place.usualReach, source: r.s.flatMap { sources.indices.contains($0) ? sources[$0] : nil })
        }, date: file.date, sources: sources)
    }

    public func near(_ c: Coord, meters: Double, kinds: Set<PlaceKind>) -> [(place: Place, meters: Double)] {
        grid.near(c, meters: meters).filter { kinds.contains(all[$0.index].kind) }.map { (all[$0.index], $0.meters) }.sorted { $0.meters < $1.meters }
    }
}

public struct CameraAlert: Equatable, Sendable {
    public let camera: Place
    public let meters: Double
    public init(camera: Place, meters: Double) { self.camera = camera; self.meters = meters }
    public var limit: Int? { Int(camera.detail) }
    /// For the voice.
    public var spoken: String {
        "Sau \(Say.distance(meters)) có " + (limit.map { "camera, tốc độ tối đa \($0)" } ?? Say.lower(camera.camera.title))
    }
}

/// Speaks once more close to a camera, to those who are still too fast there.
public struct BrakeWatch: Sendable {
    private var told: [String: Date] = [:]
    public init() {}

    /// Eight seconds before it: after the first announcement, and early enough to brake.
    static func lead(_ speed: Double) -> Double { min(max(speed * 8, 80), 200) }
    /// `limit`: the one of the street, for cameras without one of their own. `margin` as for `SpeedWatch`.
    public mutating func update(_ camera: CameraAlert?, kph: Double, limit: Int?, margin: Double = 3, now: Date) -> String? {
        guard let camera, let most = camera.limit ?? limit, kph > Double(most) + margin, camera.meters > 40, camera.meters <= Self.lead(kph / 3.6),
              told[camera.camera.id].map({ now.timeIntervalSince($0) > 300 }) ?? true else { return nil }
        told[camera.camera.id] = now
        return "Giảm tốc. Camera sau \(Say.distance(camera.meters)), tối đa \(most)"
    }
}

/// Cameras along a route, or ahead of a free ride. Each one is announced once per trip.
public struct CameraWatch: Sendable {
    private var onRoute: [(place: Place, at: Double)] = []
    private var announced: Set<String> = []
    public init() {}

    public mutating func setRoute(_ route: Route, cameras: PlaceStore) { onRoute = Self.along(route.points, route.along, cameras: cameras) }
    /// The cameras beside a line, and how far along it they are. `along`: metres of its points from the first.
    static func along(_ points: [Coord], _ along: [Double], cameras: PlaceStore) -> [(place: Place, at: Double)] {
        var best: [String: (place: Place, at: Double, off: Double)] = [:]
        for i in points.indices.dropLast() {
            let a = points[i], b = points[i + 1], length = along[i + 1] - along[i]
            guard length > 0 else { continue }
            let mid = Coord((a.lat + b.lat) / 2, (a.lon + b.lon) / 2)
            for (camera, _) in cameras.near(mid, meters: length / 2 + cameras.reach + 5, kinds: [.camera]) {
                let (off, part) = Geo.nearest(camera.coord, from: a, to: b)
                guard off <= camera.reach, faces(camera, travel: Geo.bearing(a, b)) else { continue }
                if best[camera.id].map({ off < $0.off }) ?? true { best[camera.id] = (camera, along[i] + part * length, off) }
            }
        }
        return best.values.map { ($0.place, $0.at) }.sorted { $0.at < $1.at }
    }

    /// `heading` is the direction the camera watches traffic going. Unknown means warn anyway.
    static func faces(_ camera: Place, travel: Double) -> Bool {
        camera.heading.map { Geo.headingGap($0, travel) <= 45 } ?? true
    }

    /// The nearest camera ahead and whether this is the moment to announce it.
    public mutating func ahead(along: Double, speed: Double) -> (CameraAlert, announce: Bool)? {
        guard let next = onRoute.first(where: { $0.at > along }) else { return nil }
        return decide(CameraAlert(camera: next.place, meters: next.at - along), speed: speed)
    }
    /// Without a route: cameras inside a 40° cone in the direction of travel.
    public mutating func ahead(_ fix: Fix, cameras: PlaceStore) -> (CameraAlert, announce: Bool)? {
        Self.next(fix, cameras: cameras).flatMap { decide($0, speed: fix.speed ?? 0) }
    }

    /// The next camera within a kilometre, for a Band that warns at distances of its own.
    public func next(along: Double) -> CameraAlert? {
        guard let next = onRoute.first(where: { $0.at > along }), next.at - along <= 1000 else { return nil }
        return CameraAlert(camera: next.place, meters: next.at - along)
    }
    public static func next(_ fix: Fix, cameras: PlaceStore) -> CameraAlert? {
        guard let course = fix.course, let speed = fix.speed, speed > 3 else { return nil }
        return cameras.near(fix.coord, meters: 1000, kinds: [.camera]).first {
            Geo.headingGap(Geo.bearing(fix.coord, $0.place.coord), course) <= 20 && faces($0.place, travel: course)
        }.map { CameraAlert(camera: $0.place, meters: $0.meters) }
    }

    /// Metres ahead from which a camera is shown.
    public static let sight = 500.0
    /// Metres ahead at which a camera is told. `speed`: metres per second.
    static func lead(_ speed: Double) -> Double { min(max(speed * 15, 150), 500) }
    private mutating func decide(_ alert: CameraAlert, speed: Double) -> (CameraAlert, announce: Bool)? {
        guard alert.meters <= Self.lead(speed) else { return nil }
        // Too late to be useful: show it, but do not start speaking.
        let speak = alert.meters > 40 && announced.insert(alert.camera.id).inserted
        return (alert, speak)
    }
}
