import BandLink
import Foundation
import NavCore

/// Draws the squares of the Band's map.
public struct MapPainter: Sendable {
    private let look: BandLook
    private let palette: Palette
    private let names = MapNames()
    private var writes: Bool { look.names && look.canWrite }
    public init(_ look: BandLook = BandLook()) {
        self.look = look
        palette = Palette(look.paper, route: look.route.hex, arrow: look.arrow.hex)
    }

    /// A short name for what `paint` would draw: it changes with the route on the cell and with the tiles at hand.
    /// The first `MapFeed.way` letters stand for the route alone.
    public func name(_ cell: MapCell, tiles: [VectorTile.Place: VectorTile], route: MapRoute?) -> String {
        let start: UInt64 = 0xcbf2_9ce4_8422_2325
        var hash = start
        func add(_ v: Int) { withUnsafeBytes(of: v.littleEndian) { for b in $0 { hash = (hash ^ UInt64(b)) &* 0x100_0000_01b3 } } }
        for line in (route?.lines(in: cell) ?? []) + (route?.arrows(in: cell) ?? []) {
            add(line.count)
            for p in line { add(Int((p.x * 2).rounded())); add(Int((p.y * 2).rounded())) }
        }
        let way = hash == start ? 0 : hash % 1_679_615 + 1
        for v in [Self.version, look.sharpness.side, Int(look.route.hex), Int(look.arrow.hex), cell.frame.zoom, cell.column, cell.row] { add(v) }
        if cell.frame.up != 0 { for v in [cell.frame.up, Int(cell.frame.corner.x), Int(cell.frame.corner.y)] { add(v) } }
        look.paper.rawValue.utf8.forEach { add(Int($0)) }
        for (i, place) in cell.tiles.enumerated() where tiles[place] != nil { add(i) }
        // Not the direction itself: most pictures look the same after a turn, and need not be sent again.
        if writes {
            for name in names.names(in: cell, tiles: tiles, route: route) {
                name.text.utf8.forEach { add(Int($0)) }
                for v in [name.middle.x, name.middle.y, Double(name.along.x) * 50, Double(name.along.y) * 50] { add(Int(v.rounded())) }
            }
        }
        let front = String(way, radix: 36)
        return String(repeating: "0", count: MapFeed.way - front.count) + front + String(hash, radix: 36)
    }
    /// Goes up when the drawing changes, so that the Band does not keep old pictures.
    private static let version = 6
    /// Pixels along the side of a sketch: five of six fit into a single message.
    static let coarse = 128
    /// The pictures are so large that sketches save time.
    public var sketches: Bool { look.sharpness.side >= 192 }

    /// Line width in pixels at zoom 16.6, nil for areas.
    private static func width(_ kind: VectorTile.Kind) -> Float? {
        switch kind {
        case .green, .water, .building: return nil
        case .river: return 12
        case .stream: return 3
        case .rail: return 2
        case .service: return 4.5
        case .minor: return 7
        case .medium: return 13
        case .major: return 18
        case .highway: return 24
        }
    }
    /// How wide things are at another zoom: a street shrinks less than the land around it.
    private static func grow(_ zoom: Int) -> Float { Float(exp2((Double(zoom) - 166) / 10 * 0.6)) }

