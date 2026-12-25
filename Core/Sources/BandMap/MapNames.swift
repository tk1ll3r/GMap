import Foundation
import NavCore

/// A street's name on the map, in the pixels of its frame.
struct PlacedName: Sendable {
    let text: String
    let size: Float
    /// Middle of the text, on the middle of the street.
    var middle: SIMD2<Double>
    /// Along the text, one pixel long.
    var along: SIMD2<Float>
    let half: Float

    func touches(_ cell: MapCell) -> Bool {
        let reach = SIMD2<Double>(SIMD2(abs(along.x), abs(along.y)) * half + size)
        let low = middle - reach - cell.origin, high = middle + reach - cell.origin, side = Double(MapCell.side)
        return low.x < side && low.y < side && high.x > 0 && high.y > 0
    }
    /// From the pictures with north up to those of `frame`.
    func placed(_ frame: MapFrame) -> PlacedName {
        var name = self
        name.middle = frame.place(middle)
        name.along = SIMD2<Float>(frame.turned(SIMD2<Double>(along)))
        return name
    }
    /// The right way round for a ride in the direction `turn`: from the left, or from below when it runs nearly straight up.
    func upright(_ turn: Int) -> PlacedName {
        let h = Float(turn) * .pi / 4, x = along.x * cos(h) + along.y * sin(h), y = along.y * cos(h) - along.x * sin(h)
        var name = self
        if abs(x) < 0.38 ? y > 0 : x < 0 { name.along = -along }
        return name
    }
}

/// Works out where names go. Every tile is on its own, so that the pictures on both sides of an edge agree.
/// The places are the same whichever way the pictures are turned.
final class MapNames: @unchecked Sendable {
    private struct Key: Hashable { let place: VectorTile.Place; let zoom: Int; let route: UUID? }
    private let lock = NSLock()
    private var known: [Key: [PlacedName]] = [:]

    func names(in cell: MapCell, tiles: [VectorTile.Place: VectorTile], route: MapRoute?) -> [PlacedName] {
        cell.tiles.flatMap { place -> [PlacedName] in
            guard let tile = tiles[place] else { return [] }
            let key = Key(place: place, zoom: cell.frame.zoom, route: route?.id)
            if let names = lock.withLock({ known[key] }) { return names }
            let names = Self.place(tile, place, MapFrame(zoom: cell.frame.zoom), route)
            lock.withLock {
                if known.count > 40 { known = [:] }
                known[key] = names
            }
            return names
        }
        .map { $0.placed(cell.frame) }.filter { $0.touches(cell) }.map { $0.upright(cell.turn) }
    }

    /// From the middle of a letter to the top of its accents, for a letter size of 1.
    private static let reach: Float = 0.6
    /// Between two of the same name. Along a route they stand at the crossings, so fewer will do.
    private static let apart: Float = 220, apartOnRoute: Float = 340

    /// Too many, and too short for a name.
    private static let alleys = ["Hẻm ", "Ngõ ", "Ngách ", "Kiệt "]

