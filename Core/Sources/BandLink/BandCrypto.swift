import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// AES-128 block encryption (FIPS 197). CryptoKit offers neither CTR nor CCM, which the Band needs.
struct AES128 {
    private static let sbox: Bytes = {
        var box = Bytes(repeating: 0, count: 256)
        var p: UInt8 = 1, q: UInt8 = 1
        func rotl(_ x: UInt8, _ n: UInt8) -> UInt8 { x << n | x >> (8 - n) }
        repeat {
            p = p ^ (p << 1) ^ (p & 0x80 != 0 ? 0x1b : 0)
            q ^= q << 1
            q ^= q << 2
            q ^= q << 4
            if q & 0x80 != 0 { q ^= 0x09 }
            box[Int(p)] = q ^ rotl(q, 1) ^ rotl(q, 2) ^ rotl(q, 3) ^ rotl(q, 4) ^ 0x63
        } while p != 1
        box[0] = 0x63
        return box
    }()
    private let keys: Bytes

    init(_ key: Bytes) {
        precondition(key.count == 16)
        var w = key
        var rcon: UInt8 = 1
        while w.count < 176 {
            var t = Bytes(w.suffix(4))
            if w.count % 16 == 0 {
                t = [Self.sbox[Int(t[1])] ^ rcon, Self.sbox[Int(t[2])], Self.sbox[Int(t[3])], Self.sbox[Int(t[0])]]
                rcon = rcon << 1 ^ (rcon & 0x80 != 0 ? 0x1b : 0)
            }
            for i in 0..<4 { w.append(w[w.count - 16] ^ t[i]) }
        }
        keys = w
    }

    func encrypt(_ block: Bytes) -> Bytes {
        var s = block
        for i in 0..<16 { s[i] ^= keys[i] }
        var t = s
        for round in 1...10 {
            for c in 0..<4 { for r in 0..<4 { t[c * 4 + r] = Self.sbox[Int(s[(c + r) % 4 * 4 + r])] } }
            if round < 10 {
                for c in stride(from: 0, to: 16, by: 4) {
                    let a = t[c], b = t[c + 1], d = t[c + 2], e = t[c + 3], all = a ^ b ^ d ^ e
                    func x2(_ v: UInt8) -> UInt8 { v << 1 ^ (v & 0x80 != 0 ? 0x1b : 0) }
                    t[c] = a ^ all ^ x2(a ^ b)
                    t[c + 1] = b ^ all ^ x2(b ^ d)
                    t[c + 2] = d ^ all ^ x2(d ^ e)
                    t[c + 3] = e ^ all ^ x2(e ^ a)
                }
            }
            for i in 0..<16 { s[i] = t[i] ^ keys[round * 16 + i] }
        }
        return s
    }
}

enum BandCrypto {
    static func hmac(_ key: Bytes, _ data: Bytes) -> Bytes {
        Bytes(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }
    static func md5(_ data: Bytes) -> Bytes { Bytes(Insecure.MD5.hash(data: data)) }

    static func ctr(key: Bytes, iv: Bytes, _ data: Bytes) -> Bytes {
        let aes = AES128(key)
        var counter = iv, out = data
        var i = 0
        while i < data.count {
            let stream = aes.encrypt(counter)
            for j in 0..<min(16, data.count - i) { out[i + j] ^= stream[j] }
            for k in (0..<16).reversed() {
                counter[k] &+= 1
                if counter[k] != 0 { break }
            }
            i += 16
        }
        return out
    }

    /// CCM (NIST SP 800-38C): ciphertext followed by the tag.
    static func ccmSeal(key: Bytes, nonce: Bytes, aad: Bytes = [], _ data: Bytes, tag: Int = 4) -> Bytes {
        let aes = AES128(key)
        let q = 15 - nonce.count
        var first = Bytes(repeating: 0, count: 16)
        first[0] = UInt8((aad.isEmpty ? 0 : 64) + (tag - 2) / 2 * 8 + (q - 1))
        first.replaceSubrange(1...nonce.count, with: nonce)
        for i in 0..<min(q, 8) { first[15 - i] = UInt8(truncatingIfNeeded: data.count >> (8 * i)) }
        var mac = aes.encrypt(first)
        func absorb(_ bytes: Bytes) {
            var i = 0
            while i < bytes.count {
                for j in 0..<min(16, bytes.count - i) { mac[j] ^= bytes[i + j] }
                mac = aes.encrypt(mac)
                i += 16
            }
        }
        if !aad.isEmpty { absorb([UInt8(aad.count >> 8), UInt8(aad.count & 255)] + aad) }
        absorb(data)
        var counter = Bytes(repeating: 0, count: 16)
        counter[0] = UInt8(q - 1)
        counter.replaceSubrange(1...nonce.count, with: nonce)
        let mask = aes.encrypt(counter)
        counter[15] = 1
        return ctr(key: key, iv: counter, data) + (0..<tag).map { mac[$0] ^ mask[$0] }
    }
}

/// Session keys derived from the pairing key and both nonces.
struct BandKeys: Equatable {
    let fromBand: Bytes
    let toBand: Bytes
    let toBandNonce: Bytes

    init(pairingKey: Bytes, phoneNonce: Bytes, bandNonce: Bytes) {
        let root = BandCrypto.hmac(phoneNonce + bandNonce, pairingKey)
        var out: Bytes = [], block: Bytes = []
        for i in 1...2 {
            block = BandCrypto.hmac(root, block + Bytes("miwear-auth".utf8) + [UInt8(i)])
            out += block
        }
        fromBand = Bytes(out[0..<16])
        toBand = Bytes(out[16..<32])
        toBandNonce = Bytes(out[36..<40])
    }
    func seal(_ data: Bytes) -> Bytes { BandCrypto.ctr(key: toBand, iv: toBand, data) }
    func open(_ data: Bytes) -> Bytes { BandCrypto.ctr(key: fromBand, iv: fromBand, data) }
}
