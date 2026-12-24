import Foundation

/// How evenly a map moves, worked out from where it was in each frame. Counts time, not frames: a slow machine shows fewer of them,
/// but each at its place.
public struct MotionScore: Equatable, Sendable {
    /// Seconds, the ground under the rider's place in points on the screen, and the rider's own place on the screen.
    public struct Frame: Equatable, Sendable {
        public var time: Double, x: Double, y: Double, riderX: Double, riderY: Double
        public init(time: Double, x: Double, y: Double, riderX: Double = 0, riderY: Double = 0) {
            self.time = time; self.x = x; self.y = y; self.riderX = riderX; self.riderY = riderY
        }
    }
    /// Shares of the time in which the map stands, or goes back, although it is on its way.
    public private(set) var still = 0.0, back = 0.0
    /// How much its speed wavers around the mean of a second: 1 is as much as the speed itself.
    public private(set) var waver = 0.0
    /// Points that the rider strays from their usual place on the screen: 95 of 100 moments are nearer.
    public private(set) var stray = 0.0
    /// Seconds between two frames: 95 of 100 are shorter.
    public private(set) var wait = 0.0
    public private(set) var frames = 0

    /// Slower than so many points a second nobody sees whether it moves.
    static let least = 4.0, window = 0.6

    public init(_ all: [Frame]) {
        frames = all.count
        guard all.count > 2 else { return }
        var moving = 0.0, squares = 0.0, low = 0, high = 0
        var strays: [Double] = [], waits: [Double] = []
        for i in 1..<all.count {
            let a = all[i - 1], b = all[i], seconds = b.time - a.time
            guard seconds > 0 else { continue }
            waits.append(seconds)
            while low < i - 1, all[low + 1].time < b.time - Self.window { low += 1 }
            while high < all.count - 1, all[high].time < b.time + Self.window { high += 1 }
            let p = all[low], q = all[high], span = q.time - p.time
            let mean = (x: (q.x - p.x) / span, y: (q.y - p.y) / span), speed = (mean.x * mean.x + mean.y * mean.y).squareRoot()
            let around = all[low...high]
            let (midX, midY) = (around.reduce(0) { $0 + $1.riderX } / Double(around.count), around.reduce(0) { $0 + $1.riderY } / Double(around.count))
            strays.append(((b.riderX - midX) * (b.riderX - midX) + (b.riderY - midY) * (b.riderY - midY)).squareRoot())
            guard speed >= Self.least else { continue }
            // Only what goes the way of the ride: a turn is not a halt.
            let step = ((b.x - a.x) * mean.x + (b.y - a.y) * mean.y) / speed / seconds / speed
            moving += seconds
            if step < -0.1 { back += seconds } else if step < 0.1 { still += seconds }
            squares += (step - 1) * (step - 1) * seconds
        }
        if moving > 0 { (still, back, waver) = (still / moving, back / moving, (squares / moving).squareRoot()) }
        stray = Self.at(0.95, strays)
        wait = Self.at(0.95, waits)
    }
    public static func at(_ share: Double, _ all: [Double]) -> Double {
        all.isEmpty ? 0 : all.sorted()[min(Int(Double(all.count) * share), all.count - 1)]
    }
    public var line: String {
        String(format: "%d khung, đứng %.1f%%, lùi %.1f%%, chòng chành %.2f, mũi tên lệch %.1f điểm, chờ khung %.0f ms", frames, still * 100, back * 100, waver, stray, wait * 1000)
    }
}
