import Foundation

/// Keeps our page on the Band open during a ride and notices when it has gone quiet.
public struct BandPage: Equatable, Sendable {
    public enum Step: Equatable, Sendable { case launch, register, ask }

    /// The page has spoken since it was last opened.
    public private(set) var isOpen = false
    public private(set) var isActive = false
    private var spokeBefore = false
    private var registered = false
    private var registering = false
    private var leftByRider = false
    private var launchedAt = Date.distantPast
    private var heardAt = Date.distantPast
    private var asked = 0
    private var firstAsk = Date.distantPast
    private var lastAsk = Date.distantPast

    public init() {}

    /// nil when the rider has already opened the page.
    public mutating func start(_ now: Date) -> Step? {
        let before = self
        self = BandPage()
        isActive = true
        launchedAt = now
        guard before.isOpen, now.timeIntervalSince(before.heardAt) < 10 else { return .launch }
        heard(before.heardAt)
        return nil
    }
    public mutating func stop() { self = BandPage() }

    public mutating func heard(_ now: Date) {
        isOpen = true
        spokeBefore = true
        leftByRider = false
        heardAt = now
        asked = 0
    }
    /// The rider closed the page or the glass went dark. It comes back for the next turn.
    public mutating func left() {
        isOpen = false
        leftByRider = true
    }
    /// A turn is coming up: worth opening the page again.
    public mutating func needed(_ now: Date) -> Step? {
        guard isActive, leftByRider else { return nil }
        leftByRider = false
        launchedAt = now
        return .launch
    }
    /// The registration asked for by `tick` is over.
    public mutating func registrationDone(_ now: Date) -> Step? {
        guard isActive, registering else { return nil }
        registering = false
        launchedAt = now
        return .launch
    }

    public mutating func tick(_ now: Date) -> Step? {
        guard isActive, !registering, !leftByRider else { return nil }
        guard isOpen else {
            let waited = now.timeIntervalSince(launchedAt)
            // A Band that has never opened it may first need to know this phone's apps.
            if !spokeBefore, !registered, waited >= 7 {
                registered = true
                registering = true
                return .register
            }
            guard waited >= (spokeBefore ? 10 : 30) else { return nil }
            launchedAt = now
            return .launch
        }
        if asked < 3 {
            guard now.timeIntervalSince(heardAt) >= 6, now.timeIntervalSince(lastAsk) >= 3 else { return nil }
            if asked == 0 { firstAsk = now }
            asked += 1
            lastAsk = now
            return .ask
        }
        guard now.timeIntervalSince(firstAsk) >= 10 else { return nil }
        isOpen = false
        asked = 0
        launchedAt = now
        return .launch
    }
}
