import Foundation

/// Keeps our page on the Band while no ride is on, so that a shake of the wrist is enough for the HUD: only an open page feels it.
///
/// The rider may put it away at any time. It then stays away until the vehicle moves, and each time a little longer.
public struct BandStandby: Equatable, Sendable {
    private enum Place: Equatable, Sendable {
        case nowhere
        case opening(Date, tries: Int)
        /// When it was opened, or last heard.
        case there(Date)
        case gone(Date)
        /// Asked to close; comes again then.
        case closing(until: Date)
    }
    private var place = Place.nowhere
    /// How often it has come back by itself since the rider last wanted it.
    private var returns = 0
    /// Seconds for an answer, and tries.
    private static let answer = 8.0, tries = 3
    /// Seconds the rider has the glass for something else, while moving.
    private static let pauses = [20.0, 120, 300, 600]
    /// Seconds the Band gets to clear the old page away, and until it is taken for gone when it does not say goodbye.
    private static let rest = 1.2, goodbye = 4.0

    public init() {}

    /// The Band has been told to open it, and it has not answered yet.
    public var isOpening: Bool { if case .opening = place { return true } else { return isClosing } }
    public var isThere: Bool { if case .there = place { return true } else { return false } }

    /// To be called every second while the link is up. `wanted`: a shake would be of use now. `isOpen`: the page has just spoken.
    /// True: open the page.
    public mutating func update(_ now: Date, wanted: Bool, isOpen: Bool, isMoving: Bool) -> Bool {
        guard wanted else {
            (place, returns) = (.nowhere, 0)
            return false
        }
        switch place {
        case .nowhere:
            if isOpen { place = .there(now) } else { return open(now, 1) }
        case .opening(let since, let tries):
            guard now.timeIntervalSince(since) >= Self.answer else { return false }
            if tries < Self.tries { return open(now, tries + 1) }
            place = .gone(now)
        case .closing(let until): return now >= until && open(now, 1)
        // Without a goodbye it may still be there behind the dark glass, or not.
        case .there(let since), .gone(let since):
            guard isMoving, now.timeIntervalSince(since) >= Self.pauses[min(returns, Self.pauses.count - 1)] else { return false }
            returns += 1
            return open(now, 1)
        }
        return false
    }
    private mutating func open(_ now: Date, _ tries: Int) -> Bool {
        place = .opening(now, tries: tries)
        return true
    }
    private var isClosing: Bool { if case .closing = place { return true } else { return false } }
    public mutating func heard(_ now: Date) { if place != .nowhere, !isClosing { place = .there(now) } }
    public mutating func left(_ now: Date) {
        if isClosing { place = .closing(until: now.addingTimeInterval(Self.rest)) } else if place != .nowhere { place = .gone(now) }
    }
    /// The page has been told to close itself, and a fresh one is wanted.
    public mutating func close(_ now: Date) { if place != .nowhere { place = .closing(until: now.addingTimeInterval(Self.goodbye)) } }
    /// The rider has the app in hand: worth opening the page again even if it was put away.
    public mutating func renew() {
        returns = 0
        if case .gone = place { place = .nowhere }
    }
}
