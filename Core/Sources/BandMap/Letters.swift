import BandLink
import Foundation

/// The outlines of the Band's bold letters, for writing on the map at any angle. Made by scripts/art/make_letters.py.
struct Letters: Sendable {
    struct Letter: Sendable {
        /// How far the next letter stands, and rings with y down from the baseline. A letter size is 1.
        let advance: Float
        let rings: [[SIMD2<Float>]]
    }
    static let shared: Letters? = Bundle.module.url(forResource: "letters", withExtension: "bin")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { Letters(Bytes($0)) }
    /// Height of a capital letter.
    static let capital: Float = 0.711

    private let letters: [UInt16: Letter]

    init?(_ data: Bytes) {
        var at = 0
        func byte() -> Int? {
            guard at < data.count else { return nil }
            defer { at += 1 }
            return Int(data[at])
        }
        func short() -> Int? { byte().flatMap { low in byte().map { low | $0 << 8 } } }
        func number() -> Float? { short().map { Float(Int16(truncatingIfNeeded: $0)) / 1000 } }
        guard let count = short() else { return nil }
        var letters: [UInt16: Letter] = [:]
        for _ in 0..<count {
            guard let code = short(), let advance = number(), let rings = byte() else { return nil }
            var shape: [[SIMD2<Float>]] = []
            for _ in 0..<rings {
                guard let points = byte() else { return nil }
                var ring: [SIMD2<Float>] = []
                for _ in 0..<points {
                    guard let x = number(), let y = number() else { return nil }
                    ring.append(SIMD2(x, y))
                }
                shape.append(ring)
            }
            letters[UInt16(code)] = Letter(advance: advance, rings: shape)
        }
        self.letters = letters
    }

    /// nil when a letter is missing: half a name is worse than none.
    func write(_ text: String) -> [Letter]? {
        var out: [Letter] = []
        for unit in text.precomposedStringWithCanonicalMapping.utf16 {
            guard let letter = letters[unit] else { return nil }
            out.append(letter)
        }
        return out.isEmpty ? nil : out
    }

    /// Of a line written with the Band's bold letters at size 1.
    static func width(_ text: String) -> Double {
        text.precomposedStringWithCanonicalMapping.utf16.reduce(0) { $0 + Double(shared?.letters[$1]?.advance ?? 0.56) }
    }
}
