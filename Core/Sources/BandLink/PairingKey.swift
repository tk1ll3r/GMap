import Foundation

public enum PairingKey {
    /// 32 hex digits, with or without 0x and separators.
    public static func parse(_ text: String) -> Bytes? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.hasPrefix("0x") { t.removeFirst(2) }
        t.removeAll { " :-".contains($0) }
        guard t.count == 32, t.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        var out: Bytes = []
        var i = t.startIndex
        while i < t.endIndex {
            let next = t.index(i, offsetBy: 2)
            guard let byte = UInt8(t[i..<next], radix: 16) else { return nil }
            out.append(byte)
            i = next
        }
        return out.allSatisfy { $0 == 0 } ? nil : out
    }

    /// Every value in a Mi Fitness device record that could be a key, the labelled ones first.
    /// The Band itself shows which one fits, so a few too many do no harm.
    public static func candidates(in record: Data) -> [String] {
        var found = find(in: record)
        let text = String(decoding: record.map { (32...126).contains($0) ? $0 : 32 }, as: UTF8.self)
        guard let regex = try? NSRegularExpression(pattern: "(?i)(?<![0-9a-z])[0-9a-f]{32}(?![0-9a-z])") else { return found }
        for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            let s = text[r].lowercased()
            if parse(s) != nil, !found.contains(s) { found.append(s) }
        }
        return found
    }

    /// Keys in a file the user picked from Mi Fitness: a value labelled encryptKey, authKey or similar.
    public static func find(in data: Data) -> [String] {
        var found: [String] = []
        func add(_ s: String) { if parse(s) != nil, !found.contains(s.lowercased()) { found.append(s.lowercased()) } }
        // Text, JSON, XML and strings stored inside SQLite or binary property lists.
        let text = String(decoding: data.map { (32...126).contains($0) ? $0 : 32 }, as: UTF8.self)
        let pattern = #"(?i)(?:encrypt|auth)_?key[^0-9a-z]{1,40}(?:string[^0-9a-z]{1,4})?(?:0x)?([0-9a-f]{32})(?![0-9a-f])"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let r = Range(m.range(at: 1), in: text) { add(String(text[r])) }
            }
        }
        // Keyed archives store names and values apart, so walk the decoded tree.
        if let tree = try? PropertyListSerialization.propertyList(from: data, format: nil) {
            walk(tree, labelled: false, depth: 0, add)
        }
        return found
    }
    private static func walk(_ node: Any, labelled: Bool, depth: Int, _ add: (String) -> Void) {
        guard depth < 24 else { return }
        if let s = node as? String { if labelled { add(s) } }
        if let d = node as? Data, d.count < 4_000_000, depth < 6 { find(in: d).forEach(add) }
        if let list = node as? [Any] {
            let names = list.compactMap { $0 as? String }
            // In $objects of a keyed archive the label is just another entry of the list.
            let near = labelled || names.contains(where: isLabel)
            for item in list { walk(item, labelled: near && item is String, depth: depth + 1, add) }
        }
        if let map = node as? [String: Any] { for (k, v) in map { walk(v, labelled: isLabel(k), depth: depth + 1, add) } }
    }
    private static func isLabel(_ s: String) -> Bool {
        let l = s.lowercased().replacingOccurrences(of: "_", with: "")
        return l == "encryptkey" || l == "authkey"
    }
}
