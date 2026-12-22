import Foundation
import NavCore

/// A street's name on the map, in the pixels of its frame.
struct PlacedName: Sendable {
    let text: String
    let size: Float
    /// Middle of the text, on the middle of the street.
    let middle: SIMD2<Double>
    /// Along the text, one pixel long.
    let along: SIMD2<Float>
    let half: Float

    func touches(_ cell: MapCell) -> Bool {
        let reach = SIMD2<Double>(SIMD2(abs(along.x), abs(along.y)) * half + size)
        let low = middle - reach - cell.origin, high = middle + reach - cell.origin, side = Double(MapCell.side)
        return low.x < side && low.y < side && high.x > 0 && high.y > 0
    }
}

/// Works out where names go. Every tile is on its own, so that the pictures on both sides of an edge agree.
final class MapNames: @unchecked Sendable {
    private struct Key: Hashable { let place: VectorTile.Place; let zoom: Int; let turn: Int; let route: UUID? }
    private let lock = NSLock()
    private var known: [Key: [PlacedName]] = [:]

    func names(in cell: MapCell, tiles: [VectorTile.Place: VectorTile], route: MapRoute?) -> [PlacedName] {
        cell.tiles.flatMap { place -> [PlacedName] in
            guard let tile = tiles[place] else { return [] }
            let key = Key(place: place, zoom: cell.frame.zoom, turn: cell.frame.turn, route: route?.id)
            if let names = lock.withLock({ known[key] }) { return names }
            let names = Self.place(tile, place, cell.frame, route)
            lock.withLock {
                if known.count > 40 { known = [:] }
                known[key] = names
            }
            return names
        }
        .filter { $0.touches(cell) }
    }

    /// From the middle of a letter to the top of its accents, for a letter size of 1.
    private static let reach: Float = 0.6
    /// Between two of the same name.
    private static let apart: Float = 240

    /// Too many, and too short for a name.
    private static let alleys = ["Hẻm ", "Ngõ ", "Ngách ", "Kiệt "]

    static func place(_ tile: VectorTile, _ place: VectorTile.Place, _ frame: MapFrame, _ route: MapRoute?) -> [PlacedName] {
        guard let letters = Letters.shared else { return [] }
        let n = Double(1 << place.zoom)
        let corner = SIMD2(Double(place.x), Double(place.y)) / n
        // Pixels from the tile's corner: small numbers, which Float can hold.
        let start = frame.point(corner)
        let right = SIMD2<Float>(frame.point(corner + SIMD2(1 / n, 0)) - start), down = SIMD2<Float>(frame.point(corner + SIMD2(0, 1 / n)) - start)
        let square = (right * right).sum()
        func inside(_ p: SIMD2<Float>, _ margin: Float) -> Bool {
            let x = (p * right).sum() / square, y = (p * down).sum() / square, m = margin / square.squareRoot()
            return x > m && y > m && x < 1 - m && y < 1 - m
        }
        let way = route?.pieces(in: place, frame, from: start) ?? []

        var out: [PlacedName] = []
        var taken: [(from: SIMD2<Float>, to: SIMD2<Float>, reach: Float)] = []
        var same: [String: [SIMD2<Float>]] = [:]
        for street in tile.streets where street.rank <= 4 && !alleys.contains(where: { street.name.hasPrefix($0) }) {
            // The Band has 326 pixels to the inch: these letters stand about a millimetre tall.
            let size: Float = street.rank <= 2 ? 21 : 19
            guard let text = letters.write(street.name) else { continue }
            let half = text.reduce(0) { $0 + $1.advance } * size / 2, reach = size * Self.reach
            for part in street.parts {
                let line = part.map { right * $0.x + down * $0.y }
                var lengths: [Float] = [0]
                for (a, b) in zip(line, line.dropFirst()) { lengths.append(lengths.last! + ((b - a) * (b - a)).sum().squareRoot()) }
                let total = lengths.last!
                guard total > 2 * half + 12 else { continue }
                func at(_ d: Float) -> SIMD2<Float> {
                    let i = min(max((lengths.firstIndex { $0 >= d } ?? lengths.count - 1), 1), line.count - 1)
                    let run = lengths[i] - lengths[i - 1]
                    return line[i - 1] + (line[i] - line[i - 1]) * (run > 0 ? (d - lengths[i - 1]) / run : 0)
                }
                // From the middle outwards, in steps small enough to slip between two crossings.
                let steps = Int((total / 2 - half - 6) / 18)
                for k in 0...(2 * max(steps, 0)) {
                    let d = total / 2 + Float((k + 1) / 2) * 18 * (k % 2 == 0 ? 1 : -1)
                    let a = at(d - half), b = at(d + half), middle = (a + b) / 2
                    let span = ((b - a) * (b - a)).sum().squareRoot()
                    // Letters stand in a straight row, so the street has to be straight under them.
                    guard span > 2 * half * 0.985, inside(a, size), inside(b, size) else { continue }
                    if (same[street.name] ?? []).contains(where: { let v = $0 - middle; return (v * v).sum() < apart * apart }) { continue }
                    var along = (b - a) / span
                    // Upright: read from the left, or from below when it runs straight up.
                    if along.x < -0.05 || abs(along.x) <= 0.05 && along.y > 0 { along = -along }
                    let from = middle - along * half, to = middle + along * half
                    guard !taken.contains(where: { Self.distance(from, to, $0.from, $0.to) < reach + $0.reach + 3 }),
                          !way.contains(where: { Self.distance(from, to, $0.0, $0.1) < reach + MapRoute.width / 2 }) else { continue }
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
