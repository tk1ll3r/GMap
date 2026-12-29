import Foundation

/// Keeps our page on the Band open during a ride and notices when it has gone quiet.
public struct BandPage: Equatable, Sendable {
    /// ask: whether the page is there, and the Band too. knock: tell the page that its phone app has gone and come back, which makes it say hello.
    public enum Step: Equatable, Sendable { case launch, register, ask, knock, reconnect }

    /// The page has spoken since it was last opened.
    public private(set) var isOpen = false
    public private(set) var isActive = false
    private var spokeBefore = false
    private var registered = false
    private var registering = false
    /// This Band has opened the page on another day: there is nothing it would have to learn.
    private var isKnown = false
    /// Openings in a row that the page has not answered.
    private var unanswered = 0
    private var leftByRider = false
    private var leftAt = Date.distantPast
    /// Moves in a row at riding speed since the rider left.
    private var moves = 0
    /// Seconds the rider gets for something else on the Band.
    private static let pause = 8.0
    private var launchedAt = Date.distantPast
    private var heardAt = Date.distantPast
    /// Steps taken since a page that is open went quiet, and when the last one was.
    private var tried = 0, triedAt = Date.distantPast
    /// Seconds until it is asked, knocked for after that, and opened again after that.
    private static let quiet = 6.0, answer = 2.0, hello = 4.0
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
    /// It should be on the glass now: the ride is on, and the rider has not closed it.
    public var isWanted: Bool { isActive && !leftByRider }
    public mutating func close(_ now: Date) {
        guard isActive, isOpen else { return }
        isOpen = false
        tried = 0
        againAt = now.addingTimeInterval(Self.goodbye)
    }

    /// nil when the rider has already opened the page. `known`: this Band has opened it before.
    public mutating func start(_ now: Date, known: Bool = false) -> Step? {
        let before = self
        self = BandPage()
        isActive = true
        isKnown = known
        guard before.isOpen, now.timeIntervalSince(before.heardAt) < 10 else { return launch(now) }
        launchedAt = now
        heard(before.heardAt)
        return nil
    }
    private mutating func launch(_ now: Date) -> Step {
        launchedAt = now
        unanswered += 1
        return .launch
    }
    public mutating func stop() { self = BandPage() }

    public mutating func heard(_ now: Date) {
        guard !isClosing else { return }
        isOpen = true
        spokeBefore = true
        leftByRider = false
        heardAt = now
        tried = 0
        unanswered = 0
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
    /// Shortly after its goodbye the page still reports the pictures it was storing. That does not mean it is back.
    public func isLeaving(_ now: Date) -> Bool { leftByRider && now.timeIntervalSince(leftAt) < 5 }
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
        return launch(now)
    }
    /// The registration asked for by `tick` is over.
    public mutating func registrationDone(_ now: Date) -> Step? {
        guard isActive, registering else { return nil }
        registering = false
        return launch(now)
    }

    public mutating func tick(_ now: Date) -> Step? {
        guard isActive, !registering, !leftByRider else { return nil }
        if let at = againAt {
            guard now >= at else { return nil }
            againAt = nil
            return launch(now)
        }
        guard isOpen else {
            let waited = now.timeIntervalSince(launchedAt)
            // A Band that has never opened it may first need to know this phone's apps.
            if !spokeBefore, !registered, !isKnown, waited >= 7 {
                registered = true
                registering = true
                return .register
            }
            guard waited >= (spokeBefore || isKnown ? 10 : 30) else { return nil }
            // It opens on this Band, only not now: a new link has brought it back before.
            if unanswered >= 2, spokeBefore || isKnown {
                unanswered = 0
                launchedAt = now
                return .reconnect
            }
            return launch(now)
        }
        guard now.timeIntervalSince(tried == 0 ? heardAt : triedAt) >= [Self.quiet, Self.answer, Self.hello][tried] else { return nil }
        if tried < 2 {
            tried += 1
            triedAt = now
            return tried == 1 ? .ask : .knock
        }
        isOpen = false
        tried = 0
        // It was there and said nothing: as good as an opening without an answer.
        unanswered = 1
        return launch(now)
    }
}
