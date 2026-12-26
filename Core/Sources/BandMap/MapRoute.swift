import Foundation
import NavCore

/// The route as the map draws it.
public struct MapRoute: Sendable {
    public let route: Route
    let id = UUID()
    /// Pixels: the route itself, and with its pale edge.
    static let core: Float = 12.5, width: Float = 17
    /// The same points as the route's, on the flat world square.
    let points: [SIMD2<Double>]
    /// Never empty, in the order of the ride.
    let legs: [Leg]

    /// `isTurned`: straight stretches get pictures that are turned already.
    /// `last`: the route before this one. Where both run along the same road the Band need not get other pictures of it.
    public init(_ route: Route, isTurned: Bool = true, after last: MapRoute? = nil) {
        self.route = route
        points = route.points.map(MapFrame.flat)
        legs = Leg.all(route, isTurned: isTurned, known: last?.legs ?? [])
    }
    func leg(at meters: Double) -> Int { max((legs.firstIndex { $0.from > meters } ?? legs.count) - 1, 0) }
    /// Which way the map points at `meters`: along a straight stretch always the same.
    func heading(at meters: Double, speed: Double = 0) -> Double { straight(at: meters) ?? route.way(at: meters, speed: speed) }
    func straight(at meters: Double) -> Double? {
        // The pictures of a stretch take over a little after it has begun.
        for leg in legs[leg(at: meters)...].prefix(2) where leg.straight?.contains(meters) ?? false { return Double(leg.up) / 10 }
        return nil
    }
}

/// A stretch of the route with pictures of its own.
struct Leg: Sendable {
    /// Metres from the start of the route: where its pictures take over, and where the road runs straight.
    let from: Double, straight: ClosedRange<Double>?
    /// The way of the straight road in tenths of a degree, and a place in the middle of it, on the world square.
    let up: Int, middle: SIMD2<Double>
    /// Which way names are read, every `pace` metres. Worked out once: a guess that changes on the way there
    /// would have the same pictures drawn and sent again.
    private let turns: [UInt8]

    /// Metres. A shorter stretch is not worth new pictures. On a longer one the road stays so near a straight line that the glass
    /// mostly lies on one column of pictures. Chosen on six routes through Ho Chi Minh City: from 200 m on one of them needed
    /// 1.8 times the pictures it needs with north up, from 250 m all together need 0.88 times as much.
    private static let pace = 10.0, least = 250.0, most = 3000.0, drift = 20.0
    /// Degrees between the road and the line.
    private static let bend = 12.0
    /// By then the map has come out of the turn, still on the old pictures.
    private static let rest = 10.0
    /// Metres. When the next straight stretch begins so soon, names wait for its pictures instead of being turned on the old ones.
    private static let soon = 80.0

    /// As many `turn` × 45° anticlockwise as names need on pictures with the way of this stretch up.
    func turn(at meters: Double) -> Int { Int(turns[min(max(Int((meters - from) / Self.pace), 0), turns.count - 1)]) }

    static func all(_ route: Route, isTurned: Bool, known: [Leg] = []) -> [Leg] {
        let headings = stride(from: 0, through: route.length, by: pace).map { route.way(at: $0) }
        var lines: [(first: Int, last: Int, line: Line)] = []
        if isTurned {
            // In metres, near enough: only stretches of a few kilometres are measured.
            let grow = 40_075_016.686 * cos((route.points.first?.lat ?? 0) * .pi / 180)
            let places = headings.indices.map { MapFrame.flat(route.position(at: Double($0) * pace).0) * grow }
            func line(_ range: ClosedRange<Int>) -> Line? {
                let line = Line(places[range])
                return range.allSatisfy { line.away(places[$0]) < drift && Geo.headingGap(headings[$0], line.way) < bend } ? line : nil
            }
            let least = Int(least / pace), most = Int(most / pace)
            var i = 0
            while i + least < headings.count {
                guard var found = line(i...(i + least)) else { i += 1; continue }
                var last = i + least
                while last + 1 < headings.count, last - i < most, let longer = line(i...(last + 1)) { found = longer; last += 1 }
                // A former stretch that runs along here too: its line was the best one for a longer piece, so allow a little more.
                let before = known.first { leg in
                    guard leg.straight != nil else { return false }
                    let line = Line(middle: leg.middle * grow, way: Double(leg.up) / 10)
                    return (i...last).allSatisfy { line.away(places[$0]) < drift + 5 && Geo.headingGap(headings[$0], line.way) < bend + 3 }
                }
                lines.append((i, last, before.map { Line(middle: $0.middle, way: Double($0.up) / 10) } ?? Line(middle: found.middle / grow, way: found.way)))
                i = last
            }
        }
        /// From picture to picture the names turn only after a real turn.
        func turns(_ range: ClosedRange<Int>, _ way: Double) -> [UInt8] {
            var turn: Int?
            return range.map { i in
                // Straight to what will be right after a bend, instead of turning twice in it.
                let now = MapPlanner.turn(turn, headings[i] - way, soon: headings[min(i + 6, headings.count - 1)] - way)
                turn = now
                return UInt8(now)
            }
        }
        let end = headings.count - 1
        guard !lines.isEmpty else { return [Leg(from: 0, straight: nil, up: 0, middle: .zero, turns: turns(0...end, 0))] }
        return lines.indices.map { k in
            let (first, last, line) = lines[k], up = Int((line.way * 10).rounded())
            // What comes before the first straight stretch is shown on its pictures, what comes after any on those just used.
            let from = k == 0 ? 0 : Double(first) * pace + rest, next = k + 1 < lines.count ? lines[k + 1].first : nil
            let until = next.map { Double($0 - last) * pace <= soon ? last : min($0 + 3, end) } ?? end
            return Leg(from: from, straight: Double(first) * pace...Double(last) * pace, up: up, middle: line.middle,
                       turns: turns(Int(from / pace)...max(until, Int(from / pace)), Double(up) / 10))
        }
    }

    /// The straight line that fits some places best.
    private struct Line {
        let middle: SIMD2<Double>, way: Double
        private let along: SIMD2<Double>
        init(middle: SIMD2<Double>, way: Double) {
            self.middle = middle
            self.way = way
            along = SIMD2(sin(way * .pi / 180), -cos(way * .pi / 180))
        }
        init(_ places: ArraySlice<SIMD2<Double>>) {
            let middle = places.reduce(.zero, +) / Double(places.count), whole = places.last! - places.first!
            let a = whole / max((whole * whole).sum().squareRoot(), 0.001)
            var square = 0.0, slope = 0.0
            for p in places {
                let d = p - middle, t = (d * a).sum()
                square += t * t
                slope += t * (d.y * a.x - d.x * a.y)
            }
            self.init(middle: middle, way: Geo.normalize((atan2(a.x, -a.y) + atan(slope / max(square, 0.001))) * 180 / .pi))
        }
        func away(_ p: SIMD2<Double>) -> Double { let d = p - middle; return abs(d.y * along.x - d.x * along.y) }
    }
}
