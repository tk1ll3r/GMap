import MapLibre
import NavCore
import UIKit

/// Moves the map under the rider in every frame of a ride. Between two GPS fixes nothing stands still,
/// and the arrow keeps its place on the glass instead of running ahead of the map.
@MainActor
final class RideCamera: NSObject {
    /// From wherever the map was before, MapLibre itself flies to the ride.
    private static let flight = 0.9
    /// Degrees per second from which on a turn is drawn with twice as many frames.
    private static let quick = 5.0

    private weak var map: MLNMapView?
    private var link: CADisplayLink?
    private var meter: RideMeter?
    private var motion = RideMotion()
    private var place: RideMotion.Place?
    private let arrow = UIImageView(image: RiderArrow.picture)
    /// The arrow leans back. Right on the map its tip would be behind the map and out of sight, and the compass with it.
    private lazy var pane: UIView = {
        let pane = UIView()
        pane.isUserInteractionEnabled = false
        pane.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pane.addSubview(arrow)
        return pane
    }()
    /// How far down the screen the arrow is to stand: above the panel, whose height changes.
    var standing = 0.0
    /// That, and how far the map leans. Both change at once, the camera gets there without a jerk.
    private var goal = Pose(), shown = Pose()
    private struct Pose { var y = 0.0, pitch = 0.0 }
    private var drawnAt: CFTimeInterval = 0
    /// Until then MapLibre is flying. nil: the map is not tied to the rider.
    private var landsAt: CFTimeInterval?
    /// The arrow on the glass is up: the one on the map has to go. Or the other way round.
    var onArrow: () -> Void = {}
    private(set) var hasArrow = false { didSet { if hasArrow != oldValue { arrow.isHidden = !hasArrow; onArrow() } } }

    // MARK: The ride

    func begin(_ map: MLNMapView, note: String) {
        guard link == nil else { return }
        self.map = map
        arrow.isHidden = true
        pane.frame = map.bounds
        map.addSubview(pane)
        meter = RideMeter(note)
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = Self.rate(60)
        link.add(to: .main, forMode: .common)
        self.link = link
        NotificationCenter.default.addObserver(self, selector: #selector(slept), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }
    func end() {
        guard link != nil else { return }
        letGo()
        link?.invalidate()
        link = nil
        pane.removeFromSuperview()
        NotificationCenter.default.removeObserver(self)
        meter?.finish()
        meter = nil
    }

    /// Ties the map to the rider. `flies`: from the place the map shows now.
    func follow(_ next: RideMotion.Place, on route: Route?, pitch: Double, flies: Bool) {
        guard let map, let link else { return }
        if next != place {
            place = next
            motion.follow(next, on: route)
            meter?.fixed()
        }
        goal = Pose(y: standing, pitch: pitch)
        wake(link)
        guard landsAt == nil else { return }
        shown = goal
        let now = CACurrentMediaTime(), flight = flies ? Self.flight : 0
        landsAt = now + flight
        drawnAt = now + flight
        guard flies, let there = motion.moment(at: Date(timeIntervalSinceNow: flight)) else { return }
        map.setCamera(camera(there), withDuration: flight, animationTimingFunction: CAMediaTimingFunction(name: .easeInEaseOut),
                      edgePadding: edge(map), completionHandler: nil)
    }
    /// Somebody has dragged the map away, or it has something else to show.
    func letGo() {
        guard landsAt != nil else { return }
        landsAt = nil
        place = nil
        motion.stop()
        hasArrow = false
        if let link { link.preferredFrameRateRange = Self.rate(60) }
    }

    // MARK: One frame

    @objc private func tick(_ link: CADisplayLink) {
        guard let map else { return }
        meter?.tick(link)
        // What is worked out now will be on the glass at the next beat.
        let due = link.targetTimestamp
        if let landsAt, due >= landsAt, let now = motion.moment(at: Date(timeIntervalSinceNow: due - CACurrentMediaTime())) {
            let part = 1 - exp(-max(due - drawnAt, 0) / 0.25)
            drawnAt = due
            shown.y += (goal.y - shown.y) * part
            shown.pitch += (goal.pitch - shown.pitch) * part
            let settled = abs(goal.y - shown.y) < 0.3 && abs(goal.pitch - shown.pitch) < 0.1
            if settled { shown = goal }
            map.setCamera(camera(now), withDuration: 0, animationTimingFunction: nil, edgePadding: edge(map), completionHandler: nil)
            put(at: map.convert(now.coord.cl, toPointTo: map), map)
            hasArrow = true
            let rate = now.turning > Self.quick || !settled ? 60 : 30
            if link.preferredFrameRateRange.preferred != Float(rate) { link.preferredFrameRateRange = Self.rate(Float(rate)) }
            if settled, motion.isStill(at: Date(timeIntervalSinceNow: due - CACurrentMediaTime())) {
                // At a red light nothing is drawn again and again.
                link.isPaused = true
                meter?.pause()
            }
        }
        meter?.sample(map, y: standing, arrow: hasArrow ? arrow.center : nil, at: due)
    }
    /// Beats at 60 or 30 a second; what the rider cannot see is not worth the battery.
    private static func rate(_ preferred: Float) -> CAFrameRateRange { CAFrameRateRange(minimum: 24, maximum: 60, preferred: preferred) }
    private func wake(_ link: CADisplayLink) {
        guard link.isPaused else { return }
        link.isPaused = false
        meter?.pause()
    }
    /// Nothing is drawn in the background, which is no fault of the map.
    @objc private func slept() { meter?.pause() }

    private func camera(_ m: RideMotion.Moment) -> MLNMapCamera {
        MLNMapCamera(lookingAtCenter: m.coord.cl, altitude: Self.altitude(m.speed * 3.6), pitch: shown.pitch, heading: m.heading)
    }
    /// Faster means further ahead: 350 m high in traffic, 900 m on a highway.
    static func altitude(_ kph: Double) -> Double { 350 + min(kph, 100) * 5.5 }
    /// Room at the top that puts the middle of what is left at the height of the arrow. The map adds the room its cards take.
    private func edge(_ map: MLNMapView) -> UIEdgeInsets {
        UIEdgeInsets(top: 2 * shown.y - map.bounds.height + map.contentInset.bottom - map.contentInset.top, left: 0, bottom: 0, right: 0)
    }
    /// Lies flat on the leaning map. MapLibre looks at it from one and a half times the height of the screen.
    private func put(at spot: CGPoint, _ map: MLNMapView) {
        arrow.center = spot
        var seen = CATransform3DIdentity
        seen.m34 = -1 / (1.5 * max(map.bounds.height, 1))
        arrow.layer.transform = CATransform3DRotate(seen, shown.pitch * .pi / 180, 1, 0, 0)
    }

    // MARK: Measuring

    /// The rider as a part of the map, when there is no arrow on the glass.
    var drawnRider: Coord? {
        didSet {
            meter?.rider = drawnRider
            if drawnRider != nil, drawnRider != oldValue { meter?.fixed() }
        }
    }
    func drawn(encoding: Double, rendering: Double) { meter?.drawn(encoding + rendering) }
}

enum RiderArrow {
    static let picture = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { _ in
        let p = UIBezierPath()
        p.move(to: CGPoint(x: 20, y: 3))
        p.addLine(to: CGPoint(x: 34, y: 35))
        p.addLine(to: CGPoint(x: 20, y: 27))
        p.addLine(to: CGPoint(x: 6, y: 35))
        p.close()
        p.lineJoinStyle = .round
        p.lineWidth = 5
        UIColor.white.setStroke()
        p.stroke()
        UIColor.systemBlue.setFill()
        p.fill()
    }
}
