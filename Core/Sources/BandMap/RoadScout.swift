import Foundation
import NavCore

/// Follows the road under a rider without a route: which street it is, which limit holds, and what lies ahead.
/// It only decides; whoever owns it fetches the squares of the map and asks about the limits.
public struct RoadScout: Sendable {
    /// What is needed to go on.
    public struct Wants: Equatable, Sendable {
        public var tiles: Set<VectorTile.Place> = []
        /// A stretch of road to ask about: `SpeedRules.request(stretch:)`. The answer goes to `learn`.
        public var stretch: [Coord]?
    }
    /// Metres of road ahead that are looked at.
    public static let sight = 1200.0

    /// nil until it is known, empty on a road without a name.
    public private(set) var street: String?
    public private(set) var limit: SpeedSection?
    /// The road ahead, from where it was last looked up.
    public private(set) var track: Track?
    /// Where on it the rider is.
    public private(set) var along = 0.0

    private var trail: [Coord] = []
    private var lookedAt = Date.distantPast
    private var known: Set<VectorTile.Place> = []
    private var net: RoadNet?
    private var stretch: Stretch?
    private var asked: (at: Date, coord: Coord, street: String?)?
    private var failedAt: Date?
    private var watch = RoadWatch()
    private var things: (cameras: PlaceStore, signs: RoadSignStore)
    private var vehicle: Vehicle
    /// Fixes in a row beside the stretch whose limits are known, and those with no named street near.
    private var beside = 0, nameless = 0
    /// Without the map: cameras in the way the rider goes.
    private var cone = CameraWatch()
    private var coneNext: Ahead?

    public init(cameras: PlaceStore, signs: RoadSignStore, vehicle: Vehicle) {
        things = (cameras, signs)
        self.vehicle = vehicle
    }
    public mutating func change(cameras: PlaceStore, signs: RoadSignStore, vehicle: Vehicle, now: Date) {
        if vehicle != self.vehicle { (stretch, limit, asked) = (nil, nil, nil) }
        things = (cameras, signs)
        self.vehicle = vehicle
        if let track { watch.follow(track, cameras: cameras, signs: signs, vehicle: vehicle, now: now) }
    }

    /// `tiles`: the squares that are there. Returns what else is wanted.
    public mutating func update(_ fix: Fix, tiles: [VectorTile.Place: VectorTile]) -> Wants {
        var wants = Wants(tiles: [VectorTile.Place(at: fix.coord)])
        guard fix.accuracy <= 45 else { return wants }
        // Standing still says nothing about the direction: everything stays as it is.
        guard let course = fix.course, let speed = fix.speed, speed >= 1.5 else { return wants }
        wants.tiles.insert(VectorTile.Place(at: Geo.move(fix.coord, bearing: course, meters: Self.sight)))
        if let last = trail.last {
            let step = Geo.distance(last, fix.coord)
            // After a gap the old places say nothing about this road.
            if step > 200 { trail = [] }
            if step >= 8 { trail = Array((trail + [fix.coord]).suffix(8)) }
        } else { trail = [fix.coord] }

        let tile = tiles[VectorTile.Place(at: fix.coord)]
        if let found = tile?.street(at: fix.coord, heading: course) { (street, nameless) = (found, 0) } else if tile != nil {
            nameless += 1
            // One bad place beside a street says nothing. Several in a row are an alley without a name.
            if nameless >= 4 { street = "" }
        }
        look(fix, course, tiles)
        if let track, track.length < Self.sight - 50, let end = track.points.last {
            // It may only end where the known part of the map does.
            wants.tiles.insert(VectorTile.Place(at: end))
        }
        coneNext = track == nil ? CameraWatch.next(fix, cameras: things.cameras).map { Ahead(.camera($0.camera), meters: $0.meters, id: $0.camera.id) } : nil
        read(fix, course, hasMap: tile != nil)
        wants.stretch = question(fix)
        return wants
    }

