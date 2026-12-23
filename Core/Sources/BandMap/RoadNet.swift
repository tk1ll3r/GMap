import Foundation
import NavCore

/// The roads of a few squares of the map as lines, to see where the road under the wheels leads.
public struct RoadNet: Sendable {
    private struct Line {
        let kind: VectorTile.Kind, oneWay: Int
        /// Metres east and south of `origin`.
        let points: [SIMD2<Double>]
        let low: SIMD2<Double>, high: SIMD2<Double>
        func isNear(_ p: SIMD2<Double>, _ room: Double) -> Bool { all(p .>= low - room) && all(p .<= high + room) }
        func allows(forward: Bool) -> Bool { oneWay == 0 || (oneWay > 0) == forward }
    }
    /// A place on a line, and which way along it the ride goes.
    private struct Place { var line: Int, segment: Int, at: SIMD2<Double>, forward: Bool }
    private let lines: [Line]
    /// On the world square, and metres to its side there.
    private let origin: SIMD2<Double>, scale: Double

    /// Lines end a little beyond their square, so neighbours overlap.
    public init(_ tiles: [VectorTile.Place: VectorTile], around c: Coord) {
        let origin = MapFrame.flat(c), scale = 40_075_016.686 * cos(c.lat * .pi / 180)
        self.origin = origin
        self.scale = scale
        lines = tiles.flatMap { place, tile -> [Line] in
            let n = Double(1 << place.zoom), corner = SIMD2(Double(place.x), Double(place.y))
            return tile.shapes.filter { [.service, .minor, .medium, .major, .highway].contains($0.kind) }.flatMap { shape in
                shape.parts.map { part in
                    let points = part.map { ((SIMD2(Double($0.x), Double($0.y)) + corner) / n - origin) * scale }
                    var low = points[0], high = points[0]
                    for p in points { low = pointwiseMin(low, p); high = pointwiseMax(high, p) }
                    return Line(kind: shape.kind, oneWay: shape.oneWay, points: points, low: low, high: high)
                }
            }
        }
    }
    private func flat(_ c: Coord) -> SIMD2<Double> { (MapFrame.flat(c) - origin) * scale }
    private func coord(_ p: SIMD2<Double>) -> Coord { MapFrame.coord(p / scale + origin) }

