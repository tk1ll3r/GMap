import Foundation
import NavCore

/// The flat world at one zoom. Units are pixels of the Band; y grows downwards.
/// The Band turns the finished pictures so that the ride points up the glass, and that is slow work for it.
/// Along a straight road they come turned already, with the road down the middle of one column.
public struct MapFrame: Hashable, Sendable {
    /// Ten times the zoom, as in 166 for zoom 16.6.
    public let zoom: Int
    /// The direction that points up on the pictures: tenths of a degree clockwise from north.
    public let up: Int
    /// Where picture 0/0 begins on the turned world.
    let corner: SIMD2<Double>
    /// Cosine and sine of `up`.
    private let turn: SIMD2<Double>

    public init(zoom: Int) { self.init(zoom: zoom, up: 0, corner: .zero) }
    /// `middle`: a place on the world square that comes to lie in the middle of a picture.
    init(zoom: Int, up: Int, middle: SIMD2<Double>) {
        let there = MapFrame(zoom: zoom, up: up, corner: .zero).point(middle)
        self.init(zoom: zoom, up: up, corner: (there - Double(MapCell.side) / 2).rounded(.toNearestOrEven))
    }
    private init(zoom: Int, up: Int, corner: SIMD2<Double>) {
        self.zoom = zoom
        self.up = (up % 3600 + 3600) % 3600
        self.corner = corner
        let angle = Double(self.up) / 1800 * .pi
        turn = SIMD2(cos(angle), sin(angle))
    }

    var world: Double { 512 * exp2(Double(zoom) / 10) }

    public func point(_ c: Coord) -> SIMD2<Double> { point(Self.flat(c)) }
    /// `flat`: a place on the world square, 0...1.
    func point(_ flat: SIMD2<Double>) -> SIMD2<Double> { place(flat * world) }
    func flat(_ point: SIMD2<Double>) -> SIMD2<Double> {
        let p = point + corner
        return SIMD2(p.x * turn.x - p.y * turn.y, p.x * turn.y + p.y * turn.x) / world
    }
    /// A place on the pictures with north up, at the same zoom, on these.
    func place(_ north: SIMD2<Double>) -> SIMD2<Double> { turned(north) - corner }
    /// A step on the pictures with north up, on these.
    func turned(_ step: SIMD2<Double>) -> SIMD2<Double> { SIMD2(step.x * turn.x + step.y * turn.y, step.y * turn.x - step.x * turn.y) }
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
    /// Every picture shows this much of its neighbours, so that no gap opens between them when they are turned.
    public static let lap = 1
    public let frame: MapFrame
    public let column: Int, row: Int
    /// Its street names are read after turning it by `turn` × 45° anticlockwise.
    public let turn: Int
    public init(frame: MapFrame, column: Int, row: Int, turn: Int = 0) { self.frame = frame; self.column = column; self.row = row; self.turn = turn }

    /// The same place on the map, whichever way its names are read.
    var place: MapCell { MapCell(frame: frame, column: column, row: row) }
    var origin: SIMD2<Double> { SIMD2(Double(column), Double(row)) * Double(Self.side) }

    /// Zoom 14 is the most detailed level there is.
    public static let tileZoom = 14
    /// The vector tiles this picture is drawn from.
    public var tiles: [VectorTile.Place] {
        let n = 1 << Self.tileZoom, side = Double(Self.side)
        let corners = [SIMD2(0, 0), SIMD2(side, 0), SIMD2(0, side), SIMD2(side, side)].map { frame.flat(origin + $0) * Double(n) }
        let low = corners.reduce(corners[0]) { pointwiseMin($0, $1) }, high = corners.reduce(corners[0]) { pointwiseMax($0, $1) }
        var out: [VectorTile.Place] = []
        for y in Int(low.y.rounded(.down))...Int(high.y.rounded(.down)) where (0..<n).contains(y) {
            for x in Int(low.x.rounded(.down))...Int(high.x.rounded(.down)) { out.append(.init(zoom: Self.tileZoom, x: (x + n) % n, y: y)) }
        }
        return out
    }
}

/// The window in the Band's glass laid on the map, turned the way the ride goes.
struct Outline {
    private let middle: SIMD2<Double>, half: SIMD2<Double>
    /// Along the glass's top edge, and down its side.
    private let right: SIMD2<Double>, down: SIMD2<Double>

    /// `at`: the point under the rider's mark. `heading`: the direction on the pictures that points up the glass. `room`: pixels more on every side.
    init(_ at: SIMD2<Double>, heading: Double, window: MapWindow = .standard, room: Double = 0) {
        let h = heading * .pi / 180
        right = SIMD2(cos(h), sin(h))
        down = SIMD2(-sin(h), cos(h))
        half = window.size / 2 + room
        let off = window.origin + window.size / 2 - window.rider
        middle = at + right * off.x + down * off.y
    }
    /// How far it reaches along x and y.
    private var reach: SIMD2<Double> {
        SIMD2(abs(right.x) * half.x + abs(down.x) * half.y, abs(right.y) * half.x + abs(down.y) * half.y)
    }
    private func touches(_ center: SIMD2<Double>, _ radius: Double) -> Bool {
        let d = center - middle
        // Two rectangles are apart exactly when a side of one of them separates them.
        return abs((d * right).sum()) < half.x + radius * (abs(right.x) + abs(right.y))
            && abs((d * down).sum()) < half.y + radius * (abs(down.x) + abs(down.y))
    }
    /// The pictures under it, those nearest its middle first.
    func cells(_ frame: MapFrame, turn: Int) -> [MapCell] {
        let side = Double(MapCell.side)
        let low = ((middle - reach) / side).rounded(.down), high = ((middle + reach) / side).rounded(.down)
        var out: [(cell: MapCell, far: Double)] = []
        for row in Int(low.y)...Int(high.y) {
            for column in Int(low.x)...Int(high.x) {
                let center = (SIMD2(Double(column), Double(row)) + 0.5) * side
                guard touches(center, side / 2) else { continue }
                let d = center - middle
                out.append((MapCell(frame: frame, column: column, row: row, turn: turn), (d * d).sum()))
            }
        }
        return out.sorted { $0.far < $1.far }.map(\.cell)
    }
}
