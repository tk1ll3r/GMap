import BandLink
import Foundation
import NavCore

/// What the rider has chosen for the Band: what it shows, how the map looks, when it buzzes, how bright it is.
public struct BandLook: Codable, Equatable, Sendable {
    /// The Band has three faces: large letters, the map with a panel below it, and the one for riding without a route:
    /// the limit, the speed, and the signs and cameras ahead.
    public enum Face: String, Codable, CaseIterable, Sendable {
        case text, map, hud
        /// What it may show besides the arrow and the distance to the turn.
        public var items: [Item] {
            self == .hud ? [.limit, .speed, .camera, .bans, .hazards, .street, .clock]
                : [.street, .action, .speed, .limit, .camera, .clock, .eta, .time, .far, .bar, .steps]
        }
    }
    /// `bans`: signs that forbid a turn. `hazards`: level crossings and speed bumps.
    public enum Item: String, Codable, CaseIterable, Sendable {
        case street, action, speed, limit, camera, clock, eta, time, far, bar, steps, bans, hazards
        /// What it tells about the road ahead.
        public var topic: RoadTopic? {
            switch self { case .limit: return .limit; case .camera: return .camera; case .bans: return .turn; case .hazards: return .hazard; default: return nil }
        }
    }
    /// What stands on top of the face for riding without a route: the sign with the limit, or the speed.
    public enum HudStyle: String, Codable, CaseIterable, Sendable { case sign, speed }
    /// These share one line.
    static let tripItems: Set<Item> = [.eta, .time, .far]
    /// How the Band is read: upright like a watch, or across the wrist while the hand is on the handlebar.
    public enum Wrist: String, Codable, CaseIterable, Sendable {
        case upright, left, right
        /// Degrees by which everything is turned on the glass, so that up points along the forearm to the hand.
        public var tilt: Int { switch self { case .upright: return 0; case .left: return 90; case .right: return -90 } }
    }
    /// How the rider has moved and resized a piece: pixels of the Band, and percent.
    public struct Tune: Codable, Equatable, Sendable {
        public var x = 0, y = 0, size = 100
        public init(x: Int = 0, y: Int = 0, size: Int = 100) { self.x = x; self.y = y; self.size = size }
    }
    /// How fine the pictures are. Coarser ones arrive sooner.
    public enum Sharpness: String, Codable, CaseIterable, Sendable {
        case economy, medium, balanced, sharp
        /// Pixels along the side of a picture; the Band stretches it to 256.
        public var side: Int { switch self { case .economy: return 128; case .medium: return 160; case .balanced: return 192; case .sharp: return 256 } }
    }
    public enum Zoom: String, Codable, CaseIterable, Sendable {
        case wide, standard, close
        /// Tenths of a zoom level, at town speed.
        var near: Int { switch self { case .wide: return 160; case .standard: return 166; case .close: return 172 } }
    }
    /// The colours of the map under the route.
    public enum Paper: String, Codable, CaseIterable, Sendable { case dark, light, plain }
    public enum Mark: String, Codable, CaseIterable, Sendable { case arrow, bike, car, dot }
    public enum Paint: String, Codable, CaseIterable, Sendable {
        case blue, green, purple, orange, white, yellow
        public var hex: UInt32 {
            switch self {
            case .blue: return 0x1e73e8
            case .green: return 0x21c063
            case .purple: return 0xa862ff
            case .orange: return 0xff8a1f
            case .white: return 0xffffff
            case .yellow: return 0xffd52e
            }
        }
    }
    /// Colours that tell the route from the streets, and the arrows from the route.
    public static let routePaints: [Paint] = [.blue, .green, .purple, .orange], arrowPaints: [Paint] = [.white, .yellow]

