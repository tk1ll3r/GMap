import BandLink
import Foundation
import NavCore

/// The words and numbers on the Band during a ride. The phone writes them out; the Band only draws.
public struct BandFace: Equatable, Sendable {
    public var progress: RideProgress?
    public var kph = 0
    public var limit: Int?
    public var speeding = false
    /// Metres to a camera worth showing, and the limit it watches over.
    public var camera: Double?
    public var cameraLimit: Int?
    public var cameraKind = CameraKind.other
    public var problem: String?
    /// Length of the whole route.
    public var length = 0.0
    /// Riding without a route: the road under the wheels.
    public var road: String?
    /// With a route, but no turn to show yet.
    public var note: RideNote?
    /// Signs and cameras on the road ahead, nearest first.
    public var ahead: [Ahead] = []
    /// Close to the end: the house numbers beside the road, "345 · hẻm 391 phải"; and what is written over the door, "Hẻm 391/31 · số 9".
    public var beside: String?, door: String?
    public init() {}

    /// For pictures of the Band in the app: something of everything, so that each choice can be seen.
    public static let sampleAhead = [Ahead(.sign(.noLeft), meters: 150), Ahead(.camera(Place(id: "sample", kind: .camera, coord: Coord(10.77, 106.70), name: "")), meters: 400),
                                     Ahead(.sign(.noUTurn), meters: 650), Ahead(.sign(.rail), meters: 800), Ahead(.limit(40), meters: 950)]

