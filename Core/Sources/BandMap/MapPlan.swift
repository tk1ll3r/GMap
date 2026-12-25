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
    /// Of the names, and on which pictures.
    private var turn: (value: Int, up: Int)?
    private var stretch: (route: UUID, leg: Int)?
    private let window: MapWindow
    public init(_ look: BandLook = BandLook(), window: MapWindow = .standard) {
        zoom = MapZoom(look.zoom, isAutomatic: look.autoZoom)
        self.window = window
    }

    /// `looking`: where the rider has pulled the map to with a finger.
    public mutating func plan(_ rider: MapRider, route: MapRoute?, looking: MapSpot? = nil) -> MapPlan {
        // Another map would take this one away from under the finger.
        if looking == nil {
            zoom.update(speed: rider.speed)
            follow(rider, route)
        }
        var leg = route.flatMap { $0.id == stretch?.route ? stretch?.leg : nil }
        let frame = frame(leg.flatMap { route?.legs[$0] }), pixel = frame.metersPerPixel(at: rider.coord.lat)
        let looks = Self.looks(rider, route, frame, pixel), here = looks[0]
        let turn = Self.turn(self.turn?.up == frame.up ? self.turn?.value : nil, leg.flatMap { route?.legs[$0] }, frame, here)
        self.turn = (turn, frame.up)

        let window = window, tilt = Double(window.tilt)
        func cells(_ frame: MapFrame, _ turn: Int, _ at: SIMD2<Double>, _ heading: Double, room: Double = 0) -> [MapCell] {
            Outline(frame.point(at), heading: heading - Double(frame.up) / 10, window: window, room: room).cells(frame, turn: turn)
        }
        let glass = cells(frame, turn, here.flat, here.heading - tilt)
        // The page speaks of the glass itself, turned or not.
        let now = looking.map { cells(frame, turn, $0.flat, $0.heading, room: Self.grasp) } ?? glass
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
        if rider.along == nil { for sway in [-Self.sway, Self.sway] { add(cells(frame, turn, here.flat, here.heading - tilt + sway)) } }
        let first = max(rider.speed * Self.ahead / pixel, Self.margin)
        var last = (look: here, frame: frame, turn: turn), isNear = true, near = Int.max
        for look in looks.dropFirst() where now.count + soon.count < Self.most {
            if isNear, look.pixels > first {
                isNear = false
                near = soon.count
                soon += renamed
                renamed = []
                // A stop may be long. What lies around it is worth more than what lies far ahead.
                if rider.speed < 1 { add(cells(frame, turn, here.flat, here.heading - tilt, room: Self.margin)) }
            }
            // Through a bend the glass sweeps over pictures that are neither on it before nor after.
            let bend = Geo.normalize(look.heading - last.look.heading + 180) - 180, parts = max(Int((abs(bend) / 12).rounded(.up)), 1)
            let turn = Self.turn(last.turn, leg.flatMap { route?.legs[$0] }, last.frame, look)
            for part in 1...parts {
                let f = Double(part) / Double(parts)
                add(cells(last.frame, turn, last.look.flat + (look.flat - last.look.flat) * f, last.look.heading + bend * f - tilt))
            }
            let before = last.look
            last = (look, last.frame, turn)
            // Here the pictures of the next stretch take over.
            if let route, let along = look.along, let old = leg, case let next = route.leg(at: along), next > old {
                leg = next
                last.frame = self.frame(route.legs[next])
                last.turn = Self.turn(nil, route.legs[next], last.frame, look)
                for at in [before.flat, look.flat] { add(cells(last.frame, last.turn, at, look.heading - tilt)) }
            }
        }
        soon = Array((soon + renamed).prefix(max(Self.most - now.count, 0)))
        return MapPlan(frame: frame, now: now, soon: soon, near: min(near, soon.count))
    }

    /// Finds the stretch whose pictures the glass shows. Off the route they go on, until there is another one.
    private mutating func follow(_ rider: MapRider, _ route: MapRoute?) {
        if stretch?.route != route?.id { stretch = nil }
        guard let route, let along = rider.along else { return }
        let next = route.leg(at: along)
        // GPS may go back and forth over the place where one takes over from the other.
        if let old = stretch?.leg, next == old - 1, along > route.legs[old].from - 25 { return }
        stretch = (route.id, next)
    }
    private func frame(_ leg: Leg?) -> MapFrame {
        guard let leg, leg.straight != nil else { return MapFrame(zoom: zoom.value) }
        return MapFrame(zoom: zoom.value, up: leg.up - window.tilt * 10, middle: leg.middle)
    }
    private static func turn(_ current: Int?, _ leg: Leg?, _ frame: MapFrame, _ look: Look) -> Int {
        guard let along = look.along, let leg else { return turn(current, look.heading - Double(frame.up) / 10) }
        return (leg.turn(at: along) + (leg.up - frame.up) / 450) & 7
    }

    /// `flat`: on the world square. `along`: metres from the start of the route.
    private struct Look { let flat: SIMD2<Double>; let heading: Double; let pixels: Double; let along: Double? }
    /// Here first, then along the way.
    private static func looks(_ rider: MapRider, _ route: MapRoute?, _ frame: MapFrame, _ pixel: Double) -> [Look] {
        if let along = rider.along, let map = route {
            // Always from the same places of the route, and nearly the same whatever the speed: else a picture ahead would be asked for
            // now with its names one way round, now the other, and the Band would hang it up anew every second.
            let step = stride * frame.metersPerPixel(at: map.route.points[0].lat), speed = (rider.speed / 4).rounded() * 4
            let first = ((along / step).rounded(.down) + 1) * step, last = min(along + reach * pixel, map.route.length)
            return [Look(flat: MapFrame.flat(rider.coord), heading: map.heading(at: along, speed: rider.speed), pixels: 0, along: along)]
                + Swift.stride(from: first, through: last, by: step).map { m in
                    Look(flat: MapFrame.flat(map.route.position(at: m).0), heading: map.heading(at: m, speed: speed), pixels: (m - along) / pixel, along: m)
                }
        }
        // Nobody knows where the ride goes: look a little way straight ahead.
        let end = min(max(rider.speed * ahead / pixel, margin) + stride, reach / 2)
        return Swift.stride(from: 0, through: end, by: stride).map { d in
            Look(flat: MapFrame.flat(Geo.move(rider.coord, bearing: rider.heading, meters: d * pixel)), heading: rider.heading, pixels: d, along: nil)
        }
    }
    /// Which way the map points for this rider. `later`: metres further on.
    public static func heading(_ rider: MapRider, _ route: MapRoute?, later: Double = 0) -> Double {
        guard let along = rider.along, let route else { return rider.heading }
        return route.heading(at: along + later, speed: rider.speed)
    }
    static func heading(_ route: Route, _ m: Double, speed: Double = 0) -> Double { route.way(at: m, speed: speed) }
    /// Which of the eight directions names are written for. `heading`: on the pictures.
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
