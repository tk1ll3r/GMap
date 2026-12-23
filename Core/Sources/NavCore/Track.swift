import Foundation

/// A stretch of road: its points, and how far each of them is from the first one, in metres.
public struct Track: Equatable, Sendable {
    public let points: [Coord]
    public let along: [Double]
    public var length: Double { along.last ?? 0 }

    public init(_ points: [Coord]) {
        self.points = points
        var sum = 0.0
        along = points.indices.map { i in
            if i > 0 { sum += Geo.distance(points[i - 1], points[i]) }
            return sum
        }
    }

    public struct Spot: Equatable, Sendable {
        /// Metres from the start, metres away from the road, and the way the road goes there.
        public let along: Double, away: Double, bearing: Double
    }
    /// The nearest place on it. `course`: where the road goes another way it counts as farther off.
    public func nearest(_ c: Coord, course: Double? = nil) -> Spot? {
        var best: (spot: Spot, score: Double)?
        for i in points.indices.dropLast() {
            let (away, part) = Geo.nearest(c, from: points[i], to: points[i + 1])
            guard away < best?.score ?? .infinity else { continue }
            let bearing = Geo.bearing(points[i], points[i + 1])
            let score = away + (course.map { Geo.headingGap($0, bearing) > 60 } ?? false ? 50 : 0)
            guard score < best?.score ?? .infinity else { continue }
            best = (Spot(along: along[i] + part * (along[i + 1] - along[i]), away: away, bearing: bearing), score)
        }
        return best?.spot
    }
    public func position(at meters: Double) -> Coord {
        guard let first = points.first else { return Coord(0, 0) }
        guard meters > 0, let i = along.firstIndex(where: { $0 >= meters }), i > 0 else { return meters > 0 ? points[points.count - 1] : first }
        let a = points[i - 1], b = points[i], part = (meters - along[i - 1]) / max(along[i] - along[i - 1], 0.001)
        return Coord(a.lat + (b.lat - a.lat) * part, a.lon + (b.lon - a.lon) * part)
    }
    /// Its points from one place to another, with both ends, and at least `step` metres between them.
    public func part(from: Double, to: Double, step: Double = 0) -> [Coord] {
        var out = [position(at: from)], last = from
        for (p, at) in zip(points, along) where at > last + max(step, 0.5) && at < to - max(step, 0.5) {
            out.append(p)
            last = at
        }
        return to > from ? out + [position(at: to)] : out
    }
}

/// Finds places near a point without looking at all of them.
struct PlaceGrid: Sendable {
    private struct Cell: Hashable { let x: Int; let y: Int }
    private static let side = 0.05
    private var cells: [Cell: [Int]] = [:]
    private let coords: [Coord]

    init(_ coords: [Coord]) {
        self.coords = coords
        for (i, c) in coords.enumerated() { cells[Self.cell(c), default: []].append(i) }
    }
    private static func cell(_ c: Coord) -> Cell { Cell(x: Int((c.lon / side).rounded(.down)), y: Int((c.lat / side).rounded(.down))) }

    /// Their numbers and distances, in no order.
    func near(_ c: Coord, meters: Double) -> [(index: Int, meters: Double)] {
        let dLat = meters / Geo.metersPerDegree, dLon = dLat / max(cos(c.lat * .pi / 180), 0.1)
        let low = Self.cell(Coord(c.lat - dLat, c.lon - dLon)), high = Self.cell(Coord(c.lat + dLat, c.lon + dLon))
        var found: [(index: Int, meters: Double)] = []
        for x in low.x...high.x {
            for y in low.y...high.y {
                for i in cells[Cell(x: x, y: y)] ?? [] {
                    let d = Geo.distance(c, coords[i])
                    if d <= meters { found.append((i, d)) }
                }
            }
        }
        return found
    }
}
