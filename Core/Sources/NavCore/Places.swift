import Foundation

public enum PlaceKind: String, Codable, CaseIterable, Sendable { case fuel, charging, camera }

/// One row of the bundled `places.json`: [kind, lat, lon, name, extra, heading?]
public struct Place: Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: PlaceKind
    public let coord: Coord
    public let name: String
    /// Opening hours, sockets or a camera's speed limit.
    public let detail: String
    public let heading: Double?
    public init(id: String, kind: PlaceKind, coord: Coord, name: String, detail: String = "", heading: Double? = nil) {
        self.id = id; self.kind = kind; self.coord = coord; self.name = name; self.detail = detail; self.heading = heading
    }
}

public struct PlaceStore: Sendable {
    public private(set) var all: [Place]
    public let date: String
    private var grid: [Cell: [Int]] = [:]
    private struct Cell: Hashable { let x: Int; let y: Int }
    private static let cell = 0.05

    private struct File: Decodable { let date: String; let places: [Row] }
    private struct Row: Decodable {
        let k: PlaceKind, a: Double, o: Double, n: String?, d: String?, h: Double?
    }

    public init(_ places: [Place], date: String = "") {
        all = places
        self.date = date
        for (i, p) in places.enumerated() { grid[Self.cell(p.coord), default: []].append(i) }
    }
    public init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        self.init(file.places.enumerated().map { i, r in
            Place(id: "osm\(i)", kind: r.k, coord: Coord(r.a, r.o), name: r.n ?? "", detail: r.d ?? "", heading: r.h)
        }, date: file.date)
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
            for (camera, _) in cameras.near(mid, meters: length / 2 + 35, kinds: [.camera]) {
                let p = Geo.offset(a, camera.coord), d = Geo.offset(a, b)
                let square = d.x * d.x + d.y * d.y
                guard square > 0 else { continue }
                let t = min(max((p.x * d.x + p.y * d.y) / square, 0), 1)
                let ex = p.x - t * d.x, ey = p.y - t * d.y
                let off = (ex * ex + ey * ey).squareRoot()
                guard off <= 30, Self.faces(camera, travel: Geo.bearing(a, b)) else { continue }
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
