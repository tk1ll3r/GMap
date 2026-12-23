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
    private var grid: [Cell: [Int]] = [:]
    private struct Cell: Hashable { let x: Int; let y: Int }
    private static let cell = 0.05

    private struct File: Decodable { let date: String; let sources: [PlaceSource]?; let places: [Row] }
    private struct Row: Decodable {
        let k: PlaceKind, a: Double, o: Double, n: String?, d: String?, h: Double?, t: String?, r: Double?, s: Int?
    }

    public init(_ places: [Place], date: String = "", sources: [PlaceSource] = []) {
        all = places
        self.date = date
        self.sources = sources
        reach = places.map(\.reach).max() ?? Place.usualReach
        for (i, p) in places.enumerated() { grid[Self.cell(p.coord), default: []].append(i) }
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

    private static func cell(_ c: Coord) -> Cell {
        Cell(x: Int((c.lon / cell).rounded(.down)), y: Int((c.lat / cell).rounded(.down)))
    }

    public func near(_ c: Coord, meters: Double, kinds: Set<PlaceKind>) -> [(place: Place, meters: Double)] {
        let dLat = meters / Geo.metersPerDegree
        let dLon = dLat / max(cos(c.lat * .pi / 180), 0.1)
        let low = Self.cell(Coord(c.lat - dLat, c.lon - dLon)), high = Self.cell(Coord(c.lat + dLat, c.lon + dLon))
        var found: [(place: Place, meters: Double)] = []
        for x in low.x...high.x {
            for y in low.y...high.y {
                for i in grid[Cell(x: x, y: y)] ?? [] where kinds.contains(all[i].kind) {
                    let d = Geo.distance(c, all[i].coord)
                    if d <= meters { found.append((all[i], d)) }
                }
            }
        }
        return found.sorted { $0.meters < $1.meters }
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

/// Cameras along a route, or ahead of a free ride. Each one is announced once per trip.
public struct CameraWatch {
    private var onRoute: [(place: Place, at: Double)] = []
    private var announced: Set<String> = []
    public init() {}

    public mutating func setRoute(_ route: Route, cameras: PlaceStore) {
        var best: [String: (place: Place, at: Double, off: Double)] = [:]
        for i in 0..<(route.points.count - 1) {
            let a = route.points[i], b = route.points[i + 1]
            let length = route.along[i + 1] - route.along[i]
            let mid = Coord((a.lat + b.lat) / 2, (a.lon + b.lon) / 2)
            for (camera, _) in cameras.near(mid, meters: length / 2 + cameras.reach + 5, kinds: [.camera]) {
                let p = Geo.offset(a, camera.coord), d = Geo.offset(a, b)
                let square = d.x * d.x + d.y * d.y
                guard square > 0 else { continue }
                let t = min(max((p.x * d.x + p.y * d.y) / square, 0), 1)
                let ex = p.x - t * d.x, ey = p.y - t * d.y
                let off = (ex * ex + ey * ey).squareRoot()
                guard off <= camera.reach, Self.faces(camera, travel: Geo.bearing(a, b)) else { continue }
                if best[camera.id].map({ off < $0.off }) ?? true {
                    best[camera.id] = (camera, route.along[i] + t * length, off)
                }
            }
        }
        onRoute = best.values.map { ($0.place, $0.at) }.sorted { $0.at < $1.at }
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

    private mutating func decide(_ alert: CameraAlert, speed: Double) -> (CameraAlert, announce: Bool)? {
        let lead = min(max(speed * 15, 150), 500)
        guard alert.meters <= lead else { return nil }
        // Too late to be useful: show it, but do not start speaking.
        let speak = alert.meters > 40 && announced.insert(alert.camera.id).inserted
        return (alert, speak)
    }
}
