import Foundation

public typealias Bytes = [UInt8]

/// The small part of protobuf the Band uses: varints and length-delimited fields.
struct Proto {
    private(set) var bytes: Bytes = []

    mutating func int(_ field: Int, _ value: Int) {
        varint(UInt64(field) << 3)
        varint(UInt64(value))
    }
    mutating func data(_ field: Int, _ value: Bytes) {
        varint(UInt64(field) << 3 | 2)
        varint(UInt64(value.count))
        bytes += value
    }
    mutating func text(_ field: Int, _ value: String) { data(field, Bytes(value.utf8)) }
    mutating func float(_ field: Int, _ value: Float) {
        varint(UInt64(field) << 3 | 5)
        withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes += $0 }
    }
    mutating func message(_ field: Int, _ build: (inout Proto) -> Void) {
        var inner = Proto()
        build(&inner)
        data(field, inner.bytes)
    }
    private mutating func varint(_ value: UInt64) {
        var v = value
        while v >= 0x80 { bytes.append(UInt8(v & 0x7f) | 0x80); v >>= 7 }
        bytes.append(UInt8(v))
    }

    static func build(_ body: (inout Proto) -> Void) -> Bytes {
        var p = Proto()
        body(&p)
        return p.bytes
    }
}

struct ProtoReader {
    enum Value { case int(UInt64), data(Bytes) }
    private let fields: [(number: Int, value: Value)]

    /// nil on malformed input.
    init?(_ bytes: Bytes) {
        var i = 0
        var out: [(Int, Value)] = []
        func varint() -> UInt64? {
            var v: UInt64 = 0
            var shift: UInt64 = 0
            while i < bytes.count, shift < 64 {
                let b = bytes[i]
                i += 1
                v |= UInt64(b & 0x7f) << shift
                if b < 0x80 { return v }
                shift += 7
            }
            return nil
        }
        while i < bytes.count {
            guard let tag = varint(), tag >> 3 > 0, tag >> 3 < 1 << 29 else { return nil }
            let number = Int(tag >> 3)
            switch tag & 7 {
            case 0:
                guard let v = varint() else { return nil }
                out.append((number, .int(v)))
            case 2:
                guard let n = varint(), n <= UInt64(bytes.count - i) else { return nil }
                out.append((number, .data(Bytes(bytes[i..<i + Int(n)]))))
                i += Int(n)
            case 1, 5:
                let n = tag & 7 == 1 ? 8 : 4
                guard bytes.count - i >= n else { return nil }
                i += n
            default: return nil
            }
        }
        fields = out
    }

    func int(_ number: Int) -> Int? {
        for f in fields where f.number == number { if case .int(let v) = f.value { return Int(truncatingIfNeeded: v) } }
        return nil
    }
    func data(_ number: Int) -> Bytes? {
        for f in fields where f.number == number { if case .data(let v) = f.value { return v } }
        return nil
    }
    func text(_ number: Int) -> String? { data(number).flatMap { String(bytes: $0, encoding: .utf8) } }
    func message(_ number: Int) -> ProtoReader? { data(number).flatMap(ProtoReader.init) }
    func messages(_ number: Int) -> [ProtoReader] {
        fields.compactMap { f in
            guard f.number == number, case .data(let v) = f.value else { return nil }
            return ProtoReader(v)
        }
    }
}