    public var onText: Set<Item> = [.street, .action, .speed, .limit, .camera, .clock, .eta, .far, .bar]
    public var onMap: Set<Item> = [.street, .speed, .limit, .camera, .clock]
    public var onHud = Set(Face.hud.items)
    public var hudStyle = HudStyle.sign
    /// So many signs and cameras ahead, the nearest first.
    public var hudRows = 3
    public static let mostRows = 3
    /// What the rider wants to be told about on the road ahead.
    public var topics: Set<RoadTopic> { Set(onHud.compactMap(\.topic)) }
    /// Off: large letters only, nothing to load.
    public var map = true
    /// The map only near turns, large letters in between.
    public var nearTurns = false
    /// Where the map goes away and where it comes back, in metres before a turn. Its pictures set out earlier.
    public static let farTurn = 1000.0, nearTurn = 500.0, comingTurn = 700.0
    public var wrist = Wrist.upright
    private var tunes: [String: Tune] = [:]
    private func key(_ part: BandLayout.Part, _ face: Face) -> String {
        face.rawValue + (face == .hud && hudStyle != .sign ? "-" + hudStyle.rawValue : "") + (wrist == .upright ? "." : ".wide.") + part.rawValue
    }
    public func tune(_ part: BandLayout.Part, on face: Face) -> Tune { tunes[key(part, face)] ?? Tune() }
    public mutating func tune(_ part: BandLayout.Part, on face: Face, to tune: Tune) { tunes[key(part, face)] = tune == Tune() ? nil : tune }
    public func isTuned(_ face: Face) -> Bool { BandLayout.Part.allCases.contains { tune($0, on: face) != Tune() } }
    public mutating func untune(_ face: Face) { BandLayout.Part.allCases.forEach { tune($0, on: face, to: Tune()) } }
    private static func items(_ face: Face) -> WritableKeyPath<BandLook, Set<Item>> { switch face { case .text: return \.onText; case .map: return \.onMap; case .hud: return \.onHud } }
    public func shows(_ item: Item, on face: Face) -> Bool { self[keyPath: Self.items(face)].contains(item) }
    public mutating func show(_ item: Item, on face: Face, _ on: Bool) {
        if on { self[keyPath: Self.items(face)].insert(item) } else { self[keyPath: Self.items(face)].remove(item) }
    }
    /// Street names on the map itself.
    public var names = true
    /// Coarser pictures blur the letters.
    public var canWrite: Bool { sharpness.side >= 192 }
    public var sharpness = Sharpness.sharp
    public var zoom = Zoom.standard
    /// Further out when fast.
    public var autoZoom = true
    public var paper = Paper.dark
    public var mark = Mark.arrow
    public var route = Paint.blue
    public var arrow = Paint.white
    /// Long street names run through instead of being cut off.
    public var scroll = true

    public var buzz = true
    /// Metres before the turn; 0 for none.
    public var before = 200
    public var at = 50
    public var beforePulses = 1
    public var leftPulses = 2
    public var rightPulses = 2
    public var speeding = true
    /// km/h above the limit.
    public var margin = 3
    /// km/h that the Band shows more than the GPS says: speedometers do so too.
    public var trim = 0
    public func shown(_ kph: Int) -> Int { kph < 3 ? 0 : max(kph + trim, 0) }
    public var cameras = true
    public var cameraMeters = 500
    /// A buzz for the signs ahead on a ride without a route. In town there is one at every other corner.
    public var signs = false

    /// Percent; nil leaves it to the Band.
    public var brightness: Int?
    public enum Saving: String, Codable, CaseIterable, Sendable {
        /// Dark between turns: dimmed, or off until the wrist is raised.
        case none, dim, rest
    }
    public var saving = Saving.none
    /// Bright again this many metres before the turn.
    public var wake = 200

    public init() {}

    /// A setting added later, or one that has become unreadable, must not throw the others away.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decode(T.self, forKey: key) { value = v } }
        // Up to 1.0.4 both faces showed the same.
        if let old = try? decoder.container(keyedBy: Old.self).decode(Set<Item>.self, forKey: .shown), old != [.street, .speed, .limit, .camera, .eta, .far, .bar] {
            onText = old
            onMap = old
        }
        read(.onHud, &onHud); read(.hudStyle, &hudStyle); read(.hudRows, &hudRows)
        read(.onText, &onText); read(.onMap, &onMap); read(.nearTurns, &nearTurns); read(.wrist, &wrist); read(.tunes, &tunes); read(.trim, &trim)
        read(.map, &map); read(.names, &names); read(.sharpness, &sharpness); read(.zoom, &zoom); read(.autoZoom, &autoZoom)
        read(.paper, &paper); read(.mark, &mark); read(.route, &route); read(.arrow, &arrow); read(.scroll, &scroll)
        read(.buzz, &buzz); read(.before, &before); read(.at, &at); read(.beforePulses, &beforePulses)
        read(.leftPulses, &leftPulses); read(.rightPulses, &rightPulses); read(.speeding, &speeding); read(.margin, &margin)
        read(.cameras, &cameras); read(.cameraMeters, &cameraMeters); read(.signs, &signs); read(.saving, &saving); read(.wake, &wake)
        brightness = try? c.decode(Int.self, forKey: .brightness)
    }

    private enum Old: String, CodingKey { case shown }

    /// What the page has to know by itself; everything else is decided on the phone.
    public var fields: [String: WireValue] {
        ["mark": .text(mark.rawValue), "light": .int(brightness.map { min(max($0, 5), 100) } ?? 0),
         "rest": .int(saving == .rest ? 1 : 0)]
    }
}

