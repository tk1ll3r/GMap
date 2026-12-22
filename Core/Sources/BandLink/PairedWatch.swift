import Foundation

/// A watch as Mi Fitness knows it. Its key stays on this phone.
public struct PairedWatch: Equatable, Sendable, Identifiable {
    public let name: String, model: String, address: String, key: Bytes
    public var id: String { address.isEmpty ? name : address }
    /// The end of its address. The Band has it in its Bluetooth name too: "Xiaomi Smart Band 10 1A2B".
    public var suffix: String { String(address.filter(\.isHexDigit).suffix(4)).uppercased() }
    public var title: String {
        let name = name.isEmpty ? "Xiaomi Smart Band" : name
        return suffix.isEmpty || name.uppercased().hasSuffix(suffix) ? name : name + " " + suffix
    }
    /// Only Bands speak the protocol this app knows.
    public var isBand: Bool { let n = name.lowercased(); return n.contains("band") || n.isEmpty }

    /// The watches in one record of Mi Fitness's device list.
    public static func list(in record: Data) -> [PairedWatch] {
        var found: [PairedWatch] = []
        for fields in (ArchiveReader(Bytes(record))?.objects() ?? []) + plain(record) {
            guard let key = fields["encryptKey"].flatMap(PairingKey.parse) else { continue }
            let watch = PairedWatch(name: (fields["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                    model: fields["model"] ?? "", address: fields["mac"] ?? "", key: key)
            if !found.contains(where: { $0.id == watch.id }) { found.append(watch) }
        }
        return found
    }
    /// The same as text, should the app ever change its mind.
    private static func plain(_ record: Data) -> [[String: String]] {
        guard let tree = try? JSONSerialization.jsonObject(with: record) else { return [] }
        var out: [[String: String]] = []
        func walk(_ node: Any, _ depth: Int) {
            guard depth < 12 else { return }
            if let list = node as? [Any] { list.forEach { walk($0, depth + 1) } }
            if let table = node as? [String: Any] {
                if table["encryptKey"] is String { out.append(table.compactMapValues { $0 as? String }) } else { table.values.forEach { walk($0, depth + 1) } }
            }
        }
        walk(tree, 0)
        return out
    }
}

/// Reads keyed archives. Foundation opens them only for those who have the same classes, and hides the links between the parts.
struct ArchiveReader {
    private enum Node { case text(String), data(Bytes), link(Int), list([Int]), table([(key: Int, value: Int)]), other }
    private let bytes: Bytes
    private let offsets: [Int]
    private let referenceSize: Int, top: Int

    /// nil when it is no binary property list.
    init?(_ bytes: Bytes) {
        guard bytes.count > 40, bytes.starts(with: Array("bplist0".utf8)) else { return nil }
        self.bytes = bytes
        func big(_ at: Int, _ size: Int) -> Int { bytes[at..<at + size].reduce(0) { ($0 & 0xff_ffff_ffff) << 8 | Int($1) } }
        let trailer = bytes.count - 32, size = Int(bytes[trailer + 6]), count = big(trailer + 8, 8), table = big(trailer + 24, 8)
        referenceSize = Int(bytes[trailer + 7])
        top = big(trailer + 16, 8)
        guard (1...8).contains(size), (1...8).contains(referenceSize), count > 0, count < 1_000_000, table >= 8, table + count * size <= trailer, top < count else { return nil }
        offsets = (0..<count).map { big(table + $0 * size, size) }
    }

    /// The text fields of every object in the archive.
    func objects() -> [[String: String]] {
        guard case .table(let root)? = node(top), let place = root.first(where: { text($0.key) == "$objects" }), case .list(let parts)? = node(place.value) else { return [] }
        return parts.compactMap { part in
            guard case .table(let pairs)? = node(part) else { return nil }
            var fields: [String: String] = [:]
            for pair in pairs { if let name = text(pair.key), let value = value(pair.value, parts, 0) { fields[name] = value } }
            return fields.isEmpty ? nil : fields
        }
    }
    /// A text, or the text a link leads to.
    private func value(_ index: Int, _ parts: [Int], _ depth: Int) -> String? {
        guard depth < 4 else { return nil }
        switch node(index) {
        case .text(let s): return s
        case .data(let d): return String(bytes: d, encoding: .utf8)
        case .link(let to): return parts.indices.contains(to) ? value(parts[to], parts, depth + 1) : nil
        // A text that can be changed is an object of its own.
        case .table(let pairs):
            return pairs.first { ["NS.string", "NS.bytes"].contains(text($0.key)) }.flatMap { value($0.value, parts, depth + 1) }
        default: return nil
        }
    }
    private func text(_ index: Int) -> String? { if case .text(let s)? = node(index) { return s } else { return nil } }

    private func number(_ at: Int, _ size: Int) -> Int? {
        guard size <= 8, at >= 0, at + size <= bytes.count else { return nil }
        return bytes[at..<at + size].reduce(0) { ($0 & 0xff_ffff_ffff) << 8 | Int($1) }
    }
    private func node(_ index: Int) -> Node? {
        guard offsets.indices.contains(index), bytes.indices.contains(offsets[index]) else { return nil }
        var at = offsets[index]
        let kind = bytes[at] >> 4, low = Int(bytes[at] & 15)
        at += 1
        if kind == 8 { return number(at, low + 1).map(Node.link) }
        guard [4, 5, 6, 10, 12, 13].contains(kind) else { return .other }
        var count = low
        if low == 15 {
            // Longer than fourteen: the length follows as a number of its own.
            guard bytes.indices.contains(at), bytes[at] >> 4 == 1 else { return nil }
            let size = 1 << Int(bytes[at] & 15)
            guard let long = number(at + 1, size) else { return nil }
            count = long
            at += 1 + size
        }
        let width = kind == 6 ? 2 : kind == 13 ? 2 * referenceSize : kind >= 10 ? referenceSize : 1
        guard count >= 0, count <= (bytes.count - at) / width else { return nil }
        let part = bytes[at..<at + count * width]
        switch kind {
        case 4: return .data(Bytes(part))
        case 5: return .text(String(decoding: part, as: UTF8.self))
        case 6:
            let units = (0..<count).map { UInt16(bytes[at + 2 * $0]) << 8 | UInt16(bytes[at + 2 * $0 + 1]) }
            return .text(String(decoding: units, as: UTF16.self))
        default:
            func reference(_ i: Int) -> Int { number(at + i * referenceSize, referenceSize) ?? -1 }
            return kind == 13 ? .table((0..<count).map { (reference($0), reference(count + $0)) }) : .list((0..<count).map(reference))
        }
    }
}
