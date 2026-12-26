import Foundation

/// A route on offer.
public struct RouteChoice: Equatable, Sendable {
    public let route: Route
    /// What it was asked for with. A ride on it goes on with the same wishes when it needs another route.
    public let question: RouteChoices.Question
    /// The first answer for its style; the others are what else the server had to offer.
    public let isBest: Bool
    /// Found on this phone, not by the server.
    public let isOwn: Bool
    /// May lead over roads that are closed to motorbikes: nothing else was found.
    public let isDoubtful: Bool
    /// What tells it from the others on offer: the street it has to itself for longest, and the longest stretch of its own, in metres along it.
    public fileprivate(set) var via = ""
    public fileprivate(set) var stretch: ClosedRange<Double>
    /// The middle of that stretch: where its time stands on the map.
    public var label: Coord { route.position(at: (stretch.lowerBound + stretch.upperBound) / 2).0 }
    public var style: RoadStyle { question.options.style }

    public init(_ route: Route, _ question: RouteChoices.Question, isBest: Bool = true, isOwn: Bool = false, isDoubtful: Bool = false) {
        self.route = route
        self.question = question
        (self.isBest, self.isOwn, self.isDoubtful) = (isBest, isOwn, isDoubtful)
        stretch = 0...route.length
    }
    /// The same choice on a line that begins where the rider is.
    public func on(_ route: Route) -> RouteChoice { RouteChoice(route, question, isBest: isBest, isOwn: isOwn, isDoubtful: isDoubtful) }
}

/// The answers for one trip, and which of them are worth showing.
///
/// Every style asks for itself, and many of the answers are nearly the same road. A rider can choose between few routes that
/// really differ; the limits follow Abraham and others (2010) and Li and others (2020), see docs/routes.md.
public struct RouteChoices: Sendable {
    /// So many at most, and so many next to the route that is being followed.
    public static let most = 5, mostUnderWay = 3
    /// Two routes that share more than this part of the longer one are the same to a rider.
    static let same = 0.8
    /// Nobody takes a road that needs so many times as long as the quickest.
    static let slow = 1.4
    /// A road so many times longer than the straight line may go round a river: worth asking for a ferry.
    static let detour = 1.5
    /// Metres of the way ahead that are left out when the rider wants to get away from it: from, to, and between two places.
    static let ahead = (from: 250.0, to: 2250.0, step: 250.0)

    public struct Question: Equatable, Sendable {
        public let options: RouteOptions
        /// The roads at these places are to be left out.
        public let closed: [Coord]
        /// It leads round the way ahead.
        public var isDetour: Bool { !closed.isEmpty }
        public init(_ options: RouteOptions, closed: [Coord] = []) { self.options = options; self.closed = closed }
    }
    private struct Answer: Sendable { let choice: RouteChoice, mark: Footprint }

    private let wishes: RouteOptions
    private let straight: Double
    private let grid: Footprint.Grid
    private var asked: [Question] = []
    private var answers: [Answer] = []
    /// The route that is being followed, from where the others leave it.
    private var current: (mark: Footprint, seconds: Double, closed: [Coord])?

    /// `places`: start, stops in order, destination.
    public init(_ places: [Coord], _ wishes: RouteOptions) {
        self.wishes = wishes
        straight = zip(places, places.dropFirst()).reduce(0) { $0 + Geo.distance($1.0, $1.1) }
        grid = Footprint.Grid(at: places.first ?? Coord(0, 0), length: straight)
    }
    /// For a rider under way: other roads than those of `route`, from `fork` metres along it.
    public init(_ places: [Coord], _ wishes: RouteOptions, instead route: Route, from fork: Double) {
        self.init(places, wishes)
        // The road to the next stop, or to the door, has to stay open.
        let end = (route.stops.first { $0 > fork } ?? route.length) - 300
        let closed = stride(from: fork + Self.ahead.from, through: min(fork + Self.ahead.to, end), by: Self.ahead.step).map { route.position(at: $0).0 }
        current = (Footprint(route.rest(from: fork), grid), route.secondsLeft(from: fork), closed)
    }

