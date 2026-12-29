import Foundation

/// What two shakes of the wrist do. The same shake means something else while the Band waits, under the HUD and on a ride.
public struct ShakePlan: Codable, Equatable, Sendable {
    public enum Moment: CaseIterable, Sendable { case waiting, hud, ride }
    /// Nothing here can spoil a ride: whoever shakes by accident hears or sees something else, but never loses the way.
    public enum Deed: String, Codable, Sendable {
        case nothing, hud, roam, home, work
        case hudOff
        /// Reads out again what comes next.
        case recap
        case voice
        /// Map or words on the Band.
        case face
    }
    /// How hard the wrist has to be shaken.
    public enum Force: String, Codable, CaseIterable, Sendable {
        case light, medium, strong
        /// On top of gravity, in tenths of a g.
        public var jolt: Int { switch self { case .light: return 6; case .medium: return 8; case .strong: return 13 } }
        public var title: String { switch self { case .light: return "Nhẹ"; case .medium: return "Vừa"; case .strong: return "Mạnh" } }
    }
    public var isOn = false
    public var waiting = Deed.hud, hud = Deed.nothing, ride = Deed.nothing
    public var force = Force.medium

    public init(isOn: Bool = false) { self.isOn = isOn }
    /// Whatever is missing, or comes from a later version, stays as it is at first.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decode(T.self, forKey: key) { value = v } }
        read(.isOn, &isOn); read(.force, &force)
        read(.waiting, &waiting); read(.hud, &hud); read(.ride, &ride)
        for moment in Moment.allCases where !moment.deeds.contains(self[moment]) { self[moment] = ShakePlan()[moment] }
    }
    public subscript(moment: Moment) -> Deed {
        get { switch moment { case .waiting: return waiting; case .hud: return hud; case .ride: return ride } }
        set { switch moment { case .waiting: waiting = newValue; case .hud: hud = newValue; case .ride: ride = newValue } }
    }
}

extension ShakePlan.Moment {
    public var title: String {
        switch self { case .waiting: return "Vòng đang chờ"; case .hud: return "HUD đang bật"; case .ride: return "Đang đi" }
    }
    /// What can be chosen for it.
    public var deeds: [ShakePlan.Deed] {
        switch self {
        case .waiting: return [.hud, .roam, .home, .work, .nothing]
        case .hud: return [.nothing, .hudOff, .recap, .voice, .home, .work]
        case .ride: return [.nothing, .recap, .voice, .face]
        }
    }
}

extension ShakePlan.Deed {
    public var title: String {
        switch self {
        case .nothing: return "Không làm gì"
        case .hud: return "Bật HUD"
        case .roam: return "Mở bản đồ, không cần tuyến"
        case .home: return "Dẫn đường về nhà"
        case .work: return "Dẫn đường tới cơ quan"
        case .hudOff: return "Tắt HUD"
        case .recap: return "Đọc lại chỉ dẫn"
        case .voice: return "Bật, tắt giọng đọc"
        case .face: return "Đổi bản đồ và chữ"
        }
    }
    public func title(at moment: ShakePlan.Moment) -> String { self == .recap && moment == .hud ? "Đọc tên đường và biển phía trước" : title }
    /// On the page that waits: what a shake is good for, and that it has been felt.
    public var hint: String {
        switch self {
        case .hud: return "Lắc hai cái để bật HUD"
        case .roam: return "Lắc hai cái để mở bản đồ"
        case .home: return "Lắc hai cái để về nhà"
        case .work: return "Lắc hai cái để tới cơ quan"
        default: return ""
        }
    }
    public var busy: String {
        switch self {
        case .hud: return "Đang bật HUD…"
        case .roam: return "Đang mở bản đồ…"
        case .home, .work: return "Đang tìm đường…"
        default: return ""
        }
    }
}

/// On the way the road shakes the arm, too, and the hands belong on the handlebar: a shake only counts while standing, or nearly so.
public struct ShakeGate: Equatable, Sendable {
    /// km/h. Between the two it stays as it was, so that a queue does not switch it on and off.
    static let opens = 5.0, shuts = 10.0
    public private(set) var isOpen = false
    public init() {}
    /// `speed`: metres per second, nil when the GPS does not know.
    public mutating func update(_ speed: Double?) {
        guard let speed else { return }
        isOpen = speed * 3.6 <= (isOpen ? Self.shuts : Self.opens)
    }
}

/// What is said when the rider asks to hear it again.
public enum Recap {
    /// On the route: the next turn, and what is left after it.
    public static func words(_ p: RideProgress) -> String {
        var text = p.toNext < 30 ? p.next.text : "Sau \(Say.distance(p.toNext)), \(Say.lower(p.next.text))"
        if let then = p.then, then.at - p.next.at < 80 { text += ", rồi \(Say.lower(then.text))" }
        return text + (p.next.turn == .arrive ? "." : ". Còn \(Say.distance(p.left)), \(Say.duration(p.secondsLeft)).")
    }
    /// Without one: the road under the wheels, its limit, and the next thing on it.
    public static func words(street: String?, limit: Int?, ahead: [Ahead]) -> String {
        let here = [street.flatMap { $0.isEmpty ? nil : $0 }, limit.map { "giới hạn \($0)" }].compactMap { $0 }.joined(separator: ", ")
        let parts = [here, ahead.first?.spoken ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? "Chưa thấy biển báo nào phía trước." : parts.map { $0.prefix(1).uppercased() + $0.dropFirst() + "." }.joined(separator: " ")
    }
}
