import BandLink
import Foundation
import NavCore

/// Where the rider is, how fast, and what comes next.
public struct MapRider: Equatable, Sendable {
    public var coord: Coord
    public var heading: Double
    /// Metres per second.
    public var speed: Double
    /// Metres from the start of the route; nil away from it.
    public var along: Double?
    public var toNext: Double?
    public init(coord: Coord, heading: Double, speed: Double, along: Double? = nil, toNext: Double? = nil) {
        self.coord = coord; self.heading = heading; self.speed = speed; self.along = along; self.toNext = toNext
    }
}

/// Closer when slow or near a turn, wider when fast or when the turn is far.
struct MapZoom: Sendable {
    /// Zooms closer than this to each other are not worth new pictures.
    static let step = 3
    static let hold = 15.0
    private(set) var value: Int?
    private var changedAt = Date.distantPast

    /// Tenths of a zoom level, wider or closer, as the rider likes it.
    var offset = 0
    /// Off: always the same, for riders who want a calm map.
    var isAutomatic = true
    static let range = 134...158

    func ideal(speed: Double, toNext: Double?) -> Int {
        let value = (isAutomatic ? Self.automatic(speed: speed, toNext: toNext) : 149) + offset
        return min(max(value, Self.range.lowerBound), Self.range.upperBound)
    }
    static func automatic(speed: Double, toNext: Double?) -> Int {
        let base = speed < 2 ? 152 : speed < 8 ? 149 : speed < 15 ? 146 : 143
        guard let toNext else { return base }
        if toNext <= 250 { return speed < 8 ? max(base, 150) : base }
        return min(base, toNext <= 700 ? 146 : 142)
    }
    /// `steady`: the map is not being turned; doing both at once would leave nothing prepared.
    mutating func update(speed: Double, toNext: Double?, steady: Bool = true, now: Date) -> Int {
        let ideal = ideal(speed: speed, toNext: toNext)
        guard let old = value else {
            value = ideal
            changedAt = now
            return ideal
        }
        // Zooming in for a turn cannot wait; anything else must not flicker with the traffic.
        let turnIsNear = ideal > old && toNext.map { $0 <= 250 } ?? false
        if abs(ideal - old) >= Self.step, turnIsNear || steady && now.timeIntervalSince(changedAt) >= Self.hold {
            value = ideal
            changedAt = now
        }
        return value ?? ideal
    }
}

public struct MapPlan: Equatable, Sendable {
    public let frame: MapFrame
    /// What the glass shows at this moment.
    public let now: [MapCell]
    /// What the ride needs next, soonest first. May belong to another frame, after a turn.
    public let soon: [MapCell]
}

/// Looks ahead along the ride and lists the pictures it will need.
public struct MapPlanner: Sendable {
    /// The Band's glass, and where on it the rider sits.
    public static let glass = SIMD2(212.0, 520.0), rider = SIMD2(106.0, 371.0)
    /// Pictures of one plan.
    static let most = 12
    /// Pixels between two looks along the way, and how far to look.
    private static let stride = 16.0, reach = 1536.0
    /// Up to this angle between travel and "up" the map stays as it is.
    static let keep = 75.0

    private var zoom = MapZoom()
    private var turn: Int?
    private var turnedAt = Date.distantPast
    public init(_ look: BandLook = BandLook()) {
        zoom.offset = look.zoom.offset
        zoom.isAutomatic = look.autoZoom
    }

    private struct Look { let flat: SIMD2<Double>; let heading: Double; let meters: Double }