    /// What to ask next for a rider who likes `style`; nil when there is nothing left to ask.
    public func next(_ style: RoadStyle) -> Question? {
        func question(_ style: RoadStyle, _ ferries: RouteOptions.Ferries, closed: [Coord] = []) -> Question {
            var options = wishes
            (options.style, options.ferries) = (style, ferries)
            return Question(options, closed: closed)
        }
        // Whoever wants another road most often wants to get away from the one ahead.
        if let current, !current.closed.isEmpty, !asked.contains(where: \.isDetour) { return question(style, wishes.ferries, closed: current.closed) }
        for style in [style] + RoadStyle.allCases {
            let next = question(style, wishes.ferries)
            if !asked.contains(next) { return next }
        }
        guard current == nil, wishes.ferries == .never, !asked.contains(where: { $0.options.ferries == .fair }), !needsFerry,
              let road = roads.map(\.length).min(), road > straight * Self.detour else { return nil }
        return question(.balanced, .fair)
    }
    /// The answer to it. None at all is one too.
    public mutating func add(_ routes: [Route], for question: Question, isOwn: Bool = false, isDoubtful: Bool = false) {
        asked.append(question)
        answers += routes.enumerated().map { i, route in
            Answer(choice: RouteChoice(route, question, isBest: i == 0, isOwn: isOwn, isDoubtful: isDoubtful), mark: Footprint(Track(route.points), grid))
        }
    }
    private var roads: [Route] { answers.map(\.choice.route).filter { !$0.hasFerry } }
    /// No road goes there.
    public var needsFerry: Bool { !answers.isEmpty && roads.isEmpty }

    /// What to show a rider who likes `style`. Before the ride the best for that style comes first, then the others by their time.
    /// Riders who would rather not take a ferry get one last, and only if it saves time.
    /// `keeping`: the one that has been picked before a ride; under way those the rider sees already, so that nothing moves under their finger.
    public func list(_ style: RoadStyle, keeping: [Route] = []) -> [RouteChoice] {
        /// Ferries stand aside as long as there are roads.
        let isDry = wishes.ferries == .never && !needsFerry
        let able = answers.filter { !isDry || !$0.choice.route.hasFerry }
        guard let quickest = (able.map(\.choice.route.seconds) + [current?.seconds].compactMap { $0 }).min() else { return [] }
        func isSlow(_ a: Answer) -> Bool { a.choice.route.seconds > quickest * Self.slow }

        var kept: [Answer] = []
        let own = able.filter { $0.choice.style == style && !$0.choice.question.isDetour }, detour = able.first { $0.choice.question.isDetour }
        if current == nil {
            // What the rider has asked for stays on offer, however slow it is.
            guard let head = own.first(where: { !isSlow($0) }) ?? own.min(by: { $0.choice.route.seconds < $1.choice.route.seconds }) ?? able.first else { return [] }
            kept = [head] + able.filter { keeping.contains($0.choice.route) && $0.choice.route != head.choice.route }.prefix(1)
        } else {
            kept = keeping.compactMap { route in able.first { $0.choice.route == route } }
            // On a long ride it has most of the way in common with the route it leaves.
            if kept.isEmpty, let detour, !isSlow(detour), let current, detour.mark.shared(with: current.mark) < 0.98 { kept = [detour] }
        }
        let others = able.filter { $0.choice.isBest && $0.choice.style != style } + own + able.filter { !$0.choice.isBest }
        let most = current == nil ? Self.most : Self.mostUnderWay
        for a in others where kept.count < most && !a.choice.question.isDetour && !isSlow(a) {
            let marks = kept.map(\.mark) + [current?.mark].compactMap { $0 }
            if marks.allSatisfy({ a.mark.shared(with: $0) <= Self.same }) { kept.append(a) }
        }
        var list = current == nil ? [kept[0]] + kept.dropFirst().sorted { $0.choice.route.seconds < $1.choice.route.seconds } : kept
        // Of two ferries that take as long the nearer one is the better: a kilometre counts like a minute.
        if isDry, current == nil, let ferry = answers.filter({ $0.choice.route.hasFerry && $0.choice.route.seconds < quickest })
            .min(by: { $0.choice.route.seconds + $0.choice.route.length * 0.06 < $1.choice.route.seconds + $1.choice.route.length * 0.06 }) {
            list = list.prefix(most - 1) + [ferry]
        }
        return list.indices.map { i in
            var choice = list[i].choice
            let others = list.indices.filter { $0 != i }.map { list[$0].mark } + [current?.mark].compactMap { $0 }
            (choice.via, choice.stretch) = list[i].mark.special(choice.route, beside: others)
            return choice
        }
    }
}

