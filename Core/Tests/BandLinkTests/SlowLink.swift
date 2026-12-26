import Foundation
import XCTest
@testable import BandLink

/// Our page on a made-up Band. It takes messages by the same rules as `accept` in watch/src/common/ride.js.
struct FakePage {
    var shown: [String: NSObject] = [:]
    var phase = "wait"
    var cells = 0, alerts = 0, pieces = 0, pictures = 0, updates = 0
    /// Pictures that have been stored.
    private(set) var stored = 0
    /// The names of those it still has, the latest last, and of those on the glass or near it. It keeps so many files, but none of the latter goes.
    private(set) var files: [String] = [], hung: [String] = []
    static let most = 36
    private var arrived: [String] = []
    /// Seconds the page is busy with one message, and with a picture that is complete.
    var pace = 0.0, busy = 0.0
    private(set) var freeAt = Date.distantPast
    private var session = "", last: [String: Int] = [:]
    private var inbox: [Bytes] = []
    /// It has been told of a difference to something it never got.
    var missed = false

    mutating func receive(_ bytes: Bytes) { inbox.append(bytes) }
    /// One message after the other: script and drawing share one thread.
    mutating func work(_ now: Date) {
        while freeAt <= now {
            stored = pictures
            files = files.filter { !arrived.contains($0) } + arrived
            arrived = []
            while files.count > Self.most, let old = files.firstIndex(where: { !hung.contains($0) }) { files.remove(at: old) }
            guard !inbox.isEmpty else { return }
            let before = pictures
            take(inbox.removeFirst(), now)
            freeAt = max(freeAt, now) + pace + (pictures > before ? busy : 0)
        }
    }
    private mutating func take(_ bytes: Bytes, _ now: Date) {
        guard let m = try? JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any], let type = m["t"] as? String else { return XCTFail("not a message") }
        let p = m["p"] as? [String: Any] ?? [:], k = p["k"] as? String, n = m["n"] as? Int ?? 0
        if let s = m["s"] as? String {
            if s != session { session = s; last = [:] }
            if let base = m["b"] as? Int, base != last[type] { missed = true }
            if k != "tile" {
                guard n > last[type] ?? 0 else { return }
                last[type] = n
            }
        }
        switch type {
        case "SESSION_STARTED": phase = "ride"
        case "NAVIGATION_UPDATE":
            updates += 1
            for (key, value) in p { shown[key] = value as? NSObject }
        case "SESSION_ENDED", "ARRIVED": phase = "end"
        case "ALERT": alerts += 1
        case "MAP_TILE":
            if k == "set" {
                let all = p["cells"] as? [Any] ?? []
                cells = all.count
                hung = all.compactMap { ($0 as? [Any])?.first as? String }
            }
            if k == "tile" {
                pieces += 1
                if p["i"] as? Int == (p["n"] as? Int ?? 0) - 1 {
                    pictures += 1
                    arrived.append(p["id"] as? String ?? "")
                }
            }
        default: break
        }
    }
}

/// A link that takes its time: so many bytes a second, frames that get lost, and spells in which nothing moves.
final class SlowLink: @unchecked Sendable {
    let band: FakeBand
    private(set) var session: BandSession!
    private(set) var link: RideLink!
    var page = FakePage()
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var rate = 7000.0, delay = 0.03
    /// Nothing leaves the phone before this.
    var stalledUntil = Date.distantPast
    /// The share of frames that get lost, and of messages the Band swallows although it has confirmed them.
    var loss = 0.0, swallowed = 0.0
    var random: SplitMix
    /// What the page should show, for when it asks for everything again.
    var words: [String: WireValue] = [:]
    private var outbox: [Data] = [], air: [(at: Date, data: Data)] = [], back: [(at: Date, data: Data)] = []
    private var freeAt = Date.distantPast, tickAt = Date.distantPast
    /// Seconds of one step of the model.
    private let grain: Double

    init(seed: UInt64 = 7, grain: Double = 0.01, policy: TransportPolicy = TransportPolicy()) {
        random = SplitMix(seed)
        self.grain = grain
        let key = Bytes(0..<16)
        band = FakeBand(key: key)
        band.reply = { [unowned self] in back.append((now + delay, $0)) }
        session = BandSession(keys: [key], clock: { [unowned self] in now }, write: { [unowned self] in outbox.append($0) }, event: { _ in }, policy: policy)
        session.radioBusy = { [unowned self] in !outbox.isEmpty }
        link = RideLink(package: "x.y", clock: { [unowned self] in now })
        link.session = session
        session.start()
        pass(3)
        XCTAssertTrue(session.isReady)
        link.begin()
        link.send(.started, ["id": "1"])
        pass(0.5)
        XCTAssertEqual(page.phase, "ride")
    }
    /// `step`: what happens at that many seconds from now.
    func pass(_ seconds: Double, step: (Double) -> Void = { _ in }) {
        let start = now
        for i in 1...max(Int((seconds / grain).rounded()), 1) {
            now = start + Double(i) * grain
            step(Double(i) * grain)
            // One frame at a time goes on the air.
            while !outbox.isEmpty, now >= freeAt, now >= stalledUntil {
                let frame = outbox.removeFirst()
                freeAt = max(freeAt, now - grain) + Double(frame.count) / rate
                if random.next() >= loss { air.append((freeAt + delay, frame)) }
            }
            while let first = air.first, first.at <= now { air.removeFirst(); band.receive(first.data) }
            while let first = back.first, first.at <= now { back.removeFirst(); session.receive(first.data) }
            if now >= tickAt { tickAt = now + 0.25; session.tick() }
            for (type, sub, message) in band.commands where type == 20 && sub == 8 {
                if swallowed == 0 || random.next() >= swallowed { page.receive(message.message(22)!.message(9)!.data(2)!) }
            }
            band.commands = []
            page.work(now)
            // Its question takes a moment too, but nothing stands in its way.
            if page.missed {
                page.missed = false
                link.forget()
                link.face(words, atOnce: true)
            }
        }
    }
    func face(_ fields: [String: WireValue], atOnce: Bool = false) {
        words = fields
        link.face(fields, atOnce: atOnce)
    }
    /// Piece `i` of `n` of a map picture, as the app packs them.
    func piece(_ i: Int = 0, of n: Int = 9, size: Int = 3000) {
        link.map(["k": "tile", "id": "a", "i": .int(i), "n": .int(n), "d": .text(String(repeating: "x", count: size))], urgent: false)
    }
}
/// Always the same numbers.
struct SplitMix {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
}
