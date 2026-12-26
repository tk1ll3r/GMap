import Foundation

/// Numbers, repeats and confirms frames.
///
/// The numbering belongs to the Bluetooth link, not to one app: Mi Fitness may be sending on the same
/// link, and both apps see every answer of the Band. So an answer to a frame that is not ours means
/// that the numbers have moved on.
struct BandPipe {
    struct Packet {
        enum Channel: UInt8 { case command = 1, bulk = 2 }
        let channel: Channel
        let body: Bytes
        var encrypted = false
        /// Goes ahead of packets that can wait, such as map pictures.
        var urgent = false
        /// Position in an upload, counted from 1.
        var part: Int?
        /// Only the newest packet with the same key is worth sending: it replaces one that still waits.
        var coalesceKey: String?
        /// Not worth sending any more after this.
        var expiresAt: Date?
        /// For the trace.
        var traceID: String?
        var kind: String?
        /// When it came in, when it was sent for the first time, and how often it has been sent.
        var queuedAt: Date?
        var sentAt: Date?
        var sends = 0
    }
    private struct Flight {
        var sequence: UInt8
        var packet: Packet
        /// Counts from here for a repeat; later than the packet's own time when the radio was busy.
        var sentAt: Date
    }
    /// Seconds to wait for a confirmation before sending again: some for the answer, and as long as a slow link needs for the bytes.
    /// With half a second for everything, a slow link carried each piece of a picture twice.
    private static let answer = 0.5, slowest = 3000.0
    /// However slow the link, a frame that got lost is sent again after so many seconds.
    private static let longest = 1.5
    /// When nothing has arrived for this long, and as many repeats were in vain, the link is dead.
    static let deadline = 4.0, tries = 3

    private var flights: [Flight] = []
    private var queue: [Packet] = []
    private var sequence: UInt8 = 0
    /// Where another app's confirmed frames have taken the numbering.
    private var ahead: UInt8?
    private var repeatedAt = Date.distantPast
    /// The first frame of the last repeat.
    private var repeated: UInt8?
    /// Doubled whenever waiting was in vain.
    private var strain = 1.0
    /// Repeats since the Band last confirmed something new.
    private var vain = 0
    /// When the Band last confirmed something new.
    private var movedAt = Date.distantPast
    private var usual: Double { Self.answer + Double(flights.reduce(0) { $0 + $1.packet.body.count }) / Self.slowest }
    private var patience: Double { min(usual * strain, max(usual, Self.longest)) }
    private let window: Int

    init(window: Int = TransportPolicy().window) { self.window = window }

    var backlog: Int { queue.count + flights.count }
    /// Those of them that can wait.
    var patientBacklog: Int { queue.filter { !$0.urgent }.count + flights.filter { !$0.packet.urgent }.count }
    /// A packet with this key has been sent and not confirmed yet.
    func isUnderway(_ key: String) -> Bool { flights.contains { $0.packet.coalesceKey == key } }
    /// Bytes still to be confirmed.
    var backlogBytes: Int { queue.reduce(0) { $0 + $1.body.count } + flights.reduce(0) { $0 + $1.packet.body.count } }

    /// Frames to put on the air, and packets that have arrived.
    struct Result { var send: [(sequence: UInt8, packet: Packet)] = []; var arrived: [Packet] = []; var dropped: [Packet] = [] }

    mutating func add(_ packet: Packet, _ now: Date) -> Result {
        var r = Result(dropped: expired(now)), packet = packet
        packet.queuedAt = packet.queuedAt ?? now
        if let key = packet.coalesceKey { takeBack(key) }
        if packet.urgent, let i = queue.firstIndex(where: { !$0.urgent }) { queue.insert(packet, at: i) } else { queue.append(packet) }
        pump(&r, now)
        return r
    }
    mutating func dropWaiting(where unwanted: (Packet) -> Bool) { queue.removeAll(where: unwanted) }
    /// Hands back all that has not arrived for certain, in order.
    mutating func empty() -> [Packet] {
        defer { (flights, queue) = ([], []) }
        return flights.map(\.packet) + queue
    }
    /// True when a packet with this key was still waiting. It will never be sent.
    @discardableResult mutating func takeBack(_ key: String) -> Bool {
        let before = queue.count
        queue.removeAll { $0.coalesceKey == key }
        return queue.count < before
    }