    /// `frame`: with north up.
    static func place(_ tile: VectorTile, _ place: VectorTile.Place, _ frame: MapFrame, _ route: MapRoute?) -> [PlacedName] {
        guard let letters = Letters.shared else { return [] }
        let n = Double(1 << place.zoom)
        // Pixels from the tile's corner: small numbers, which Float can hold.
        let start = frame.point(SIMD2(Double(place.x), Double(place.y)) / n), side = Float(frame.world / n)
        func inside(_ p: SIMD2<Float>, _ margin: Float) -> Bool { all(p .> margin) && all(p .< side - margin) }
        let way = route?.pieces(in: place, frame, from: start) ?? []
        let apart = way.isEmpty ? Self.apart : Self.apartOnRoute

        var out: [PlacedName] = []
        var taken: [(from: SIMD2<Float>, to: SIMD2<Float>, reach: Float)] = []
        var same: [String: [SIMD2<Float>]] = [:]
        for street in tile.streets where street.rank <= 4 && !alleys.contains(where: { street.name.hasPrefix($0) }) {
            // The Band has 326 pixels to the inch: capitals of these stand 1.2 mm tall.
            let size: Float = street.rank <= 2 ? 23.5 : 21.5
            guard let text = letters.write(street.name) else { continue }
            let half = text.reduce(0) { $0 + $1.advance } * size / 2, reach = size * Self.reach
            for part in street.parts {
                let line = part.map { $0 * side }
                var lengths: [Float] = [0]
                for (a, b) in zip(line, line.dropFirst()) {
                    let step = b - a
                    lengths.append(lengths.last! + (step * step).sum().squareRoot())
                }
                let total = lengths.last!
                guard total > 2 * half + 12 else { continue }
                func at(_ d: Float) -> SIMD2<Float> {
                    let i = min(max((lengths.firstIndex { $0 >= d } ?? lengths.count - 1), 1), line.count - 1)
                    let run = lengths[i] - lengths[i - 1]
                    return line[i - 1] + (line[i] - line[i - 1]) * (run > 0 ? (d - lengths[i - 1]) / run : 0)
                }
                // From the middle outwards, in steps small enough to slip between two crossings.
                let center = total / 2
                var spots: [Float] = [center]
                for step in stride(from: Float(18), through: center - half - 6, by: 18) { spots += [center - step, center + step] }
                // Where the ride comes by, a name is worth most.
                if !way.isEmpty {
                    let far = spots.map { d -> Float in
                        let p = at(d)
                        return way.reduce(.infinity) { min($0, Self.distance(p, $1.0, $1.1)) }
                    }
                    spots = spots.indices.sorted { far[$0] < far[$1] }.map { spots[$0] }
                }
                for d in spots {
                    let a = at(d - half), b = at(d + half), middle = (a + b) / 2, row = b - a
                    let span = (row * row).sum().squareRoot()
                    // Letters stand in a straight row, so the street has to be straight under them.
                    guard span > 2 * half * 0.985, inside(a, size), inside(b, size) else { continue }
                    if (same[street.name] ?? []).contains(where: { let v = $0 - middle; return (v * v).sum() < apart * apart }) { continue }
                    let along = row / span, from = middle - along * half, to = middle + along * half
                    // Bounding boxes first: most of the others are far away.
                    let low = pointwiseMin(from, to) - reach - 20, high = pointwiseMax(from, to) + reach + 20
                    func near(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool { all(pointwiseMin(a, b) .< high) && all(pointwiseMax(a, b) .> low) }
                    guard !taken.contains(where: { near($0.from, $0.to) && Self.distance(from, to, $0.from, $0.to) < reach + $0.reach + 3 }),
                          !way.contains(where: { near($0.0, $0.1) && Self.distance(from, to, $0.0, $0.1) < reach + MapRoute.width / 2 }) else { continue }
                    taken.append((from, to, reach))
                    same[street.name, default: []].append(middle)
                    out.append(PlacedName(text: street.name, size: size, middle: start + SIMD2<Double>(middle), along: along, half: half))
                }
            }
        }
        return out
    }
    /// Between two straight pieces; 0 where they cross.
    static func distance(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, _ d: SIMD2<Float>) -> Float {
        func side(_ p: SIMD2<Float>, _ from: SIMD2<Float>, _ to: SIMD2<Float>) -> Float {
            (to.x - from.x) * (p.y - from.y) - (to.y - from.y) * (p.x - from.x)
        }
        if side(a, c, d) * side(b, c, d) < 0, side(c, a, b) * side(d, a, b) < 0 { return 0 }
        return min(distance(a, c, d), distance(b, c, d), distance(c, a, b), distance(d, a, b))
    }
    private static func distance(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let d = b - a, square = (d * d).sum()
        let t = square > 0 ? min(max(((p - a) * d).sum() / square, 0), 1) : 0
        let v = p - a - d * t
        return (v * v).sum().squareRoot()
    }
}

extension MapRoute {
    /// The route's pieces around a tile, in pixels from `start`, the tile's corner.
    fileprivate func pieces(in place: VectorTile.Place, _ frame: MapFrame, from start: SIMD2<Double>) -> [(SIMD2<Float>, SIMD2<Float>)] {
        let n = Double(1 << place.zoom), low = (SIMD2(Double(place.x), Double(place.y)) - 0.1) / n, high = low + 1.2 / n
        return zip(points, points.dropFirst()).compactMap { a, b in
            guard min(a.x, b.x) < high.x, max(a.x, b.x) > low.x, min(a.y, b.y) < high.y, max(a.y, b.y) > low.y else { return nil }
            return (SIMD2<Float>(frame.point(a) - start), SIMD2<Float>(frame.point(b) - start))
        }
    }
}