    /// The finished picture as PNG; nil only when it cannot be packed. `isSketch`: the same in coarse, and without names.
    public func paint(_ cell: MapCell, tiles: [VectorTile.Place: VectorTile], route: MapRoute?, isSketch: Bool = false) -> Bytes? {
        let side = isSketch ? min(Self.coarse, look.sharpness.side) : look.sharpness.side
        return IndexedPNG.encode(pixels(cell, tiles: tiles, route: route, side: side), width: side, palette: palette.colors.map { SIMD3<UInt8>($0) })
    }
    /// A number of the palette for each.
    func pixels(_ cell: MapCell, tiles: [VectorTile.Place: VectorTile], route: MapRoute?, side: Int? = nil) -> [UInt8] {
        let side = side ?? look.sharpness.side
        var raster = Raster(side: side, units: MapCell.side + 2 * MapCell.lap, background: palette.land)
        // In a coarse picture the smallest things are only noise, and take room.
        var small: Set<VectorTile.Kind> = side < 192 ? [.building, .service, .stream, .rail] : []
        // The same from far away.
        if cell.frame.zoom < 160 { small.insert(.building) }
        if cell.frame.zoom < 155 { small.insert(.service) }
        let grow = Self.grow(cell.frame.zoom)
        let kinds = VectorTile.Kind.allCases.filter { !small.contains($0) && palette.color($0) != nil }
        let there = cell.tiles.compactMap { place in tiles[place].map { ($0, Placement(place, cell)) } }
        func gather(_ kind: VectorTile.Kind, wider: Float = 0) {
            for (tile, spot) in there {
                for shape in tile.shapes where shape.kind == kind && spot.shows(shape.low, shape.high) {
                    for part in shape.parts {
                        let line = part.map(spot.point)
                        if let width = Self.width(kind) { raster.stroke(line, width: max(width * grow, 1.4) + wider) } else { raster.fill(line) }
                    }
                }
            }
        }
        let roads: Set<VectorTile.Kind> = [.service, .minor, .medium, .major, .highway]
        for kind in kinds where !roads.contains(kind) {
            gather(kind)
            if let color = palette.color(kind) { raster.paint(color) }
        }
        if let kerb = palette.kerb {
            for kind in kinds where roads.contains(kind) { gather(kind, wider: 2.4) }
            raster.paint(kerb)
        }
        for kind in kinds where roads.contains(kind) {
            gather(kind)
            if let color = palette.color(kind) { raster.paint(color) }
        }
        if let route { draw(route, cell, &raster) }
        if writes, side == look.sharpness.side { write(names.names(in: cell, tiles: tiles, route: route), cell, &raster) }
        return raster.pixels.map { p -> UInt8 in
            let i = SIMD3<Int>(p.clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255)) / 8)
            return palette.nearest[i.x << 10 | i.y << 5 | i.z]
        }
    }

    private func draw(_ route: MapRoute, _ cell: MapCell, _ raster: inout Raster) {
        let lines = route.lines(in: cell), arrows = route.arrows(in: cell), heads = arrows.map(Self.head)
        for line in lines { raster.stroke(line, width: MapRoute.width) }
        raster.paint(palette.edge)
        for line in lines { raster.stroke(line, width: MapRoute.core) }
        // The head is wider than the route: an edge in the route's colour keeps it off the streets.
        for head in heads { raster.fill(head); raster.stroke(head + head.prefix(1), width: 4) }
        raster.paint(palette.route)
        for line in arrows { raster.stroke(line, width: 7.5) }
        for head in heads { raster.fill(head) }
        raster.paint(palette.arrow)
        if let end = route.points.last {
            let p = cell.pixel(cell.frame.point(end))
            raster.dot(p, radius: 15)
            raster.paint(palette.arrow)
            raster.dot(p, radius: 10)
            raster.paint(palette.end)
        }
    }
    private func write(_ names: [PlacedName], _ cell: MapCell, _ raster: inout Raster) {
        guard let letters = Letters.shared else { return }
        // Letters with an edge in the colour of the land, readable on streets of any grey.
        for edge in [true, false] {
            for name in names {
                let along = name.along * name.size, across = SIMD2(-along.y, along.x)
                var pen = cell.pixel(name.middle) - name.along * name.half + across * Letters.capital / 2
                for letter in letters.write(name.text) ?? [] {
                    for ring in letter.rings {
                        let shape = ring.map { pen + along * $0.x + across * $0.y }
                        raster.fill(shape)
                        if edge, let first = shape.first { raster.stroke(shape + [first], width: 6) }
                    }
                    pen += along * letter.advance
                }
            }
            raster.paint(edge ? palette.halo : palette.name, shades: edge ? 1 : 2)
        }
    }
    /// The three corners of an arrow's head. The line ends at its foot.
    fileprivate static func head(_ line: [SIMD2<Float>]) -> [SIMD2<Float>] {
        guard let foot = line.last, let before = line.dropLast().last(where: { $0 != foot }) else { return [] }
        var d = foot - before
        d /= (d * d).sum().squareRoot()
        let side = SIMD2(-d.y, d.x) * 13.5
        return [foot + d * 18, foot - d + side, foot - d - side]
    }

    /// From a tile's own 0...1 square to the pixels of a cell.
    private struct Placement {
        private let start: SIMD2<Float>
        /// Along the tile's upper edge, and down its side.
        private let right: SIMD2<Float>, down: SIMD2<Float>
        init(_ tile: VectorTile.Place, _ cell: MapCell) {
            let n = Double(1 << tile.zoom), side = cell.frame.world / n
            let corner = SIMD2(Double(tile.x), Double(tile.y)) / n
            right = SIMD2<Float>(cell.frame.turned(SIMD2(side, 0)))
            down = SIMD2<Float>(cell.frame.turned(SIMD2(0, side)))
            start = cell.pixel(cell.frame.point(corner))
        }
        func point(_ p: SIMD2<Float>) -> SIMD2<Float> { start + right * p.x + down * p.y }
        func shows(_ low: SIMD2<Float>, _ high: SIMD2<Float>) -> Bool {
            let margin: Float = 20, end = Float(MapCell.side) + margin
            let middle = point((low + high) / 2), half = (high - low) / 2
            let reach = SIMD2(abs(right.x) * half.x + abs(down.x) * half.y, abs(right.y) * half.x + abs(down.y) * half.y)
            return all(middle - reach .< end) && all(middle + reach .> -margin)
        }
    }
}