    public mutating func plan(_ rider: MapRider, route: MapRoute?, now: Date) -> MapPlan {
        func ahead(_ z: Int) -> ([Look], [Double]) {
            let looks = Self.looks(rider, route, pixel: MapFrame(zoom: z, turn: 0).metersPerPixel(at: rider.coord.lat))
            return (looks, looks.map(\.heading))
        }
        var (looks, headings) = ahead(zoom.value ?? zoom.ideal(speed: rider.speed, toNext: rider.toNext))
        let first = Self.turn(current: turn, headings[...])
        if first != turn { turnedAt = now }
        turn = first
        let steady = now.timeIntervalSince(turnedAt) > 8 && Self.turn(current: first, headings.dropFirst(5)) == first
        let old = zoom.value
        let z = zoom.update(speed: rider.speed, toNext: rider.toNext, steady: steady, now: now)
        if z != old { (looks, headings) = ahead(z) }
        let frame = MapFrame(zoom: z, turn: first)
        let shown = Self.visible(frame, looks[0].flat)
        var soon: [MapCell] = []
        var seen = Set(shown)
        var up = first, close = z
        for (i, look) in looks.enumerated().dropFirst() {
            up = Self.turn(current: up, headings[i...])
            // The zoom will change on the way to the turn as well.
            if let toNext = rider.toNext, look.meters < toNext {
                let later = zoom.ideal(speed: rider.speed, toNext: toNext - look.meters)
                if abs(later - close) >= MapZoom.step { close = later }
            }
            for cell in Self.visible(MapFrame(zoom: close, turn: up), look.flat) where seen.insert(cell).inserted {
                guard shown.count + soon.count < Self.most else { return MapPlan(frame: frame, now: shown, soon: soon) }
                soon.append(cell)
            }
        }
        return MapPlan(frame: frame, now: shown, soon: soon)
    }

    private static func looks(_ rider: MapRider, _ route: MapRoute?, pixel: Double) -> [Look] {
        if let along = rider.along, let route = route?.route {
            let end = min(reach * pixel, max(route.length - along, 0))
            return Swift.stride(from: 0, through: end, by: stride * pixel).map { m in
                Look(flat: MapFrame.flat(route.position(at: along + m).0), heading: heading(route, along + m), meters: m)
            }
        }
        // Nobody knows where the ride goes: look a little way straight ahead.
        return Swift.stride(from: 0, through: 256 * pixel, by: stride * pixel).map { m in
            Look(flat: MapFrame.flat(Geo.move(rider.coord, bearing: rider.heading, meters: m)), heading: rider.heading, meters: m)
        }
    }
    /// The way the road runs around `m`, without the jitter of single points.
    static func heading(_ route: Route, _ m: Double) -> Double {
        let at = min(max(m, 0), route.length)
        let from = max(min(at - 5, route.length - 20), 0)
        return Geo.bearing(route.position(at: from).0, route.position(at: min(from + 20, route.length)).0)
    }

    /// Which of the eight directions should point up. `headings`: now, then along the way.
    static func turn(current: Int?, _ headings: ArraySlice<Double>) -> Int {
        func gap(_ t: Int, _ heading: Double) -> Double { Geo.headingGap(heading, Double(t) * 45) }
        guard let heading = headings.first else { return current ?? 0 }
        // Turning the map costs a full set of pictures. Keep it through a short zigzag,
        // and while the road does not stay sideways for long.
        if let current, let back = headings.prefix(6).firstIndex(where: { gap(current, $0) <= keep }),
           headings[back...].prefix(20).contains(where: { gap(current, $0) <= 40 }) { return current }
        // The direction that serves longest.
        var worst = (0..<8).map { gap($0, heading) }
        for h in headings.dropFirst() {
            let next = worst.indices.map { max(worst[$0], gap($0, h)) }
            guard next.contains(where: { $0 <= keep }) else { break }
            worst = next
        }
        return worst.indices.min { worst[$0] < worst[$1] } ?? 0
    }

    private static func visible(_ frame: MapFrame, _ flat: SIMD2<Double>) -> [MapCell] {
        let side = Double(MapCell.side)
        let low = ((frame.point(flat) - rider) / side).rounded(.down)
        let high = ((frame.point(flat) - rider + glass - 1) / side).rounded(.down)
        var out: [MapCell] = []
        for row in Int(low.y)...Int(high.y) {
            for column in Int(low.x)...Int(high.x) { out.append(MapCell(frame: frame, column: column, row: row)) }
        }
        return out
    }
}
