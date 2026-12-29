import Foundation

/// Keeps the notifications of other apps off the glass while our page is on it, with the Band's own do-not-disturb.
///
/// The Band is asked first, and gets back afterwards what the rider had chosen there. If the rider changes it on the Band in the
/// meantime, that counts. `kept` has to outlive the app: a phone that dies on the way would otherwise leave the Band silent for good.
public struct BandQuiet: Equatable, Sendable {
    /// ask: how do-not-disturb stands. set: change it.
    public enum Step: Equatable, Sendable { case ask, set(Bytes) }
    /// refused: the Band does not answer, or does not do it. overruled: the rider has switched it off on the Band.
    public enum State: Equatable, Sendable { case idle, quiet, refused, overruled }

    /// The rider's own setting, as the Band has told it, while ours is in its place.
    public private(set) var kept: Bytes?
    public private(set) var state = State.idle
    private var isWanted = false
    /// The Band has said that it is quiet. Holds over a lost link, so that a change by the rider can be told from a message of ours that got lost.
    private var wasQuiet = false
    /// We have changed it on this link. After a new one, or a new start of the app, the Band has to be asked how it stands.
    private var hasSet = false
    private var askedAt: Date?
    /// Answers still to come. Only the last one tells how it stands after everything we have sent.
    private var pending = 0
    /// Questions in a row without an answer, and changes in a row that did nothing.
    private var asks = 0, sets = 0
    private var gaveUpAt: Date?
    /// Seconds for an answer, tries, and seconds until it is tried again to give the rider's setting back.
    private static let answer = 3.0, tries = 3, rest = 20.0
    /// All day on. Other values: 1 by the clock, 2 off, 3 while asleep or not worn.
    private static let on = 0

    public init(kept: Bytes? = nil) { self.kept = kept }

    private static func mode(_ setting: Bytes) -> Int { ProtoReader(setting)?.int(1) ?? on }

    /// To be called again and again while the link is up, and whenever `wanted` changes.
    public mutating func update(_ now: Date, wanted: Bool) -> [Step] {
        if wanted != isWanted {
            isWanted = wanted
            (asks, sets, askedAt, gaveUpAt) = (0, 0, nil, nil)
            state = .idle
            if wanted {
                wasQuiet = false
                return ask(now)
            }
            // At once: what follows may be a turn that only a notification can tell.
            if kept != nil, hasSet { return change(now) }
        }
        guard isWanted ? state == .idle : kept != nil else { return [] }
        if let since = gaveUpAt {
            guard !isWanted, now.timeIntervalSince(since) >= Self.rest else { return [] }
            (asks, sets, askedAt, gaveUpAt) = (0, 0, nil, nil)
        }
        if let askedAt, now.timeIntervalSince(askedAt) < Self.answer { return [] }
        // Whatever has not come by now is lost.
        pending = 0
        guard asks < Self.tries else { return giveUp(now) }
        return ask(now)
    }
    /// A new login: whatever was on its way is lost.
    public mutating func linked() {
        (asks, sets, askedAt, gaveUpAt) = (0, 0, nil, nil)
        (hasSet, pending) = (false, 0)
        if state != .overruled { state = .idle }
    }
    /// The Band's answer.
    public mutating func heard(_ setting: Bytes, _ now: Date) -> [Step] {
        guard askedAt != nil else { return [] }
        pending -= 1
        guard pending <= 0 else { return [] }
        (asks, askedAt, pending) = (0, nil, 0)
        let isOn = Self.mode(setting) == Self.on
        guard isWanted else {
            guard kept != nil else { return [] }
            if isOn { return sets < Self.tries ? change(now) : giveUp(now) }
            // Back as it was, or as the rider has it now.
            (kept, wasQuiet, hasSet) = (nil, false, false)
            return []
        }
        guard state == .idle else { return [] }
        if isOn {
            (state, wasQuiet) = (.quiet, true)
            return []
        }
        if wasQuiet {
            overrule()
            return []
        }
        if kept == nil { kept = setting }
        return sets < Self.tries ? change(now) : giveUp(now)
    }
    /// The Band tells of a change unasked. It may only repeat ours.
    public mutating func reported(_ setting: Bytes) {
        if isWanted, state == .quiet, Self.mode(setting) != Self.on { overrule() }
    }

    private mutating func overrule() { (kept, wasQuiet, hasSet, state) = (nil, false, false, .overruled) }
    private mutating func ask(_ now: Date) -> [Step] {
        askedAt = now
        asks += 1
        pending += 1
        return [.ask]
    }
    /// The change, and the question whether it was made.
    private mutating func change(_ now: Date) -> [Step] {
        let next = isWanted ? Proto.build { $0.int(1, Self.on) } : kept.map { Self.version($0, sets) }
        guard let next else { return [] }
        sets += 1
        hasSet = true
        return [.set(next)] + ask(now)
    }
    /// As it was; if the Band does not take that, without the time of the last change, and in the end only on or off.
    private static func version(_ setting: Bytes, _ attempt: Int) -> Bytes {
        guard attempt > 0, let fields = ProtoReader(setting)?.fields else { return setting }
        return Proto.build {
            for (number, value) in fields where number == 1 || attempt == 1 && number != 5 {
                switch value {
                case .int(let v): $0.int(number, Int(truncatingIfNeeded: v))
                case .data(let v): $0.data(number, Bytes(v))
                }
            }
        }
    }
    private mutating func giveUp(_ now: Date) -> [Step] {
        gaveUpAt = now
        askedAt = nil
        guard isWanted else { return [] }
        state = .refused
        // Answers that say it is off: there is nothing to give back. Without any answer nobody knows.
        if asks == 0 { kept = nil }
        return []
    }
}
