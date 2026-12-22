import BandLink
import Foundation
import NavCore

/// What the rider has chosen for the Band: what it shows, how the map looks, when it buzzes, how bright it is.
public struct BandLook: Codable, Equatable, Sendable {
    /// What the page may show besides the arrow and the distance to the turn.
    public enum Item: String, Codable, CaseIterable, Sendable { case street, action, speed, limit, camera, clock, eta, time, far, bar, steps }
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

    public var shown: Set<Item> = [.street, .speed, .limit, .camera, .eta, .far, .bar]
    /// Off: large letters only, nothing to load.
    public var map = true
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
    public var cameras = true
    public var cameraMeters = 500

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
        read(.shown, &shown); read(.map, &map); read(.names, &names); read(.sharpness, &sharpness); read(.zoom, &zoom); read(.autoZoom, &autoZoom)
        read(.paper, &paper); read(.mark, &mark); read(.route, &route); read(.arrow, &arrow); read(.scroll, &scroll)
        read(.buzz, &buzz); read(.before, &before); read(.at, &at); read(.beforePulses, &beforePulses)
        read(.leftPulses, &leftPulses); read(.rightPulses, &rightPulses); read(.speeding, &speeding); read(.margin, &margin)
        read(.cameras, &cameras); read(.cameraMeters, &cameraMeters); read(.saving, &saving); read(.wake, &wake)
        brightness = try? c.decode(Int.self, forKey: .brightness)
    }

    /// What the page has to know by itself; everything else is decided on the phone.
    public var fields: [String: WireValue] {
        ["mark": .text(mark.rawValue), "scroll": .int(scroll ? 1 : 0), "light": .int(brightness.map { min(max($0, 5), 100) } ?? 0),
         "rest": .int(saving == .rest ? 1 : 0)]
    }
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