extension MapRoute {
    /// The vector tiles along a stretch of the route, with room for the glass on both sides.
    public func tiles(from: Double, to: Double) -> [VectorTile.Place] {
        let n = 1 << MapCell.tileZoom, room = 1800.0
        var out: [VectorTile.Place] = [], seen: Set<VectorTile.Place> = []
        for meters in stride(from: max(from, 0), through: min(to, route.length), by: 300) {
            let c = route.position(at: meters).0
            let a = MapFrame.flat(Geo.move(Geo.move(c, bearing: 0, meters: room), bearing: 270, meters: room)) * Double(n)
            let b = MapFrame.flat(Geo.move(Geo.move(c, bearing: 180, meters: room), bearing: 90, meters: room)) * Double(n)
            for y in Int(a.y)...Int(b.y) {
                for x in Int(a.x)...Int(b.x) {
                    let place = VectorTile.Place(zoom: MapCell.tileZoom, x: x, y: y)
                    if seen.insert(place).inserted { out.append(place) }
                }
            }
        }
        return out
    }

    /// The pieces of the route that touch the cell, in its pixels.
    func lines(in cell: MapCell) -> [[SIMD2<Float>]] {
        let margin: Float = 14, end = Float(MapCell.side) + margin
        var out: [[SIMD2<Float>]] = []
        var piece: [SIMD2<Float>] = []
        var a = cell.pixel(cell.frame.point(points[0]))
        for flat in points.dropFirst() {
            let b = cell.pixel(cell.frame.point(flat))
            if all(pointwiseMin(a, b) .< end), all(pointwiseMax(a, b) .> -margin), cell.touches(a, b, margin) {
                if piece.isEmpty { piece.append(a) }
                piece.append(b)
            } else if !piece.isEmpty {
                out.append(piece)
                piece = []
            }
            a = b
        }
        if !piece.isEmpty { out.append(piece) }
        return out
    }
    /// The arrows on the cell, in its pixels: from well before the turn to where the head begins.
    func arrows(in cell: MapCell) -> [[SIMD2<Float>]] {
        let side = Float(MapCell.side), margin: Float = 75
        return route.maneuvers.compactMap { m -> [SIMD2<Float>]? in
            guard ![.depart, .straight, .arrive, .stop].contains(m.turn) else { return nil }
            let middle = cell.pixel(cell.frame.point(points[m.pointIndex]))
            guard all(middle .> -margin), all(middle .< side + margin) else { return nil }
            let pixel = cell.frame.metersPerPixel(at: route.points[m.pointIndex].lat)
            // Two turns close together share the room between them.
            let before = route.maneuvers.last { $0.at < m.at }?.at ?? 0, next = route.maneuvers.first { $0.at > m.at }?.at ?? route.length
            let from = max(m.at - 48 * pixel, (m.at + before) / 2, 0), to = min(m.at + 26 * pixel, (m.at + next) / 2, route.length)
            let (first, i) = route.position(at: from), (last, j) = route.position(at: to)
            let inner = i + 1 <= j ? Array(points[(i + 1)...j]) : []
            let line = ([MapFrame.flat(first)] + inner + [MapFrame.flat(last)]).map { cell.pixel(cell.frame.point($0)) }
            // Only what can be seen: a square that merely lies near a turn has nothing of the route on it.
            let head = MapPainter.head(line)
            return [(line, 5), (head + head.prefix(1), 3)].contains { line, reach in zip(line, line.dropFirst()).contains { cell.touches($0, $1, reach) } } ? line : nil
        }
    }
}
extension MapCell {
    /// A point of the frame on this picture.
    func pixel(_ p: SIMD2<Double>) -> SIMD2<Float> { SIMD2<Float>(p - origin + Double(Self.lap)) }
    /// Whether the line between two places comes as near as `reach` to this picture, all in its pixels.
    func touches(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ reach: Float) -> Bool {
        let low = SIMD2(repeating: -reach), high = SIMD2(repeating: Float(Self.side + 2 * Self.lap) + reach), way = b - a
        // The part of it that lies between the left and the right side, and that between the upper and the lower one.
        var from: Float = 0, to: Float = 1
        for i in 0..<2 {
            guard way[i] != 0 else { if a[i] < low[i] || a[i] > high[i] { return false } else { continue } }
            let ends = ((low[i] - a[i]) / way[i], (high[i] - a[i]) / way[i])
            from = max(from, min(ends.0, ends.1))
            to = min(to, max(ends.0, ends.1))
        }
        return from <= to
    }
}

