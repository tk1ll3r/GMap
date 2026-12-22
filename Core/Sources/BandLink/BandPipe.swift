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
    }
    private struct Flight {
        var sequence: UInt8
        let packet: Packet
        var sentAt: Date
        var repeats = 0
    }
    static let window = 4
    static let patience = 0.5
    static let maxRepeats = 4
    /// Without any answer for this long the link is dead.
    static let deadline = 4.0

    private var flights: [Flight] = []
    private var queue: [Packet] = []
    private var sequence: UInt8 = 0
    /// Where another app's confirmed frames have taken the numbering.
    private var ahead: UInt8?
    private var repeatedAt = Date.distantPast

    var backlog: Int { queue.count + flights.count }
    var urgentBacklog: Int { queue.filter(\.urgent).count + flights.filter(\.packet.urgent).count }
    /// Bytes still to be confirmed.
    var backlogBytes: Int { queue.reduce(0) { $0 + $1.body.count } + flights.reduce(0) { $0 + $1.packet.body.count } }

    /// Frames to put on the air, and packets that have arrived.
    struct Result { var send: [(sequence: UInt8, packet: Packet)] = []; var arrived: [Packet] = [] }

    mutating func add(_ packet: Packet, _ now: Date) -> Result {
        if packet.urgent, let i = queue.firstIndex(where: { !$0.urgent }) { queue.insert(packet, at: i) } else { queue.append(packet) }
        var r = Result()
        pump(&r, now)
        return r
    }
    mutating func dropWaiting(where unwanted: (Packet) -> Bool) { queue.removeAll(where: unwanted) }

    /// The Band has everything up to and including `s`.
    mutating func confirmed(_ s: UInt8, _ now: Date) -> Result {
        var r = Result()
        if let i = flights.firstIndex(where: { $0.sequence == s }) {
            settle(i + 1, &r)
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
        var r = Result()
        if let i = flights.firstIndex(where: { $0.sequence == s }) {
            settle(i, &r)
            if now.timeIntervalSince(repeatedAt) > Self.patience { again(&r, now) }
        } else if let last = flights.last, s == last.sequence &+ 1 {
            settle(flights.count, &r)
        } else if Self.isLater(s, than: flights.first?.sequence ?? sequence) {
            renumber(from: s)
            again(&r, now)
        }
        pump(&r, now)
        return r
    }

    /// Somebody opened the session anew, which starts the numbering at 0.
    mutating func restarted(_ now: Date) -> Result {
        var r = Result()
        renumber(from: 0)
        again(&r, now)
        pump(&r, now)
        return r
    }

    /// nil when the Band has stopped answering. `radioBusy`: the phone itself still has bytes to send.
    mutating func tick(_ now: Date, radioBusy: Bool) -> Result? {
        var r = Result()
        guard let first = flights.first else { return r }
        if radioBusy {
            for i in flights.indices { flights[i].sentAt = now }
            return r
        }
        guard now.timeIntervalSince(max(first.sentAt, repeatedAt)) >= Self.patience else { return r }
        guard first.repeats < Self.maxRepeats else { return now.timeIntervalSince(first.sentAt) < Self.deadline ? r : nil }
        // Our numbers went to another app's frames: take the ones after them.
        if let ahead, Self.isLater(ahead, than: first.sequence) { renumber(from: ahead) }
        again(&r, now)
        return r
    }

    private static func isLater(_ a: UInt8, than b: UInt8) -> Bool { a != b && a &- b < 128 }

    private mutating func settle(_ count: Int, _ r: inout Result) {
        r.arrived += flights.prefix(count).map(\.packet)
        flights.removeFirst(count)
    }
    private mutating func renumber(from s: UInt8) {
        for i in flights.indices { flights[i].sequence = s &+ UInt8(i) }
        sequence = s &+ UInt8(flights.count)
        ahead = nil
    }
    private mutating func again(_ r: inout Result, _ now: Date) {
        guard !flights.isEmpty else { return }
        flights[0].repeats += 1
        repeatedAt = now
        r.send += flights.map { ($0.sequence, $0.packet) }
    }
    private mutating func pump(_ r: inout Result, _ now: Date) {
        while flights.count < Self.window, !queue.isEmpty {
            if flights.isEmpty {
                if let ahead, Self.isLater(ahead, than: sequence) { sequence = ahead }
                ahead = nil
            }
            let flight = Flight(sequence: sequence, packet: queue.removeFirst(), sentAt: now)
            sequence &+= 1
            flights.append(flight)
            r.send.append((flight.sequence, flight.packet))
        }
    }
}