    /// The Band has everything up to and including `s`.
    mutating func confirmed(_ s: UInt8, _ now: Date) -> Result {
        var r = Result(dropped: expired(now))
        if let i = flights.firstIndex(where: { $0.sequence == s }) {
            settle(i + 1, &r, now)
        } else if !flights.isEmpty {
            ahead = s &+ 1
        } else if Self.isLater(s &+ 1, than: sequence) {
            sequence = s &+ 1
        }
        pump(&r, now)
        return r
    }

    /// The Band is waiting for frame `s`.
    mutating func wanted(_ s: UInt8, _ now: Date) -> Result {
        var r = Result(dropped: expired(now))
        if let i = flights.firstIndex(where: { $0.sequence == s }) {
            settle(i, &r, now)
            // Every frame after a lost one makes the Band ask for it: once is enough.
            if s != repeated || now.timeIntervalSince(repeatedAt) > usual { again(&r, now) }
        } else if let last = flights.last, s == last.sequence &+ 1 {
            settle(flights.count, &r, now)
        } else if Self.isLater(s, than: flights.first?.sequence ?? sequence) {
            renumber(from: s)
            again(&r, now)
        }
        pump(&r, now)
        return r
    }

    /// Somebody opened the session anew, which starts the numbering at 0.
    mutating func restarted(_ now: Date) -> Result {
        var r = Result(dropped: expired(now))
        renumber(from: 0)
        again(&r, now)
        pump(&r, now)
        return r
    }

    /// nil when the Band has stopped answering. `radioBusy`: the phone itself still has bytes to send.
    mutating func tick(_ now: Date, radioBusy: Bool) -> Result? {
        var r = Result(dropped: expired(now))
        guard let first = flights.first else { return r }
        if radioBusy {
            for i in flights.indices { flights[i].sentAt = now }
            return r
        }
        let quiet = max(first.sentAt, movedAt)
        guard now.timeIntervalSince(max(quiet, repeatedAt)) >= patience else { return r }
        guard vain < Self.tries || now.timeIntervalSince(quiet) < Self.deadline else { return nil }
        vain += 1
        strain = min(strain * 2, 4)
        // Our numbers went to another app's frames: take the ones after them.
        if let ahead, Self.isLater(ahead, than: first.sequence) { renumber(from: ahead) }
        again(&r, now)
        return r
    }

    private static func isLater(_ a: UInt8, than b: UInt8) -> Bool { a != b && a &- b < 128 }

    private mutating func settle(_ count: Int, _ r: inout Result, _ now: Date) {
        r.arrived += flights.prefix(count).map(\.packet)
        flights.removeFirst(count)
        guard count > 0 else { return }
        movedAt = now
        vain = 0
        // The answer to a repeated frame may be a late one to the first try: that is no reason to wait less.
        if r.arrived.last?.sends == 1 { strain = 1 }
    }
    private mutating func renumber(from s: UInt8) {
        for i in flights.indices { flights[i].sequence = s &+ UInt8(i) }
        sequence = s &+ UInt8(flights.count)
        ahead = nil
    }
    private mutating func again(_ r: inout Result, _ now: Date) {
        guard !flights.isEmpty else { return }
        repeated = flights[0].sequence
        repeatedAt = now
        for i in flights.indices { flights[i].packet.sends += 1 }
        r.send += flights.map { ($0.sequence, $0.packet) }
    }
    private mutating func pump(_ r: inout Result, _ now: Date) {
        while flights.count < window, !queue.isEmpty {
            if flights.isEmpty {
                if let ahead, Self.isLater(ahead, than: sequence) { sequence = ahead }
                ahead = nil
            }
            var packet = queue.removeFirst()
            packet.sentAt = now
            packet.sends = 1
            let flight = Flight(sequence: sequence, packet: packet, sentAt: now)
            sequence &+= 1
            flights.append(flight)
            r.send.append((flight.sequence, flight.packet))
        }
    }

    /// Takes out what has waited for too long.
    private mutating func expired(_ now: Date) -> [Packet] {
        let old = queue.filter { $0.expiresAt.map { $0 <= now } ?? false }
        if !old.isEmpty { queue.removeAll { $0.expiresAt.map { $0 <= now } ?? false } }
        return old
    }
}