/// Sixteen colours. Edges are drawn smooth and then rounded to the nearest of these, so some of the list are mixtures.
struct Palette: Sendable {
    let land, route, edge, arrow, end, name, halo: SIMD3<Float>
    /// A line along both sides of a street, where streets are as pale as the land.
    let kerb: SIMD3<Float>?
    /// What is not in here is not drawn.
    private let kinds: [VectorTile.Kind: SIMD3<Float>]
    let colors: [SIMD3<Float>]
    /// Nearest colour for each of 32³ mixtures.
    let nearest: [UInt8]

    func color(_ kind: VectorTile.Kind) -> SIMD3<Float>? { kinds[kind] }

    init(_ paper: BandLook.Paper, route: UInt32, arrow: UInt32) {
        func rgb(_ hex: UInt32) -> SIMD3<Float> { SIMD3(Float(hex >> 16 & 255), Float(hex >> 8 & 255), Float(hex & 255)) }
        func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ share: Float = 0.5) -> SIMD3<Float> { (a + (b - a) * share).rounded(.toNearestOrEven) }
        self.route = rgb(route)
        self.arrow = rgb(arrow)
        end = rgb(0xff4d42)
        edge = mix(self.route, rgb(0xffffff), paper == .light ? 1 : 0.82)
        let minor, major: SIMD3<Float>, extra: [SIMD3<Float>]
        switch paper {
        case .dark:
            land = rgb(0x2b2b2b); minor = rgb(0x5c5c5c); major = rgb(0x767676); name = rgb(0xf2f2f2); halo = rgb(0x1d1d1d); kerb = nil
            let green = rgb(0x2a3a2e), water = rgb(0x24394c), building = rgb(0x383838), highway = rgb(0x8c8c8c)
            kinds = [.green: green, .water: water, .river: water, .stream: water, .building: building, .rail: mix(land, minor),
                     .service: minor, .minor: minor, .medium: major, .major: major, .highway: highway]
            extra = [green, water, building, highway, mix(land, minor)]
        case .light:
            land = rgb(0xeceef1); minor = rgb(0xffffff); major = rgb(0xffffff); name = rgb(0x2a2f36); halo = rgb(0xffffff); kerb = rgb(0xb9c0c9)
            let green = rgb(0xcfe8d2), water = rgb(0xa9d3f2), building = rgb(0xdde1e6), highway = rgb(0xffe08a)
            kinds = [.green: green, .water: water, .river: water, .stream: water, .building: building, .rail: rgb(0xb9c0c9),
                     .service: minor, .minor: minor, .medium: major, .major: major, .highway: highway]
            extra = [green, water, building, highway, rgb(0xb9c0c9), rgb(0x8a9098)]
        case .plain:
            // Black is off on this glass: easier on the eyes at night, and on the battery.
            land = rgb(0x000000); minor = rgb(0x3f444a); major = rgb(0x6c737b); name = rgb(0xffffff); halo = rgb(0x000000); kerb = nil
            kinds = [.minor: minor, .medium: major, .major: major, .highway: major]
            extra = [mix(land, minor), mix(minor, major), rgb(0xb0b5ba)]
        }
        var list: [SIMD3<Float>] = []
        for c in [land, minor, major, self.route, edge, self.arrow, end, name, halo] + extra + [mix(self.route, edge), mix(edge, minor)]
            where !list.contains(c) && list.count < 16 { list.append(c) }
        colors = list
        var nearest = [UInt8](repeating: 0, count: 32 * 32 * 32)
        for i in nearest.indices {
            let c = SIMD3(Float(i >> 10), Float(i >> 5 & 31), Float(i & 31)) * 8 + 4
            var best = Float.infinity
            for (n, p) in list.enumerated() {
                // The eye is keenest on green and least on blue.
                let d = (p - c) * SIMD3(0.55, 0.77, 0.33)
                let far = (d * d).sum()
                if far < best { best = far; nearest[i] = UInt8(n) }
            }
        }
        self.nearest = nearest
    }
}
