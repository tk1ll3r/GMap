import BandLink
import Foundation
import NavCore

/// The route as the map draws it.
public struct MapRoute: Sendable {
    public let route: Route
    let id = UUID()
    /// Pixels, with its dark edge.
    static let width: Float = 15
    /// The same points as the route's, on the flat world square.
    let points: [SIMD2<Double>]

    public init(_ route: Route) {
        self.route = route
        points = route.points.map(MapFrame.flat)
    }
}

/// Draws the squares of the Band's map.
public struct MapPainter: Sendable {
    /// Sixteen colours. Edges are drawn smooth and then rounded to the nearest of these,
    /// so half of the list are mixtures.
    struct Palette: Sendable {
        let land, green, water, building, rail, service, minor, medium, major, highway: SIMD3<Float>
        let route, casing, arrow, end, name: SIMD3<Float>
        let colors: [SIMD3<Float>]
        /// Nearest colour for each of 32³ mixtures.
        let nearest: [UInt8]

        static func rgb(_ hex: UInt32) -> SIMD3<Float> { SIMD3(Float(hex >> 16 & 255), Float(hex >> 8 & 255), Float(hex & 255)) }

        static func dark(route: UInt32, arrow: UInt32) -> Palette {
            let land = rgb(0x0b0f14), green = rgb(0x10291c), water = rgb(0x143a5c)
            let minor = rgb(0x47525e), medium = rgb(0x66727f), major = rgb(0x8b96a1)
            let route = rgb(route), casing = (route * 0.28).rounded(.down), arrow = rgb(arrow), end = rgb(0xff4d42), name = rgb(0xe3e9ee)
            func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { (a + b) / 2 }
            let colors = [land, green, water, minor, medium, major, route, casing, arrow, end,
                          mix(land, minor), name, mix(major, name), mix(casing, route), mix(route, arrow), mix(land, mix(land, minor))]
            var nearest = [UInt8](repeating: 0, count: 32 * 32 * 32)
            for i in nearest.indices {
                let c = SIMD3(Float(i >> 10), Float(i >> 5 & 31), Float(i & 31)) * 8 + 4
                var best = Float.infinity
                for (n, p) in colors.enumerated() {
                    // The eye is keenest on green and least on blue.
                    let d = (p - c) * SIMD3(0.55, 0.77, 0.33)
                    let far = (d * d).sum()
                    if far < best { best = far; nearest[i] = UInt8(n) }
                }
            }
            return Palette(land: land, green: green, water: water, building: mix(land, minor), rail: mix(land, minor), service: mix(land, minor),
                           minor: minor, medium: medium, major: major, highway: major, route: route, casing: casing, arrow: arrow, end: end, name: name,
                           colors: colors, nearest: nearest)
        }
        func color(_ kind: VectorTile.Kind) -> SIMD3<Float> {
            switch kind {
            case .green: return green
            case .water, .river, .stream: return water
            case .building: return building
            case .rail: return rail
            case .service: return service
            case .minor: return minor
            case .medium: return medium
            case .major: return major
            case .highway: return highway
            }
        }
    }

    private let look: BandLook
    private let palette: Palette
    private let names = MapNames()
    private var writes: Bool { look.names && look.canWrite }
    public init(_ look: BandLook = BandLook()) {
        self.look = look
        palette = Palette.dark(route: look.route.hex, arrow: look.arrow.hex)
    }

