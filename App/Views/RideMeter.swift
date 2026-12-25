import MapLibre
import NavCore
import UIKit

/// How smooth the map of a ride was, in numbers: one line for the journal at its end. The old way and the new one are measured alike.
@MainActor
final class RideMeter {
    /// `-frameLog <file>`: every sample goes there after so many seconds, for `testSmoothRide`.
    private static let file = UserDefaults.standard.string(forKey: "frameLog"), trial = 40.0
    /// About ten minutes; longer rides are judged by their beginning.
    private static let most = 30_000
    /// Seconds at the start, while the map flies to the rider.
    private static let flight = 2.0

    private let note: String
    private let battery = RideMeter.charge()
    /// Beats of the display: how many came late, by how many seconds in all, and at worst.
    private var beats = 0, late = 0, hitch = 0.0, longest = 0.0, watched = 0.0
    private var last: (at: CFTimeInterval, next: CFTimeInterval)?
    /// Seconds that MapLibre took for its frames.
    private var frames = 0, work = 0.0, hardest = 0.0
    private var samples: [MotionScore.Frame] = []
    private var ground: (coord: Coord, x: Double, y: Double)?
    var rider: Coord?
    /// How long a GPS fix keeps the main thread busy, from its waking up to its next rest: no frame comes meanwhile.
    private var watcher: CFRunLoopObserver?
    private var woke = 0.0, drew = 0.0, hasFix = false, holds: [Double] = []
    /// The part of it that is the app's own thinking: where on the route, what to say, what to send; and the part of the map's own frame. The rest are the boards.
    private var thinking: [Double] = [], mapping: [Double] = []
    /// Turns that only drew a frame of the map, to compare.
    private var plain = (count: 0, seconds: 0.0)
    private(set) static weak var current: RideMeter?

    init(_ note: String) {
        self.note = note
        Self.current = self
        // The last in line: what SwiftUI and the animations do with the fix counts too.
        watcher = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.afterWaiting, .beforeWaiting]).rawValue, true, .max) { [weak self] _, activity in
            MainActor.assumeIsolated { self?.turn(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), watcher, .commonModes)
    }
    private func turn(_ activity: CFRunLoopActivity) {
        if activity == .afterWaiting { return (woke, drew) = (CACurrentMediaTime(), work) }
        let held = CACurrentMediaTime() - woke
        if hasFix, woke > 0 {
            holds.append(held)
            mapping.append(work - drew)
        } else if woke > 0, work > drew { plain = (plain.count + 1, plain.seconds + held) }
        hasFix = false
    }
    /// A new place of the rider has just come to the map.
    func fixed() { hasFix = true }
    func thought(_ seconds: Double) { thinking.append(seconds) }

    func tick(_ link: CADisplayLink) {
        if Self.file != nil, watched > Self.trial { finish() }
        if let last {
            let over = link.timestamp - last.next
            watched += link.timestamp - last.at
            beats += 1
            if over > 0.004 {
                late += 1
                hitch += over
                longest = max(longest, over)
            }
        }
        last = (link.timestamp, link.targetTimestamp)
    }
    /// The display rests, or the app is not on it.
    func pause() { last = nil }

    func drawn(_ seconds: Double) {
        frames += 1
        work += seconds
        hardest = max(hardest, seconds)
    }

    /// Where the map stands. `arrow`: the one on the glass; without it the rider is a part of the map.
    func sample(_ map: MLNMapView, y: Double, arrow: CGPoint?, at time: CFTimeInterval) {
        guard watched > Self.flight, samples.count < Self.most else { return }
        let middle = CGPoint(x: (map.contentInset.left + map.bounds.width - map.contentInset.right) / 2, y: y)
        let c = map.convert(middle, toCoordinateFrom: map), here = Coord(c.latitude, c.longitude)
        let point = max(map.metersPerPoint(atLatitude: here.lat), 0.001)
        // Step by step, because the map may come closer meanwhile.
        let way = ground.map { Geo.offset($0.coord, here) } ?? (x: 0, y: 0)
        let now = (coord: here, x: (ground?.x ?? 0) + way.x / point, y: (ground?.y ?? 0) + way.y / point)
        ground = now
        let spot = arrow ?? rider.map { map.convert($0.cl, toPointTo: map) } ?? middle
        samples.append(.init(time: time, x: now.x, y: now.y, riderX: spot.x - middle.x, riderY: spot.y - middle.y))
    }

    private static func charge() -> Int {
        UIDevice.current.isBatteryMonitoringEnabled = true
        return Int((UIDevice.current.batteryLevel * 100).rounded())
    }
    func finish() {
        guard let watcher else { return }
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), watcher, .commonModes)
        self.watcher = nil
        guard watched > 1 else { return }
        func middle(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] * 1000 }
        let heat = ProcessInfo.processInfo.thermalState.rawValue, samples = samples, file = Self.file
        let start = String(format: "Bản đồ %@: %.0f s, %d nhịp, trễ %d (%.1f ms/s, lâu nhất %.0f ms), vẽ %d khung, mỗi khung %.1f ms, lâu nhất %.0f ms",
                           note, watched, beats, late, hitch / watched * 1000, longest * 1000, frames, work / Double(max(frames, 1)) * 1000, hardest * 1000)
        let hold = holds.isEmpty ? "" : String(format: "mỗi tín hiệu GPS giữ máy %.1f ms, lâu nhất %.0f ms, trong đó tính toán %.1f ms, vẽ bản đồ %.1f ms, nhịp thường %.1f ms; ",
                                               middle(holds), (holds.max() ?? 0) * 1000, middle(thinking), middle(mapping), plain.seconds / Double(max(plain.count, 1)) * 1000)
        let end = hold + "pin \(battery)→\(Self.charge())%, nhiệt \(heat)"
        Task.detached(priority: .utility) {
            let line = "\(start); \(MotionScore(samples).line); \(end)"
            Journal.add(.app, line)
            guard let file else { return }
            let rows = samples.map { String(format: "%.4f,%.3f,%.3f,%.3f,%.3f", $0.time, $0.x, $0.y, $0.riderX, $0.riderY) }
            try? Data(([line] + rows).joined(separator: "\n").utf8).write(to: URL(fileURLWithPath: file))
        }
    }
}
