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
    public init() {}

    /// Only what the rider wants to see on this face.
    public func words(_ look: BandLook, on face: BandLook.Face, now: Date = Date(), calendar: Calendar = .current) -> BandWords {
        func on(_ item: BandLook.Item) -> Bool { look.shows(item, on: face) }
        var w = BandWords()
        w.kph = on(.speed) ? look.shown(kph) : nil
        w.limit = on(.limit) ? limit : nil
        w.over = speeding
        if on(.camera), let camera {
            // Without the sign of its limit a word has to say what comes.
            w.camera = (cameraLimit == nil ? cameraKind.short + " " : "") + Say.short(camera)
            w.cameraLimit = cameraLimit ?? 0
        }
        if on(.clock) { w.clock = Self.clock(now, calendar) }
        if let p = progress {
            w.turn = p.next.turn.rawValue
            w.distance = Say.short(p.toNext)
            let action = p.next.exit.map { "Lối ra thứ \($0)" } ?? p.next.turn.label
            let street = on(.street) ? String(p.next.street.prefix(60)) : ""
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
        } else { w.street = road.map { $0.isEmpty ? "Đang đi" : String($0.prefix(60)) } ?? "Đang định vị" }
        if let problem {
            w.street = problem
            w.isNote = true
        }
        return w
    }
    /// Words and places of one face, for the page.
    public func fields(_ look: BandLook = BandLook(), on face: BandLook.Face, now: Date = Date(), calendar: Calendar = .current) -> [String: WireValue] {
        let words = words(look, on: face, now: now, calendar: calendar)
        return words.fields(BandLayout(words, look, on: face))
    }
    static func clock(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

/// A moment worth a buzz. Short pulses come ahead of time, long ones mean now.
public enum BandAlert: Equatable, Sendable {
    case turnAhead(String), turnNow(Turn, String)
    case speeding(Int), camera(CameraKind, String), wrongWay
    /// To feel what left and right are like.
    case trial(TurnBuzz.Moment, left: Bool)

    public var title: String {
        switch self {
        case .turnAhead, .turnNow, .trial(.at, _): return "Chỗ rẽ"
        case .trial: return "Báo trước"
        case .speeding: return "Quá tốc độ"
        case .camera(let kind, _): return kind.title
        case .wrongWay: return "Ngược hướng"
        }
    }
    public var text: String {
        switch self {
        case .turnAhead(let s), .turnNow(_, let s): return s
        case .speeding(let limit): return "Giới hạn \(limit) km/h"
        case .camera(_, let far): return "Còn \(far)"
        case .wrongWay: return "Bạn đang đi ngược hướng"
        case .trial(_, let left): return left ? "Rẽ trái" : "Rẽ phải"
        }
    }
    /// Turn alerts need no text on the Band's own page: it shows the turn already.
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
        case .speeding: f["buzz"] = "short"; f["times"] = 3
        case .camera: f["buzz"] = "short"; f["times"] = 1; f["calm"] = 1
        case .wrongWay: f["buzz"] = "long"; f["times"] = 3
        }
        return f
    }
}