    /// A short name for what `paint` would draw: it changes with the route on the cell and with the tiles at hand.
    public func name(_ cell: MapCell, tiles: [VectorTile.Place: VectorTile], route: MapRoute?) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func add(_ v: Int) { withUnsafeBytes(of: v.littleEndian) { for b in $0 { hash = (hash ^ UInt64(b)) &* 0x100_0000_01b3 } } }
        for v in [Self.version, look.sharpness.side, Int(look.route.hex), Int(look.arrow.hex), cell.frame.zoom, cell.frame.turn, cell.column, cell.row] { add(v) }
        for (i, place) in cell.tiles.enumerated() where tiles[place] != nil { add(i) }
        for line in (route?.lines(in: cell) ?? []) + (route?.arrows(in: cell) ?? []) {
            add(line.count)
            for p in line { add(Int((p.x * 2).rounded())); add(Int((p.y * 2).rounded())) }
        }
        if writes {
            for name in names.names(in: cell, tiles: tiles, route: route) {
                name.text.utf8.forEach { add(Int($0)) }
                add(Int(name.middle.x.rounded())); add(Int(name.middle.y.rounded()))
            }
        }
        return String(hash, radix: 36)
    }
    /// Goes up when the drawing changes, so that the Band does not keep old pictures.
    private static let version = 3

    /// Line width in pixels at zoom 15, nil for areas.
    private static func width(_ kind: VectorTile.Kind) -> Float? {
        switch kind {
        case .green, .water, .building: return nil
        case .river: return 5
        case .stream: return 2
        case .rail: return 1.5
        case .service: return 2
        case .minor: return 4
        case .medium: return 6
        case .major: return 7.5
        case .highway: return 9
        }
    }

    /// The finished picture as PNG; nil only when it cannot be packed.
    public func paint(_ cell: MapCell, tiles: [VectorTile.Place: VectorTile], route: MapRoute?) -> Bytes? {
        let side = look.sharpness.side
        var raster = Raster(side: side, units: MapCell.side, background: palette.land)
        // In a coarse picture the smallest things are only noise, and take room.
        let small: Set<VectorTile.Kind> = side < 192 ? [.building, .service, .stream, .rail] : [.building]
        let grow = Float(exp2((Double(cell.frame.zoom) - 150) / 10 * 0.6))
        for kind in VectorTile.Kind.allCases where !small.contains(kind) {
            for place in cell.tiles {
                guard let tile = tiles[place] else { continue }
                let toCell = Placement(place, cell)
                for shape in tile.shapes where shape.kind == kind && toCell.shows(shape.low, shape.high) {
                    for part in shape.parts {
                        let line = part.map(toCell.point)
                        if let width = Self.width(kind) { raster.stroke(line, width: max(width * grow, 1.2)) } else { raster.fill(line) }
                    }
                }
            }
            raster.paint(palette.color(kind))
        }
        if let route { draw(route, cell, &raster) }
        if writes { write(names.names(in: cell, tiles: tiles, route: route), cell, &raster) }
        let indices = raster.pixels.map { p -> UInt8 in
            let i = SIMD3<Int>(p.clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255)) / 8)
            return palette.nearest[i.x << 10 | i.y << 5 | i.z]
        }
        return IndexedPNG.encode(indices, width: side, palette: palette.colors.map { SIMD3<UInt8>($0) })
    }

    private func draw(_ route: MapRoute, _ cell: MapCell, _ raster: inout Raster) {
        for line in route.lines(in: cell) { raster.stroke(line, width: MapRoute.width) }
        raster.paint(palette.casing)
        for line in route.lines(in: cell) { raster.stroke(line, width: 10) }
        raster.paint(palette.route)
        for turn in route.arrows(in: cell) { raster.stroke(turn, width: 4) }
        for turn in route.arrows(in: cell) { raster.fill(Self.head(turn)) }
        raster.paint(palette.arrow)
        if let end = route.points.last {
            let p = SIMD2<Float>(cell.frame.point(end) - cell.origin)
            raster.dot(p, radius: 10)
            raster.paint(palette.arrow)
            raster.dot(p, radius: 6)
            raster.paint(palette.end)
        }
    }
    private func write(_ names: [PlacedName], _ cell: MapCell, _ raster: inout Raster) {
        guard let letters = Letters.shared else { return }
        // Light letters with a dark edge, readable on streets of any grey.
        for edge in [true, false] {
            for name in names {
                let along = name.along * name.size, across = SIMD2(-along.y, along.x)
                var pen = SIMD2<Float>(name.middle - cell.origin) - name.along * name.half + across * Letters.capital / 2
                for letter in letters.write(name.text) ?? [] {
                    for ring in letter.rings {
                        let shape = ring.map { pen + along * $0.x + across * $0.y }
                        raster.fill(shape)
                        if edge, let first = shape.first { raster.stroke(shape + [first], width: 5) }
                    }
                    pen += along * letter.advance
                }
            }
            raster.paint(edge ? palette.land : palette.name)
        }
    }
    private static func head(_ line: [SIMD2<Float>]) -> [SIMD2<Float>] {
        guard let tip = line.last, let before = line.dropLast().last(where: { $0 != tip }) else { return [] }
        var d = tip - before
        d /= (d * d).sum().squareRoot()
        let side = SIMD2(-d.y, d.x)
        return [tip + d * 9, tip - d * 3 + side * 8, tip - d * 3 - side * 8]
    }

    /// From a tile's own 0...1 square to the pixels of a cell.
    private struct Placement {
        private let right: SIMD2<Float>, down: SIMD2<Float>, start: SIMD2<Float>
        init(_ tile: VectorTile.Place, _ cell: MapCell) {
            let n = Double(1 << tile.zoom)
            let corner = SIMD2(Double(tile.x), Double(tile.y)) / n
            let a = cell.frame.point(corner)
            right = SIMD2<Float>(cell.frame.point(corner + SIMD2(1 / n, 0)) - a)
            down = SIMD2<Float>(cell.frame.point(corner + SIMD2(0, 1 / n)) - a)
            start = SIMD2<Float>(a - cell.origin)
        }
        func point(_ p: SIMD2<Float>) -> SIMD2<Float> { start + right * p.x + down * p.y }
        func shows(_ low: SIMD2<Float>, _ high: SIMD2<Float>) -> Bool {
            let corners = [point(low), point(high), point(SIMD2(low.x, high.y)), point(SIMD2(high.x, low.y))]
            let least = corners.reduce(corners[0], pointwiseMin), most = corners.reduce(corners[0], pointwiseMax)
            let margin: Float = 12, side = Float(MapCell.side)
            return least.x < side + margin && least.y < side + margin && most.x > -margin && most.y > -margin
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
        let margin = 12.0, side = Double(MapCell.side)
        var out: [[SIMD2<Float>]] = []
        var piece: [SIMD2<Float>] = []
        func put(_ p: SIMD2<Double>) { piece.append(SIMD2<Float>(p)) }
        var a = cell.frame.point(points[0]) - cell.origin
        for flat in points.dropFirst() {
            let b = cell.frame.point(flat) - cell.origin
            if min(a.x, b.x) < side + margin, max(a.x, b.x) > -margin, min(a.y, b.y) < side + margin, max(a.y, b.y) > -margin {
                if piece.isEmpty { put(a) }
                put(b)
            } else if !piece.isEmpty {
                out.append(piece)
                piece = []
            }
            a = b
        }
        if !piece.isEmpty { out.append(piece) }
        return out
    }
    /// The arrows that touch the cell, in its pixels.
    func arrows(in cell: MapCell) -> [[SIMD2<Float>]] {
        let side = Float(MapCell.side), margin: Float = 40
        return route.maneuvers.compactMap { m -> [SIMD2<Float>]? in
            guard ![.depart, .straight, .arrive, .stop].contains(m.turn) else { return nil }
            let middle = SIMD2<Float>(cell.frame.point(points[m.pointIndex]) - cell.origin)
            guard middle.x > -margin, middle.x < side + margin, middle.y > -margin, middle.y < side + margin else { return nil }
            let pixel = cell.frame.metersPerPixel(at: route.points[m.pointIndex].lat)
            let from = max(m.at - 22 * pixel, 0), to = min(m.at + 26 * pixel, route.length)
            let (first, i) = route.position(at: from), (last, j) = route.position(at: to)
            let inner = i + 1 <= j ? Array(points[(i + 1)...j]) : []
            return ([MapFrame.flat(first)] + inner + [MapFrame.flat(last)]).map { SIMD2<Float>(cell.frame.point($0) - cell.origin) }
        }
    }
}