    /// Finds the road ahead again when the rider has left it, when its end comes nearer, or once in a while.
    private mutating func look(_ fix: Fix, _ course: Double, _ tiles: [VectorTile.Place: VectorTile]) {
        let there = Set(tiles.keys)
        if net == nil || there != known {
            known = there
            net = there.isEmpty ? nil : RoadNet(tiles, around: fix.coord)
            lookedAt = .distantPast
        }
        let spot = track?.nearest(fix.coord, course: course)
        let fits = spot.map { $0.away <= max(18, fix.accuracy * 1.2) && Geo.headingGap($0.bearing, course) <= 50 } ?? false
        if fits, let spot { along = spot.along }
        let seconds = fix.time.timeIntervalSince(lookedAt), left = (track?.length ?? 0) - along
        guard seconds < 0 || !fits && seconds >= 1 || left < Self.sight * 0.6 && seconds >= 3 || seconds >= 8 else { return }
        lookedAt = fix.time
        let places = trail.last == fix.coord ? trail : trail + [fix.coord]
        guard let found = net?.ahead(places, heading: course, meters: Self.sight) else {
            if !fits { track = nil; along = 0 }
            return
        }
        track = found
        along = 0
        watch.follow(found, cameras: things.cameras, signs: things.signs, vehicle: vehicle, now: fix.time)
        post()
    }
    /// Brings the posted limits of the known stretch onto the road ahead.
    private mutating func post() {
        guard let track else { return }
        let posts = stretch.map { s in
            s.posts.compactMap { post in
                track.nearest(s.track.position(at: post.at)).flatMap { $0.away <= 15 && $0.along > 1 && $0.along < track.length - 1 ? (post.limit, $0.along) : nil }
            }
        } ?? []
        watch.limits(posts)
    }

    /// The limit here, and the street's name where there is no map.
    private mutating func read(_ fix: Fix, _ course: Double, hasMap: Bool) {
        guard let stretch, let spot = stretch.track.nearest(fix.coord, course: course) else { return limit = nil }
        // Beyond its end the last limit still counts for a while, as long as the street is the same.
        let isPast = spot.along >= stretch.track.length - 2 && spot.away <= 400 && (!hasMap || asked?.street == street)
        if Geo.headingGap(spot.bearing, course) <= 60, spot.away <= max(25, fix.accuracy * 1.2) || isPast {
            beside = 0
            limit = stretch.limit(at: spot.along) ?? (isPast ? stretch.sections.last : nil)
            if !hasMap, let name = stretch.name(at: spot.along) { street = name }
        } else {
            beside += 1
            // One bad fix changes nothing.
            if beside >= 3 { limit = nil }
        }
    }
    /// Seldom, because each question goes to a public server: on another road, or when the known stretch comes to its end.
    private mutating func question(_ fix: Fix) -> [Coord]? {
        guard fix.accuracy <= 30, trail.count >= 2 || track != nil else { return nil }
        if let failedAt, fix.time.timeIntervalSince(failedAt) < 30 { return nil }
        let onward = track.map { $0.part(from: along, to: min(along + 950, $0.length), step: 12) } ?? []
        if let asked {
            let seconds = fix.time.timeIntervalSince(asked.at), far = Geo.distance(asked.coord, fix.coord)
            let isNew = stretch == nil || beside >= 2
            var ends = false
            if let stretch, let spot = stretch.track.nearest(fix.coord), let end = onward.last {
                // Only when there is more to learn than what is known already.
                let left = stretch.track.length - spot.along
                ends = left < 350 && Geo.distance(end, stretch.track.points[stretch.track.points.count - 1]) > 200
            }
            guard isNew && seconds >= 8 || ends && seconds >= 20 || track == nil && seconds >= 20 && far >= 400 else { return nil }
        }
        let past = trail.suffix(4).filter { Geo.distance($0, fix.coord) > 6 }
        let all = onward.isEmpty ? past + [fix.coord] : past + onward
        guard all.count >= 2, Track(all).length >= 25 else { return nil }
        asked = (fix.time, fix.coord, street)
        return all
    }
    /// The answer to the last question; nil when there was none.
    public mutating func learn(_ found: Stretch?, now: Date) {
        guard let found else { return failedAt = now }
        failedAt = nil
        stretch = found
        beside = 0
        post()
    }

    /// What lies ahead, nearest first.
    public func ahead(_ topics: Set<RoadTopic>) -> [Ahead] {
        guard track != nil else { return coneNext.map { topics.contains(.camera) ? [$0] : [] } ?? [] }
        return watch.ahead(along, topics: topics)
    }
    /// What has to be said now; nil most of the time.
    public mutating func say(_ fix: Fix, _ topics: Set<RoadTopic>) -> String? {
        if track == nil {
            guard topics.contains(.camera), let hit = cone.ahead(fix, cameras: things.cameras), hit.announce else { return nil }
            return hit.0.spoken
        }
        if let words = watch.say(along, speed: fix.speed ?? 0, limit: limit?.limit, topics: topics, now: fix.time) { return words }
        return topics.contains(.limit) ? watch.enters(limit, now: fix.time) : nil
    }
}
