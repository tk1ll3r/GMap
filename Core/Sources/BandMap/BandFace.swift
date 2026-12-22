import BandLink
import Foundation
import NavCore

/// The words and numbers on the Band during a ride. The phone writes them out; the Band only draws.
public struct BandFace: Equatable, Sendable {
    public var progress: RideProgress?
    public var kph = 0
    public var limit: Int?
    public var speeding = false
    /// Metres to a camera worth showing.
    public var camera: Double?
    public var problem: String?
    /// Length of the whole route.
    public var length = 0.0
    /// Riding without a route: the road under the wheels.
    public var road: String?
    public init() {}

    /// Only what the rider wants to see; the rest is sent as empty, and the page leaves it out.
    public func fields(_ look: BandLook = BandLook(), now: Date = Date(), calendar: Calendar = .current) -> [String: WireValue] {
        func on(_ item: BandLook.Item) -> Bool { look.shown.contains(item) }
        var f: [String: WireValue] = [
            "kph": .int(on(.speed) ? kph : -1), "limit": .int(on(.limit) ? limit ?? 0 : 0), "over": .int(speeding ? 1 : 0),
            "cam": .text(on(.camera) ? camera.map(Say.short) ?? "" : ""), "note": .text(problem ?? ""),
        ]
        var foot = on(.clock) ? [Self.clock(now, calendar)] : []
        if let road {
            f["street"] = .text(String(road.prefix(60)))
            f["act"] = "Đang đi"
        }
        if let p = progress {
            f["turn"] = .text(p.next.turn.rawValue)
            f["dist"] = .text(Say.short(p.toNext))
            let action = p.next.exit.map { "Lối ra thứ \($0)" } ?? p.next.turn.label
            let street = on(.street) ? String(p.next.street.prefix(60)) : ""
            f["street"] = .text(street)
            // Without a name to show, the words say what the arrow means.
            f["act"] = .text(on(.action) || street.isEmpty ? action : "")
            // The word is only needed next to the other clock.
            if on(.eta) { foot.append((on(.clock) ? "đến " : "") + Self.clock(now.addingTimeInterval(p.secondsLeft), calendar)) }
            if on(.time) { foot.append(Say.brief(p.secondsLeft)) }
            if on(.far) { foot.append(Say.short(p.left)) }
            f["done"] = .int(on(.bar) ? Int((min(max(p.along / max(length, 1), 0), 1) * 100).rounded(.down)) : -1)
            let next = on(.steps) ? p.then : nil
            f["then"] = .text(next?.turn.rawValue ?? "")
            f["gap"] = .text(next.map { Say.short($0.at - p.next.at) } ?? "")
        }
        // Two fit on a line; more take turns.
        let page = foot.count > 2 ? Int(now.timeIntervalSince1970 / 5) % ((foot.count + 1) / 2) : 0
        f["foot"] = .text(foot.dropFirst(page * 2).prefix(2).joined(separator: " · "))
        return f
    }
    static func clock(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

/// A moment worth a buzz. Short pulses come ahead of time, long ones mean now.
public enum BandAlert: Equatable, Sendable {
    case turnAhead(String), turnNow(Turn, String)
    case speeding(Int), camera(String), wrongWay
    /// To feel what left and right are like.
    case trial(TurnBuzz.Moment, left: Bool)

    public var title: String {
        switch self {
        case .turnAhead, .turnNow, .trial(.at, _): return "Chỗ rẽ"
        case .trial: return "Báo trước"
        case .speeding: return "Quá tốc độ"
        case .camera: return "Camera"
        case .wrongWay: return "Ngược hướng"
        }
    }
    public var text: String {
        switch self {
        case .turnAhead(let s), .turnNow(_, let s): return s
        case .speeding(let limit): return "Giới hạn \(limit) km/h"
        case .camera(let far): return "Còn \(far)"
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
        case .trial(let moment, let left): f.merge(turn(moment, left: left)) { $1 }
        case .speeding: f["buzz"] = "short"; f["times"] = 3
        case .camera: f["buzz"] = "short"; f["times"] = 1
        case .wrongWay: f["buzz"] = "long"; f["times"] = 3
        }
        return f
    }
}
