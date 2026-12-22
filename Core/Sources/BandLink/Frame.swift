import Foundation

/// Transport frame: A5 A5, type, sequence, length (LE), CRC-16/ARC of the payload (LE), payload.
struct Frame: Equatable {
    enum Kind: UInt8 { case nack = 0, ack, session, data }
    let kind: Kind
    let sequence: UInt8
    let payload: Bytes

    var encoded: Bytes {
        let crc = Self.crc16(payload)
        return [0xa5, 0xa5, kind.rawValue, sequence, UInt8(payload.count & 255), UInt8(payload.count >> 8),
                UInt8(crc & 255), UInt8(crc >> 8)] + payload
    }

    static func crc16(_ bytes: Bytes) -> UInt16 {
        var crc: UInt16 = 0
        for b in bytes {
            crc ^= UInt16(b)
            for _ in 0..<8 { crc = crc & 1 != 0 ? crc >> 1 ^ 0xa001 : crc >> 1 }
        }
        return crc
    }
    static func crc32(_ bytes: Bytes) -> UInt32 {
        var crc: UInt32 = .max
        for b in bytes {
            crc ^= UInt32(b)
            for _ in 0..<8 { crc = crc & 1 != 0 ? crc >> 1 ^ 0xedb8_8320 : crc >> 1 }
        }
        return ~crc
    }
}

/// Rebuilds frames from Bluetooth notifications, which split and join them freely.
struct FrameDecoder {
    private var buffer: Bytes = []

    mutating func push(_ bytes: Bytes) -> [Frame] {
        buffer += bytes
        var frames: [Frame] = []
        var i = 0
        while buffer.count - i >= 8 {
            guard buffer[i] == 0xa5, buffer[i + 1] == 0xa5 else { i += 1; continue }
            let length = Int(buffer[i + 4]) | Int(buffer[i + 5]) << 8
            guard buffer.count - i >= 8 + length else { break }
            let payload = Bytes(buffer[(i + 8)..<(i + 8 + length)])
            let crc = UInt16(buffer[i + 6]) | UInt16(buffer[i + 7]) << 8
            guard crc == Frame.crc16(payload), let kind = Frame.Kind(rawValue: buffer[i + 2] & 15) else { i += 1; continue }
            frames.append(Frame(kind: kind, sequence: buffer[i + 3], payload: payload))
            i += 8 + length
        }
        buffer.removeFirst(i)
        return frames
    }
}
