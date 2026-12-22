import Foundation
import NavCore

/// The flat world at one zoom, turned so that one of eight directions points up the screen.
/// Units are pixels of the Band; y grows downwards.
public struct MapFrame: Hashable, Sendable {
    /// Ten times the zoom, as in 150 for zoom 15.
    public let zoom: Int
    /// Up is `turn` × 45° clockwise from north.
    public let turn: Int
    public init(zoom: Int, turn: Int) { self.zoom = zoom; self.turn = turn }

    var world: Double { 512 * exp2(Double(zoom) / 10) }
    /// Exact for the eight directions, unlike `sin` and `cos`.
    var axis: (sin: Double, cos: Double) {
        let h = 0.5.squareRoot()
        return [(0, 1), (h, h), (1, 0), (h, -h), (0, -1), (-h, -h), (-1, 0), (-h, h)][turn & 7]
    }

    public func point(_ c: Coord) -> SIMD2<Double> { point(Self.flat(c)) }
    /// `flat`: a place on the unrotated world square, 0...1.
    func point(_ flat: SIMD2<Double>) -> SIMD2<Double> {
        let p = flat * world, (s, c) = axis
        return SIMD2(p.x * c + p.y * s, p.y * c - p.x * s)
    }
    func flat(_ point: SIMD2<Double>) -> SIMD2<Double> {
        let (s, c) = axis
        return SIMD2(point.x * c - point.y * s, point.x * s + point.y * c) / world
    }
    /// Mercator, 0...1 from north-west to south-east.
    static func flat(_ c: Coord) -> SIMD2<Double> {
        let lat = min(max(c.lat, -85), 85) * .pi / 180
        return SIMD2((c.lon + 180) / 360, (1 - asinh(tan(lat)) / .pi) / 2)
    }
    static func coord(_ flat: SIMD2<Double>) -> Coord { Coord(atan(sinh(.pi * (1 - 2 * flat.y))) * 180 / .pi, flat.x * 360 - 180) }
    public func metersPerPixel(at lat: Double) -> Double { 40_075_016.686 * cos(lat * .pi / 180) / world }
}

/// One square picture of the map.
public struct MapCell: Hashable, Sendable {
    public static let side = 256
    public let frame: MapFrame
    public let column: Int, row: Int
    public init(frame: MapFrame, column: Int, row: Int) { self.frame = frame; self.column = column; self.row = row }

    var origin: SIMD2<Double> { SIMD2(Double(column), Double(row)) * Double(Self.side) }

    /// Zoom 14 is the most detailed level there is.
    public static let tileZoom = 14
    /// The vector tiles this picture is drawn from.
    public var tiles: [VectorTile.Place] {
        let n = 1 << Self.tileZoom, side = Double(Self.side)
        let corners = [SIMD2(0, 0), SIMD2(side, 0), SIMD2(0, side), SIMD2(side, side)].map { frame.flat(origin + $0) * Double(n) }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        var out: [VectorTile.Place] = []
        for y in Int(ys.min()!.rounded(.down))...Int(ys.max()!.rounded(.down)) where (0..<n).contains(y) {
            for x in Int(xs.min()!.rounded(.down))...Int(xs.max()!.rounded(.down)) { out.append(.init(zoom: Self.tileZoom, x: (x + n) % n, y: y)) }
        }
        return out
    }
}
