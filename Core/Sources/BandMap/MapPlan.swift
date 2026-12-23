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

/// How close the map is: as the rider likes it in town, further out when fast.
struct MapZoom: Sendable {
    enum Step: Int, Comparable, Sendable {
        case near, middle, far
        static func < (a: Step, b: Step) -> Bool { a.rawValue < b.rawValue }
    }
    /// Zoom in tenths while slow.
    let near: Int
    /// Off: always the same, for riders who want a calm map.
    let isAutomatic: Bool
    private(set) var step = Step.near

    init(_ zoom: BandLook.Zoom = .standard, isAutomatic: Bool = true) {
        near = zoom.near
        self.isAutomatic = isAutomatic
    }
    var value: Int {
        switch step {
        case .near: return near
        case .middle: return near - 10
        case .far: return min(near - 10, max(near - 20, 150))
        }
    }
    /// Metres per second. Between 40 and 60 km/h, and between 65 and 85, the map stays as it is:
    /// town traffic must not make it jump. Every jump costs the Band two dozen new pictures.
    mutating func update(speed: Double) {
        guard isAutomatic else { return }
        let kph = speed * 3.6
        let least: Step = kph > 85 ? .far : kph > 60 ? .middle : .near
        let most: Step = kph < 40 ? .near : kph < 65 ? .middle : .far
        step = min(max(step, least), most)
    }
}

public struct MapPlan: Equatable, Sendable {
    public let frame: MapFrame
    /// What the glass shows at this moment.
    public let now: [MapCell]
    /// What the ride needs next, soonest first.
    public let soon: [MapCell]
    /// So many of `soon` are needed within seconds. The others can wait.
    let near: Int
}

/// Looks ahead along the ride and lists the pictures it will need.
public struct MapPlanner: Sendable {
    /// Pictures of one plan. The page keeps more than these on file.
    static let most = 24
    /// Pixels between two looks along the way, and how far to look.
    private static let stride = 32.0, reach = 1024.0
    /// Seconds of the ride that come before anything else.
    private static let ahead = 12.0
    /// Around the rider, who may stop, turn on the spot or look about.
    private static let sway = 12.0, margin = 96.0
    /// Around the place a finger has pulled the map to.
    private static let grasp = 64.0
    /// Names stay the way they are until the ride has turned this far from them.
    static let keep = 50.0

    private var zoom: MapZoom
    private var turn: Int?
    private let window: MapWindow
    public init(_ look: BandLook = BandLook(), window: MapWindow = .standard) {
        zoom = MapZoom(look.zoom, isAutomatic: look.autoZoom)
        self.window = window
    }

    /// `looking`: where the rider has pulled the map to with a finger.
    public mutating func plan(_ rider: MapRider, route: MapRoute?, looking: MapSpot? = nil) -> MapPlan {
        // Another zoom would take the map away from under the finger.
        if looking == nil { zoom.update(speed: rider.speed) }
        let frame = MapFrame(zoom: zoom.value), pixel = frame.metersPerPixel(at: rider.coord.lat)
        let looks = Self.looks(rider, route, frame, pixel), here = looks[0]
        let turn = Self.turn(self.turn, rider, route, here)
        self.turn = turn

        let window = window, tilt = Double(window.tilt)
        func outline(_ at: SIMD2<Double>, _ heading: Double, room: Double = 0) -> Outline { Outline(at, heading: heading - tilt, window: window, room: room) }
        let glass = outline(here.at, here.heading).cells(frame, turn: turn)
        // The page speaks of the glass itself, turned or not.
        let now = looking.map { Outline(frame.point($0.flat), heading: $0.heading, window: window, room: Self.grasp).cells(frame, turn: turn) } ?? glass
        var soon: [MapCell] = [], seen = Set(now), places = Set(now.map(\.place))
        /// The same places with their names the other way round. They can wait a little.
        var renamed: [MapCell] = []
        func add(_ cells: [MapCell]) {
            for cell in cells where seen.insert(cell).inserted {
                if places.insert(cell.place).inserted { soon.append(cell) } else { renamed.append(cell) }
            }
        }
        add(glass)
        // On a route the map follows the road; without one it follows the compass and the GPS, which waver.
        if rider.along == nil { for sway in [-Self.sway, Self.sway] { add(outline(here.at, here.heading + sway).cells(frame, turn: turn)) } }
        let first = max(rider.speed * Self.ahead / pixel, Self.margin)
        var last = (look: here, turn: turn), isNear = true, near = Int.max
        for look in looks.dropFirst() where now.count + soon.count < Self.most {
            if isNear, look.pixels > first {
                isNear = false
                near = soon.count
                soon += renamed
                renamed = []
                // A stop may be long. What lies around it is worth more than what lies far ahead.
                if rider.speed < 1 { add(outline(here.at, here.heading, room: Self.margin).cells(frame, turn: turn)) }
            }
            // Through a bend the glass sweeps over pictures that are neither on it before nor after.
            let bend = Geo.normalize(look.heading - last.look.heading + 180) - 180, parts = max(Int((abs(bend) / 12).rounded(.up)), 1)
            let turn = Self.turn(last.turn, rider, route, look)
            for part in 1...parts {
                let f = Double(part) / Double(parts)
                add(outline(last.look.at + (look.at - last.look.at) * f, last.look.heading + bend * f).cells(frame, turn: turn))
            }
            last = (look, turn)
        }
        soon = Array((soon + renamed).prefix(max(Self.most - now.count, 0)))
        return MapPlan(frame: frame, now: now, soon: soon, near: min(near, soon.count))
    }