extension Route {
    /// Metres along this route, from `here` on, until `other` leaves it for good or for a while. `other` begins at `here`.
    public func parting(from here: Double, with other: Route) -> Double {
        let grid = Footprint.Grid(at: points[0], length: 0), mine = Footprint(rest(from: here), grid)
        return here + Footprint(Track(other.points), grid).first(beside: mine)
    }
}

/// A route as the squares of a grid it runs through, to see how much of it another one shares.
struct Footprint: Sendable {
    struct Grid: Sendable {
        /// Metres. Two roads next to each other count as one up to between one and two of them; far trips need no such care.
        let side: Double
        private let scale: SIMD2<Double>
        init(at place: Coord, length: Double) {
            side = min(max(length / 2000, 15), 100)
            scale = SIMD2(Geo.metersPerDegree * cos(place.lat * .pi / 180), Geo.metersPerDegree) / side
        }
        fileprivate func square(_ c: Coord) -> SIMD2<Int32> {
            let p = SIMD2(c.lon, c.lat) * scale
            return SIMD2(Int32(p.x.rounded(.down)), Int32(p.y.rounded(.down)))
        }
    }
    private let length: Double
    private let grid: Grid
    /// Every `side` metres, and the squares around all of them.
    private let spots: [Coord], squares: Set<SIMD2<Int32>>

    init(_ track: Track, _ grid: Grid) {
        self.grid = grid
        length = track.length
        var spots: [Coord] = [], i = 0
        for m in stride(from: 0, through: track.length, by: grid.side) {
            while i < track.along.count - 2, track.along[i + 1] < m { i += 1 }
            let a = track.points[i], b = track.points[min(i + 1, track.points.count - 1)], span = track.along[min(i + 1, track.along.count - 1)] - track.along[i]
            let part = span > 0 ? (m - track.along[i]) / span : 0
            spots.append(Coord(a.lat + (b.lat - a.lat) * part, a.lon + (b.lon - a.lon) * part))
        }
        self.spots = spots
        var squares: Set<SIMD2<Int32>> = []
        for c in Set(spots.map(grid.square)) {
            for x in Int32(-1)...1 { for y in Int32(-1)...1 { squares.insert(c &+ SIMD2(x, y)) } }
        }
        self.squares = squares
    }
    private func has(_ c: Coord) -> Bool { squares.contains(grid.square(c)) }

    /// The road both have in common, as a part of the longer one.
    func shared(with other: Footprint) -> Double {
        guard !spots.isEmpty, length > 0 else { return 1 }
        return Double(spots.filter(other.has).count) / Double(spots.count) * length / max(length, other.length)
    }
    /// Metres to where it first runs beside the other one.
    func first(beside other: Footprint) -> Double {
        spots.firstIndex { !other.has($0) }.map { max(Double($0) - 1, 0) * grid.side } ?? length
    }
    /// The street of `route` that none of the others has, and the longest stretch of its own in metres.
    /// A route without one is described by its longest street.
    func special(_ route: Route, beside others: [Footprint]) -> (via: String, stretch: ClosedRange<Double>) {
        var metres: [String: Double] = [:], every: [String: Double] = [:], run = 0..<0, longest = 0..<0, step = 0
        for (i, spot) in spots.enumerated() {
            let at = Double(i) * grid.side
            while step + 1 < route.maneuvers.count, route.maneuvers[step + 1].at <= at { step += 1 }
            let street = route.maneuvers[step].street
            every[street, default: 0] += grid.side
            if others.contains(where: { $0.has(spot) }) { run = i + 1..<i + 1; continue }
            metres[street, default: 0] += grid.side
            run = run.lowerBound..<i + 1
            if run.count > longest.count { longest = run }
        }
        func most(_ all: [String: Double]) -> (key: String, value: Double)? { all.filter { !$0.key.isEmpty }.max { ($0.value, $1.key) < ($1.value, $0.key) } }
        let special = most(metres).flatMap { $0.value >= 300 ? $0 : nil } ?? most(every)
        return (special?.key ?? "", longest.isEmpty ? 0...length : Double(longest.lowerBound) * grid.side...min(Double(longest.upperBound) * grid.side, length))
    }
}
