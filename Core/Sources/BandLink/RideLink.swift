import Foundation

/// Carries a ride to our page on the Band: the words, the map and the warnings. Use from the same queue as the session.
///
/// The words are sent as differences, so none of them may get lost. Only one lot is on its way at a time; what comes up
/// meanwhile waits for its confirmation, and is always the newest.
public final class RideLink {
    public let package: String
    /// The link in use; nil while there is none.
    public var session: BandSession?
    private let policy: TransportPolicy
    private let clock: @Sendable () -> Date
    private var wire: RideWire
    private static let words = "words", place = "place"
    /// The kind of message that carries a piece of a picture.
    static let picture = "picture"

    public init(package: String, policy: TransportPolicy = TransportPolicy(), clock: @escaping @Sendable () -> Date = { Date() }) {
        self.package = package
        self.policy = policy
        self.clock = clock
        wire = RideWire(clock: clock, metadata: true)
    }

    /// Another ride: its messages are counted from 1 again.
    public func begin() { wire = RideWire(clock: clock, metadata: true) }
    /// The page starts from nothing, or has missed something: the next words are complete.
    public func forget() { wire.forget() }

    public func send(_ kind: RideWire.Kind, _ payload: [String: WireValue] = [:]) {
        // All but a warning is worth sending however late it gets there.
        session?.message(package, wire.message(kind, payload), kind: kind.rawValue, deadline: kind == .alert ? policy.alertDeadline : nil)
    }
    /// `urgent`: what to show and where; the rest are pieces of pictures.
    public func map(_ payload: [String: WireValue], urgent: Bool) {
        let isPlace = payload["k"] == .text("pos")
        session?.message(package, wire.message(.map, payload, envelope: urgent), urgent: urgent, kind: urgent ? "map" : Self.picture,
                         coalesceKey: isPlace ? Self.place : nil)
    }
    /// All that the page should show now; only what has changed goes out. `atOnce`: do not wait for the confirmation of the last words.
    public func face(_ fields: [String: WireValue], atOnce: Bool = false) {
        guard let session else { return }
        let waited = session.takeBack(Self.words)
        if waited { wire.undo() }
        guard waited || atOnce || !session.isUnderway(Self.words), let message = wire.update(fields) else { return }
        session.message(package, message, kind: "position", coalesceKey: Self.words)
    }
}