    /// Only what the rider wants to see on this face.
    /// `pictures`: the page can draw signs; older ones get the nearest thing in words.
    public func words(_ look: BandLook, on face: BandLook.Face, pictures: Bool = true, now: Date = Date(), calendar: Calendar = .current) -> BandWords {
        func on(_ item: BandLook.Item) -> Bool { look.shows(item, on: face) }
        var w = BandWords()
        w.kph = on(.speed) ? look.shown(kph) : nil
        w.limit = on(.limit) ? limit : nil
        w.over = speeding
        if on(.camera), let camera {
            // Pages that cannot draw its picture get a word, or only the sign of its limit.
            if pictures { w.signs = [.init(cameraKind.picture, Say.short(camera))] }
            else { w.camera = (cameraLimit == nil ? cameraKind.short + " " : "") + Say.short(camera) }
            w.cameraLimit = cameraLimit ?? 0
        }
        if on(.clock) { w.clock = Self.clock(now, calendar) }
        if face == .hud {
            let there = ahead.filter { look.topics.contains($0.what.topic) && $0.what.picture != nil }
            (w.camera, w.cameraLimit, w.signs) = ("", 0, [])
            if pictures { w.signs = there.prefix(min(max(look.hudRows, 1), BandLook.mostRows)).map { .init($0.what.picture ?? "", Say.short($0.meters)) } }
            else if let next = there.first { w.camera = next.what.brief + " " + Say.short(next.meters) }
            w.street = on(.street) ? String((road ?? "").prefix(60)) : ""
            if let warning = problem ?? (road == nil ? note?.brief : nil) { (w.street, w.isNote) = (warning, true) }
            return w
        }
        if let p = progress {
            w.turn = p.next.turn.rawValue
            w.distance = Say.short(p.toNext)
            let action = p.next.exit.map { "Lối ra thứ \($0)" } ?? p.next.turn.label
            // On the last street its numbers are worth more than its name. Alleys often have none.
            let name = beside ?? (p.next.street.isEmpty ? door ?? "" : p.next.street)
            let street = on(.street) || beside != nil && on(.action) ? String(name.prefix(60)) : ""
            w.isStill = beside != nil
            // Without a name to show, the words say what the arrow means.
            if street.isEmpty { w.street = on(.street) || on(.action) ? action : "" } else {
                w.street = street
                w.action = on(.action) ? action : ""
            }
            var trip: [String] = []
            if on(.far) { trip.append(Say.short(p.left)) }
            if on(.time) { trip.append(Say.brief(p.secondsLeft)) }
            if on(.eta) { trip.append(Self.clock(now.addingTimeInterval(p.secondsLeft), calendar)) }
            // Two fit on a line; three take turns.
            w.trip = (trip.count > 2 && Int(now.timeIntervalSince1970 / 5) % 2 == 1 ? trip.suffix(2) : trip.prefix(2)).joined(separator: " · ")
            if on(.bar) { w.done = Int((min(max(p.along / max(length, 1), 0), 1) * 100).rounded(.down)) }
            if on(.steps), let next = p.then {
                w.then = next.turn.rawValue
                w.gap = Say.short(next.at - p.next.at)
            }
        } else if let road { w.street = road.isEmpty ? "Đang đi" : String(road.prefix(60)) } else {
            w.street = (note ?? .gps(nil)).brief
            w.isNote = true
        }
        if let problem {
            w.isStill = false
            w.street = problem
            w.isNote = true
        }
        return w
    }
    /// Words and places of one face, for the page.
    public func fields(_ look: BandLook = BandLook(), on face: BandLook.Face, pictures: Bool = true, now: Date = Date(), calendar: Calendar = .current) -> [String: WireValue] {
        let words = words(look, on: face, pictures: pictures, now: now, calendar: calendar)
        return words.fields(BandLayout(words, look, on: face))
    }
    static func clock(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

extension Ahead.What {
    /// Limits that the Band has a picture of.
    static let limits = [5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 90, 100, 110, 120]
    /// Its sign: a file in watch/src/common/sign, drawn by scripts/art/make_band_icons.py.
    public var picture: String? {
        switch self {
        case .camera(let place): return place.camera.picture
        case .limit(let limit): return Self.limits.contains(limit) ? "limit\(limit)" : nil
        case .sign(let kind): return kind.rawValue
        }
    }
    public static var pictures: [String] { ["camera", "cameraRed", "cameraAI"] + limits.map { "limit\($0)" } + RoadSign.Kind.allCases.map(\.rawValue) }
    /// A word or two, where there is no picture.
    var brief: String {
        switch self {
        case .camera(let place): return place.camera.short
        case .limit(let limit): return "Tối đa \(limit)"
        case .sign(.onlyLeft): return "Chỉ rẽ trái"
        case .sign(.onlyRight): return "Chỉ rẽ phải"
        case .sign(.onlyStraight): return "Chỉ đi thẳng"
        case .sign(.rail): return "Đường sắt"
        case .sign(let kind): return kind.title
        }
    }
}

extension CameraKind {
    /// Its sign: a file in watch/src/common/sign.
    public var picture: String { switch self { case .red: return "cameraRed"; case .ai: return "cameraAI"; case .speed, .other: return "camera" } }
}

/// A moment worth a buzz. Short pulses come ahead of time, long ones mean now.
public enum BandAlert: Equatable, Sendable {
    case turnAhead(String), turnNow(Turn, String)
    case speeding(Int), camera(CameraKind, String), wrongWay
    /// Close to a camera and still too fast: what is allowed there, and how far it is.
    case slowDown(Int, String)
    /// A sign on the road ahead, and how far it is.
    case sign(String, String)
    /// To feel what left and right are like.
    case trial(TurnBuzz.Moment, left: Bool)

    public var title: String {
        switch self {
        case .turnAhead, .turnNow, .trial(.at, _): return "Chỗ rẽ"
        case .trial: return "Báo trước"
        case .speeding: return "Quá tốc độ"
        case .camera(let kind, _): return kind.title
        case .slowDown: return "Giảm tốc"
        case .sign(let title, _): return title
        case .wrongWay: return "Ngược hướng"
        }
    }
    public var text: String {
        switch self {
        case .turnAhead(let s), .turnNow(_, let s): return s
        case .speeding(let limit): return "Giới hạn \(limit) km/h"
        case .camera(_, let far), .sign(_, let far): return "Còn \(far)"
        case .slowDown(let limit, let far): return "Camera còn \(far), tối đa \(limit)"
        case .wrongWay: return "Bạn đang đi ngược hướng"
        case .trial(_, let left): return left ? "Rẽ trái" : "Rẽ phải"
        }
    }
    /// Turn alerts need no text on the Band's own page: it shows the turn already. Nor do the signs on the face that has them.
    /// A camera fades in and out a few times where it stands. `pops`: the page can do that; older ones, and faces without cameras, get words.
    public func fields(_ look: BandLook = BandLook(), on face: BandLook.Face, pops: Bool = true) -> [String: WireValue] {
        var f = fields(look)
        switch self {
        case .camera where pops && look.shows(.camera, on: face):
            ["title", "text", "calm"].forEach { f[$0] = nil }
            f["pop"] = 1
        case .camera, .slowDown: break
        default: if face == .hud { ["title", "text", "calm"].forEach { f[$0] = nil } }
        }
        return f
    }
    public func fields(_ look: BandLook = BandLook()) -> [String: WireValue] {
        var f: [String: WireValue] = ["title": .text(title), "text": .text(text)]
        func turn(_ moment: TurnBuzz.Moment, left: Bool) -> [String: WireValue] {
            moment == .before ? ["buzz": "short", "times": .int(look.beforePulses)]
                : ["buzz": "long", "times": .int(left ? look.leftPulses : look.rightPulses)]
        }
        switch self {
        case .turnAhead: f = turn(.before, left: false)
        case .turnNow(let way, _): f = turn(.at, left: way.isLeft)
        case .trial(let moment, let left):
            f.merge(turn(moment, left: left)) { $1 }
            f["calm"] = 1
        case .speeding, .slowDown: f["buzz"] = "short"; f["times"] = 3
        // Not to be taken for the one before a turn.
        case .camera: f["buzz"] = "short"; f["times"] = 2; f["calm"] = 1
        case .sign: f["buzz"] = "short"; f["times"] = 1; f["calm"] = 1
        case .wrongWay: f["buzz"] = "long"; f["times"] = 3
        }
        return f
    }
}
