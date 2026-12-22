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
    private var leftAt = Date.distantPast
    /// Moves in a row at riding speed since the rider left.
    private var moves = 0
    /// Seconds the rider gets for something else on the Band.
    private static let pause = 8.0
    private var launchedAt = Date.distantPast
    private var heardAt = Date.distantPast
    private var asked = 0
    private var firstAsk = Date.distantPast
    private var lastAsk = Date.distantPast
    /// When to open the page again that has been asked to close.
    private var againAt: Date?
    /// Seconds the Band gets to clear the old page away, and until it is taken for gone when it does not say goodbye.
    private static let rest = 1.2, goodbye = 4.0

    public init() {}

    /// Every picture takes memory from the page that only closing it gives back. `load`: thousands of characters so far.
    /// Best done where nobody misses it, while standing or far from the next turn; in the end it has to be done anyway.
    public static func isFull(_ load: Int, speed: Double, toNext: Double?) -> Bool {
        load >= 1500 || load >= 1200 && toNext ?? .infinity > 300 || load >= 900 && speed < 0.5
    }
    /// The page has been told to close itself. It comes again by itself.
    public var isClosing: Bool { againAt != nil }
    public mutating func close(_ now: Date) {
        guard isActive, isOpen else { return }
        isOpen = false
        asked = 0
        againAt = now.addingTimeInterval(Self.goodbye)
    }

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
        guard !isClosing else { return }
        isOpen = true
        spokeBefore = true
        leftByRider = false
        heardAt = now
        asked = 0
    }
    /// The rider closed the page or the glass went dark. It comes back for the next turn.
    public mutating func left(_ now: Date) {
        isOpen = false
        if isClosing { againAt = now.addingTimeInterval(Self.rest) } else {
            leftByRider = true
            leftAt = now
            moves = 0
        }
    }
    /// The ride goes on after the rider has looked at something else, at a red light say: the page comes back. `speed`: metres per second.
    public mutating func rides(_ now: Date, speed: Double) -> Step? {
        moves = speed >= 1.5 ? moves + 1 : 0
        guard moves >= 2, now.timeIntervalSince(leftAt) >= Self.pause else { return nil }
        return needed(now)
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
        if let at = againAt {
            guard now >= at else { return nil }
            againAt = nil
            launchedAt = now
            return .launch
        }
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