    private static func length(_ v: SIMD2<Double>) -> Double { (v * v).sum().squareRoot() }
    /// Degrees clockwise from north.
    private static func way(_ v: SIMD2<Double>) -> Double { Geo.normalize(atan2(v.x, -v.y) * 180 / .pi) }
    private static func nearest(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> (at: SIMD2<Double>, away: Double) {
        let d = b - a, square = (d * d).sum()
        let at = square > 0 ? a + d * min(max(((p - a) * d).sum() / square, 0), 1) : a
        return (at, length(p - at))
    }
    /// The nearest place on a line; `heading`: only where it runs that way or against it.
    private func nearest(_ p: SIMD2<Double>, on line: Line, heading: Double? = nil) -> (segment: Int, at: SIMD2<Double>, away: Double)? {
        var best: (segment: Int, at: SIMD2<Double>, away: Double)?
        for i in line.points.indices.dropLast() {
            let a = line.points[i], b = line.points[i + 1], (at, away) = Self.nearest(p, a, b)
            guard away < best?.away ?? .infinity else { continue }
            if let heading {
                let gap = Geo.headingGap(Self.way(b - a), heading)
                guard min(gap, 180 - gap) <= 35 else { continue }
            }
            best = (i, at, away)
        }
        return best
    }

    /// The road from here on, as far as it is plain which way it goes. `trail`: the last places, the newest at the end; where two roads
    /// run side by side they tell which one it is. nil when there is no road here that goes this way.
    public func ahead(_ trail: [Coord], heading: Double, meters: Double = 1200) -> Track? {
        guard let here = trail.last.map(flat) else { return nil }
        let past = trail.suffix(6).dropLast().map(flat)
        var start: (place: Place, score: Double)?
        for (n, line) in lines.enumerated() where line.isNear(here, 30) {
            guard let spot = nearest(here, on: line, heading: heading), spot.away <= 30 else { continue }
            var score = spot.away
            for p in past { score += min(nearest(p, on: line)?.away ?? 40, 40) }
            score /= Double(past.count + 1)
            let forward = Geo.headingGap(Self.way(line.points[spot.segment + 1] - line.points[spot.segment]), heading) <= 90
            // The other side of a divided road is only a few metres away.
            if !line.allows(forward: forward) { score += 15 }
            guard score < start?.score ?? .infinity else { continue }
            start = (Place(line: n, segment: spot.segment, at: spot.at, forward: forward), score)
        }
        guard let start else { return nil }
        let path = follow(start.place, heading, meters)
        return path.count > 1 ? Track(path.map(coord)) : nil
    }

    private func follow(_ start: Place, _ heading: Double, _ meters: Double) -> [SIMD2<Double>] {
        var path = [start.at], place = start, left = meters
        for _ in 0..<200 {
            let line = lines[place.line]
            var i = place.forward ? place.segment + 1 : place.segment
            while line.points.indices.contains(i) {
                let from = path[path.count - 1], step = line.points[i] - from, long = Self.length(step)
                if long >= left { return path + [from + step * (left / long)] }
                if long > 0.05 {
                    path.append(line.points[i])
                    left -= long
                    // Round a roundabout, or back to where it came from.
                    if closes(path) { return path }
                }
                i += place.forward ? 1 : -1
            }
            guard let next = goOn(from: path[path.count - 1], Self.heading(at: path) ?? heading, on: place) else { return path }
            if Self.length(next.at - path[path.count - 1]) > 0.05 { path.append(next.at) }
            place = next
        }
        return path
    }
    private func closes(_ path: [SIMD2<Double>]) -> Bool {
        let end = path[path.count - 1]
        var long = 0.0
        for i in path.indices.dropFirst().reversed() {
            if long > 60, Self.nearest(end, path[i - 1], path[i]).away < 8 { return true }
            long += Self.length(path[i] - path[i - 1])
            if long > 400 { return false }
        }
        return false
    }
    /// Which way the last few metres go: one short piece at a junction says little. nil when there are not that many.
    private static func heading(at path: [SIMD2<Double>]) -> Double? {
        let end = path[path.count - 1]
        return path.last { length(end - $0) >= 12 }.map { way(end - $0) }
    }
    /// The road that goes on straightest where a line ends. One of the same kind is taken before a straighter one of another.
    private func goOn(from end: SIMD2<Double>, _ heading: Double, on old: Place) -> Place? {
        let kind = lines[old.line].kind, isLawful = lines[old.line].allows(forward: old.forward)
        var best: (place: Place, cost: Double)?
        for (n, line) in lines.enumerated() where n != old.line && line.isNear(end, 3) {
            guard let spot = nearest(end, on: line), spot.away <= 3 else { continue }
            // Whoever already rides against the traffic, or where the map is out of date, goes on that way.
            for forward in [true, false] where !isLawful || line.allows(forward: forward) {
                // Where it is a little further on.
                var i = forward ? spot.segment + 1 : spot.segment, to = spot.at, long = 0.0
                while line.points.indices.contains(i), long < 15 {
                    long += Self.length(line.points[i] - to)
                    to = line.points[i]
                    i += forward ? 1 : -1
                }
                guard long > 4 else { continue }
                let gap = Geo.headingGap(Self.way(to - spot.at), heading)
                guard gap <= 55 else { continue }
                let cost = gap + (line.kind == kind ? 0 : 20)
                if cost < best?.cost ?? .infinity { best = (Place(line: n, segment: spot.segment, at: spot.at, forward: forward), cost) }
            }
        }
        return best?.place
    }
}