/// Which face the Band shows. When the rider wants the map only near turns, large letters stand in between.
public struct FaceWatch: Sendable {
    private var toNext: Double?
    private var isFar = false
    public init() {}

    /// Metres to the next turn; nil when nobody knows what comes next, and then the map is of more use.
    public mutating func update(toNext: Double?) {
        self.toNext = toNext
        guard let toNext else { return isFar = false }
        if toNext > BandLook.farTurn { isFar = true } else if toNext <= BandLook.nearTurn { isFar = false }
    }
    public func wantsMap(_ look: BandLook) -> Bool { look.map && !(look.nearTurns && isFar) }
    /// Its pictures set out before it is shown.
    public func wantsPictures(_ look: BandLook) -> Bool { wantsMap(look) || look.map && toNext ?? 0 <= BandLook.comingTurn }
}

/// Buzzes before a turn and at it, once each, at the distances the rider chose.
public struct TurnBuzz: Sendable {
    public enum Moment: Equatable, Sendable { case before, at }
    private var turn = -1.0
    private var told: Moment?
    public init() {}

    public mutating func update(_ p: RideProgress, look: BandLook) -> Moment? {
        guard look.buzz else { return nil }
        if p.next.at != turn {
            turn = p.next.at
            told = nil
            // The next turn follows at once: its early buzz would run into the one just felt.
            if p.toNext < Double(look.before) * 0.6 { told = .before }
        }
        guard ![.depart, .straight].contains(p.next.turn) else { return nil }
        if told != .at, p.toNext <= Double(look.at) {
            told = .at
            return .at
        }
        if told == nil, look.before > 0, p.toNext <= Double(look.before) {
            told = .before
            return .before
        }
        return nil
    }
}

/// One alert for every camera and sign on the road ahead, at the distances the rider chose; and one more for those who come to a camera too fast.
public struct AheadBuzz: Sendable {
    /// Metres before a sign.
    static let sign = 200.0
    /// Metres before a camera where there is still time to brake.
    static let brake = 200.0
    private var told: [String] = [], slowed: [String] = []
    public init() {}

    /// `kph`, `limit`: how fast the rider is, and may be here. A camera may have a limit of its own.
    public mutating func update(_ ahead: [Ahead], look: BandLook, kph: Int = 0, limit: Int? = nil) -> BandAlert? {
        if look.cameras, look.speeding, let next = ahead.first(where: { $0.what.topic == .camera }), next.meters > 40, next.meters <= Self.brake,
           !slowed.contains(next.id), case .camera(let place) = next.what, let most = Int(place.detail) ?? limit, kph > most + look.margin {
            slowed = slowed.suffix(30) + [next.id]
            told = told.suffix(30) + [next.id]
            return .slowDown(most, Say.short(next.meters))
        }
        for thing in ahead where thing.meters > 40 && !told.contains(thing.id) {
            let alert: BandAlert
            switch thing.what {
            case .camera(let place):
                guard look.cameras, thing.meters <= Double(look.cameraMeters) else { continue }
                alert = .camera(place.camera, Say.short(thing.meters))
            case .sign(let kind):
                guard look.signs, thing.meters <= Self.sign else { continue }
                alert = .sign(kind.title, Say.short(thing.meters))
            case .limit: continue
            }
            told = told.suffix(30) + [thing.id]
            return alert
        }
        return nil
    }
}

/// Whether the Band should be bright now. Dark stretches between turns save its battery.
public struct BandLight: Sendable {
    /// Seconds of light after an alert.
    static let after = 10.0
    private var litUntil = Date.distantPast
    private var near = true
    public init() {}

    public mutating func alerted(_ now: Date) { litUntil = max(litUntil, now.addingTimeInterval(Self.after)) }
    /// `toNext` nil: nobody knows what comes next, so stay bright.
    public mutating func isBright(_ look: BandLook, toNext: Double?, problem: Bool, now: Date) -> Bool {
        guard look.saving != .none else { return true }
        // A little further to go dark than to light up: GPS wavers.
        near = toNext.map { $0 <= Double(look.wake) * (near ? 1.15 : 1) } ?? true
        return near || problem || now < litUntil
    }
}