    private static func turn(_ current: Int?, _ rider: MapRider, _ route: MapRoute?, _ look: Look) -> Int {
        guard let along = rider.along, let route else { return turn(current, look.heading) }
        return route.turn(at: along + look.meters)
    }

    private struct Look { let at: SIMD2<Double>; let heading: Double; let pixels: Double; let meters: Double }
    /// Here first, then along the way.
    private static func looks(_ rider: MapRider, _ route: MapRoute?, _ frame: MapFrame, _ pixel: Double) -> [Look] {
        if let along = rider.along, let route = route?.route {
            let end = min(reach, max(route.length - along, 0) / pixel)
            return Swift.stride(from: 0, through: end, by: stride).map { d in
                let m = along + d * pixel
                return Look(at: frame.point(d == 0 ? rider.coord : route.position(at: m).0), heading: heading(route, m, speed: rider.speed), pixels: d, meters: d * pixel)
            }
        }
        // Nobody knows where the ride goes: look a little way straight ahead.
        let end = min(max(rider.speed * ahead / pixel, margin) + stride, reach / 2)
        return Swift.stride(from: 0, through: end, by: stride).map { d in
            Look(at: frame.point(Geo.move(rider.coord, bearing: rider.heading, meters: d * pixel)), heading: rider.heading, pixels: d, meters: d * pixel)
        }
    }
    /// Which way the map points for this rider. `later`: metres further on.
    public static func heading(_ rider: MapRider, _ route: MapRoute?, later: Double = 0) -> Double {
        guard let along = rider.along, let route = route?.route else { return rider.heading }
        return heading(route, along + later, speed: rider.speed)
    }
    /// The way the map points at `m`: a little ahead of the ride, and further the faster it goes.
    /// The stretch also evens out the jitter of single points.
    static func heading(_ route: Route, _ m: Double, speed: Double = 0) -> Double {
        let span = min(min(max(speed * 1.5, 12), 36), route.length)
        let from = min(max(m - span / 3, 0), route.length - span)
        return Geo.bearing(route.position(at: from).0, route.position(at: from + span).0)
    }
    /// Which of the eight directions the names are written for.
    static func turn(_ current: Int?, _ heading: Double, soon: Double? = nil) -> Int {
        func gap(_ t: Int) -> Double { Geo.headingGap(heading, Double(t) * 45) }
        func nearest(_ h: Double) -> Int { Int((h / 45).rounded()) & 7 }
        if let current, gap(current) <= keep { return current }
        if let soon, gap(nearest(soon)) <= keep + 25 { return nearest(soon) }
        return nearest(heading)
    }
}

/// A place on the map and the way that points up there.
public struct MapSpot: Equatable, Sendable {
    let flat: SIMD2<Double>
    let heading: Double
    init(flat: SIMD2<Double>, heading: Double) { self.flat = flat; self.heading = heading }
}
