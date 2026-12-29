import Foundation

/// What the rider is told while there is no next turn to show: what the app is really waiting for.
public enum RideNote: Equatable, Sendable {
    /// No place yet, or one too vague to put on a road; by how many metres it may be wrong.
    case gps(Double?)
    /// The iPhone gives this app only a rough place.
    case rough
    /// Beside the route or on the way to its start: metres to it, and the street it runs along.
    case away(Double, String)
    case searching
    /// The arm has asked for the way, and it is not there yet.
    case asking
    /// No new route yet: no network, or the server is busy. The next try comes by itself.
    case failed

    public var title: String {
        switch self {
        case .gps: return "Đang chờ GPS"
        case .rough: return "Cần vị trí chính xác"
        case .away(_, let street): return street.isEmpty ? "Đi ra tuyến đường" : "Đi ra \(street)"
        case .searching: return "Đang tìm đường mới"
        case .asking: return "Đang tìm đường"
        case .failed: return "Chưa tìm được đường mới"
        }
    }
    public var detail: String {
        switch self {
        case .gps(let error?): return "Vị trí còn sai khoảng \(Say.short(error))"
        case .gps: return "Ra chỗ thoáng nếu đợi lâu"
        case .rough: return "Bật Vị trí chính xác cho GNavi trong Cài đặt"
        case .away(let meters, _): return "Tuyến cách bạn \(Say.short(meters))"
        case .searching, .asking: return ""
        case .failed: return "Sẽ tự thử lại, bạn cứ đi tiếp"
        }
    }
    /// The one number worth large letters.
    public var distance: String? { if case .away(let meters, _) = self { return Say.short(meters) } else { return nil } }
    /// One short line for the Band.
    public var brief: String {
        switch self {
        case .away(let meters, _): return "Cách tuyến \(Say.short(meters))"
        case .rough: return "Bật Vị trí chính xác"
        case .failed: return "Chưa có đường mới"
        default: return title
        }
    }
}

/// How long the last turn stays on screen after the rider was last seen on the route.
public struct TurnMemory: Sendable {
    /// Seconds: a wide junction or a short bridge is over by then. With a vague GPS the route is still the best guess for longer, as in a tunnel.
    static let lasts = 4.0, vagueLasts = 60.0
    private var seen: Date?
    private var inARow = 0
    public init() {}

    public mutating func onRoute(_ now: Date) {
        seen = now
        inARow += 1
    }
    /// Whether the turn may still be shown. `isVague`: the GPS cannot tell where the rider is.
    public mutating func away(_ now: Date, isVague: Bool = false) -> Bool {
        inARow = 0
        return seen.map { now.timeIntervalSince($0) <= (isVague ? Self.vagueLasts : Self.lasts) } ?? false
    }
    /// Several fixes in a row on the route: the rider has come back to it, not only crossed it.
    public var isBack: Bool { inARow >= 3 }
}
