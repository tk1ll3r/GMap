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
    public init() {}

    public func fields(now: Date = Date(), calendar: Calendar = .current) -> [String: WireValue] {
        var f: [String: WireValue] = [
            "kph": .int(kph), "limit": .int(limit ?? 0), "over": .int(speeding ? 1 : 0),
            "cam": .text(camera.map(Say.short) ?? ""), "note": .text(problem ?? ""),
        ]
        guard let p = progress else { return f }
        f["turn"] = .text(p.next.turn.rawValue)
        f["dist"] = .text(Say.short(p.toNext))
        f["act"] = .text(p.next.exit.map { "Lối ra thứ \($0)" } ?? p.next.turn.label)
        f["street"] = .text(String(p.next.street.prefix(60)))
        f["left"] = .text(Say.short(p.left))
        f["time"] = .text(Say.brief(p.secondsLeft))
        f["eta"] = .text(Self.clock(now.addingTimeInterval(p.secondsLeft), calendar))
        f["done"] = .int(Int((min(max(p.along / max(length, 1), 0), 1) * 100).rounded(.down)))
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

    public var title: String {
        switch self {
        case .turnAhead, .turnNow: return "Chỗ rẽ"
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
        }
    }
    /// Turn alerts need no text on the Band's own page: it shows the turn already.
    public var fields: [String: WireValue] {
        var f: [String: WireValue] = ["title": .text(title), "text": .text(text)]
        switch self {
        case .turnAhead: f = ["buzz": "short", "times": 2]
        case .turnNow(let turn, _): f = ["buzz": "long", "times": .int(turn.isLeft ? 1 : 2)]
        case .speeding: f["buzz"] = "short"; f["times"] = 3
        case .camera: f["buzz"] = "short"; f["times"] = 1
        case .wrongWay: f["buzz"] = "long"; f["times"] = 3
        }
        return f
    }
}
