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

/// Reads without copying: inner messages are slices of the outer one.
package struct ProtoReader {
    package enum Value { case int(UInt64), data(ArraySlice<UInt8>) }
    package let fields: [(number: Int, value: Value)]

    /// For the journal: field numbers with what they hold, bytes as hex.
    package var outline: String {
        fields.prefix(8).map { number, value in
            switch value {
            case .int(let v): return "\(number)=\(v)"
            case .data(let v): return "\(number)=" + v.prefix(32).map { String(format: "%02x", $0) }.joined()
            }
        }.joined(separator: " ")
    }
    package init?(_ bytes: Bytes) { self.init(bytes[...]) }
    /// nil on malformed input.
    package init?(_ bytes: ArraySlice<UInt8>) {
        var i = bytes.startIndex
        var out: [(Int, Value)] = []
        while i < bytes.endIndex {
            guard let tag = Self.varint(bytes, &i), tag >> 3 > 0, tag >> 3 < 1 << 29 else { return nil }
            let number = Int(tag >> 3)
            switch tag & 7 {
            case 0:
                guard let v = Self.varint(bytes, &i) else { return nil }
                out.append((number, .int(v)))
            case 2:
                guard let n = Self.varint(bytes, &i), n <= UInt64(bytes.endIndex - i) else { return nil }
                out.append((number, .data(bytes[i..<i + Int(n)])))
                i += Int(n)
            case 1, 5:
                let n = tag & 7 == 1 ? 8 : 4
                guard bytes.endIndex - i >= n else { return nil }
                i += n
            default: return nil
            }
        }
        fields = out
    }
    package static func varint(_ bytes: ArraySlice<UInt8>, _ i: inout Int) -> UInt64? {
        var v: UInt64 = 0
        var shift: UInt64 = 0
        while i < bytes.endIndex, shift < 64 {
            let b = bytes[i]
            i += 1
            v |= UInt64(b & 0x7f) << shift
            if b < 0x80 { return v }
            shift += 7
        }
        return nil
    }

    package func int(_ number: Int) -> Int? {
        for f in fields where f.number == number { if case .int(let v) = f.value { return Int(truncatingIfNeeded: v) } }
        return nil
    }
    package func slice(_ number: Int) -> ArraySlice<UInt8>? {
        for f in fields where f.number == number { if case .data(let v) = f.value { return v } }
        return nil
    }
    package func data(_ number: Int) -> Bytes? { slice(number).map(Bytes.init) }
    package func text(_ number: Int) -> String? { slice(number).flatMap { String(bytes: $0, encoding: .utf8) } }
    package func message(_ number: Int) -> ProtoReader? { slice(number).flatMap(ProtoReader.init) }
    package func messages(_ number: Int) -> [ProtoReader] { slices(number).compactMap(ProtoReader.init) }
    package func slices(_ number: Int) -> [ArraySlice<UInt8>] {
        fields.compactMap { f in
            guard f.number == number, case .data(let v) = f.value else { return nil }
            return v
        }
    }
}
