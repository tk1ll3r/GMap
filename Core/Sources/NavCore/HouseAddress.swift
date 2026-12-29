import Foundation

/// An address as it is written in TP.HCM: "391/31/9 Trần Hưng Đạo" is house 9 in the branch 31 of the alley that leaves Trần Hưng Đạo at number 391.
public struct HouseAddress: Equatable, Sendable {
    /// From the street inwards: "391", "31", "9". One number alone is a house at the street.
    public var path: [String]
    /// The words behind the number up to the next comma, folded. "tran hung dao quan 5": only a list of streets can tell where the name ends.
    public var street: String
    /// What stands behind the comma, folded: "phuong 1 quan 5".
    public var area: String
    /// "hẻm 391 Trần Hưng Đạo": the alley itself, no house in it.
    public var isAlley = false

    /// nil when these words are no number with a street.
    public init?(_ text: String) {
        // The app's own words about a way in, see `way`.
        guard !text.contains("›") else { return nil }
        let words = Self.words(text)
        // "Tầng 19, Toàn nhà Vincom, 70-72, Lê Thánh Tôn": the number may come later.
        var start = 0
        for _ in 0..<3 {
            if let found = Self.read(words[start...]) { self = found; return }
            guard let comma = words[start...].firstIndex(of: ",") else { return nil }
            start = comma + 1
        }
        return nil
    }
    private init(path: [String], street: String, area: String, isAlley: Bool) {
        (self.path, self.street, self.area, self.isAlley) = (path, street, area, isAlley)
    }

    private static let alleys: Set = ["hem", "ngo", "kiet", "h"], houses: Set = ["so", "nha"]
    /// The slash as it is spoken.
    private static let slashes: Set = ["xet", "xec", "xuyet", "xuyec", "sec", "set", "suyet", "tren"]

    private static func read(_ all: ArraySlice<String>) -> HouseAddress? {
        var rest = all
        func skip(_ words: Set<String>) -> Bool {
            let before = rest.count
            while let word = rest.first, words.contains(word) { rest.removeFirst() }
            return rest.count < before
        }
        func number() -> [String]? {
            guard let word = rest.first, let path = parts(word) else { return nil }
            rest.removeFirst()
            return path
        }
        var isAlley = skip(alleys)
        _ = skip(houses)
        guard var path = number() else { return nil }
        if rest.first == "," { rest.removeFirst() }
        if isAlley, let word = rest.first, houses.contains(word) {
            // "hẻm 391/31 số 9 Trần Hưng Đạo"
            let before = rest
            _ = skip(houses)
            if let house = number() { path += house; isAlley = false } else { rest = before }
        } else if !isAlley, let word = rest.first, alleys.contains(word), rest.count > 2 {
            // "số 9 hẻm 391/31 Trần Hưng Đạo", and "391/9 hẻm 391 Trần Hưng Đạo", which says it twice.
            let before = rest
            _ = skip(alleys)
            _ = skip(houses)
            if let alley = number() { if !path.starts(with: alley) { path = alley + path } } else { rest = before }
        }
        if rest.first == "," { rest.removeFirst() }
        let end = rest.firstIndex(of: ",") ?? rest.endIndex, street = key(rest[..<end].joined(separator: " "))
        guard street.contains(where: \.isLetter), !isArea(rest), path.count <= 8, Int(path[0].prefix(while: \.isNumber)).map({ $0 > 0 && $0 < 10_000 }) ?? false else { return nil }
        return HouseAddress(path: path, street: street, area: rest[end...].filter { $0 != "," }.joined(separator: " "), isAlley: isAlley)
    }
    /// "Số 5 phường 1", "tầng 3 khu phố 2": no street follows.
    private static func isArea(_ rest: ArraySlice<String>) -> Bool {
        guard let word = rest.first else { return false }
        let next = rest.dropFirst().first ?? ""
        switch word {
        case ",", "phuong", "quan", "huyen", "tp", "tphcm", "hcm", "kdc", "kp", "ap", "tang", "lau", "p", "q": return true
        case "xa": return next != "lo"
        case "khu", "chung", "toa": return ["pho", "dan", "cu", "nha"].contains(next)
        default: return false
        }
    }
    /// "391/31a" → 391, 31A. "70-72" counts as its first number.
    private static func parts(_ word: String) -> [String]? {
        let path = (word.split(separator: "-").first ?? "").split(separator: "/", omittingEmptySubsequences: false).map { part -> String? in
            let digits = part.prefix(while: \.isNumber), tail = part.dropFirst(digits.count)
            guard !digits.isEmpty, digits.count < 6, tail.count <= 2 || tail == "bis", tail.allSatisfy(\.isLetter) else { return nil }
            return part.uppercased()
        }
        return path.contains(nil) || path.isEmpty ? nil : path.compactMap { $0 }
    }

    /// Small letters without marks, one by one word; commas stand by themselves, and slashes and dashes hold numbers together.
    static func words(_ text: String) -> [String] {
        var plain = ""
        for c in fold(text) {
            switch c {
            case "a"..."z", "0"..."9": plain.append(c)
            case "/", "\\": plain.append("/")
            case "-", "–", "&", "+": plain.append("-")
            case ",", ";": plain += " , "
            default: plain.append(" ")
            }
        }
        var words = plain.split(separator: " ").map(String.init)
        // "391 / 31", "9 xẹt 3" and "12 bis"
        var i = 1
        while i < words.count {
            let word = words[i], before = words[i - 1], isNumber = before.first?.isNumber ?? false
            if isNumber, i + 1 < words.count, words[i + 1].first?.isNumber ?? false, word == "/" || word == "-" || slashes.contains(word) {
                words.replaceSubrange(i - 1...i + 1, with: [before + (word == "-" ? "-" : "/") + words[i + 1]])
            } else if isNumber, word.first == "/" || word.first == "-" || before.last == "/" || before.last == "-", word.count > 1 || before.count > 1 {
                words.replaceSubrange(i - 1...i, with: [before + word])
            } else if isNumber, before.last?.isNumber ?? false, word == "bis" || word.hasPrefix("bis/") {
                words.replaceSubrange(i - 1...i, with: [before + word])
            } else { i += 1 }
        }
        return words
    }
    static func fold(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "đ", with: "d").replacingOccurrences(of: "\u{F0}", with: "d")
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static let short = [
        "cmt8": "cach mang thang 8", "cmtt": "cach mang thang 8", "cach mang thang tam": "cach mang thang 8", "xvnt": "xo viet nghe tinh",
        "dbp": "dien bien phu", "nkkn": "nam ky khoi nghia", "ntmk": "nguyen thi minh khai", "ba thang hai": "3 thang 2",
        "3/2": "3 thang 2", "30/4": "30 thang 4", "26/3": "26 thang 3", "2/9": "2 thang 9", "19/5": "19 thang 5",
    ]
    /// One spelling for the name of a street: no marks, no word for street, no short forms. scripts/data/build_numbers.py has the same rules.
    public static func key(_ name: String) -> String {
        var words = fold(name).map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "/") ? $0 : " " }.split(separator: " ").map { String($0) }
        if words.count > 1, ["duong", "d", "pho", "dl"].contains(words[0]) { words.removeFirst() } else if words.count > 2, words[0] == "dai", words[1] == "lo" { words.removeFirst(2) }
        for (long, brief) in [("quoc lo", "ql"), ("tinh lo", "tl"), ("huong lo", "hl")] {
            guard let first = words.first, first.hasPrefix(brief), first.dropFirst(2).first?.isNumber ?? true else { continue }
            words.replaceSubrange(0...0, with: long.split(separator: " ").map { String($0) } + (first.count > 2 ? [String(first.dropFirst(2))] : []))
        }
        if words.count > 1, words[0] == "so", let n = Int(words[1]) { words[1] = String(n) }
        let key = words.joined(separator: " ")
        return short[key] ?? key
    }

    /// "Hẻm 391 › 31 › số 9", the way in from the street.
    public var way: String {
        if path.count == 1 { return isAlley ? "Hẻm \(path[0])" : "Số \(path[0])" }
        return "Hẻm " + (isAlley ? path : path.dropLast()).joined(separator: " › ") + (isAlley ? "" : " › số \(path[path.count - 1])")
    }
    /// The same in a few letters that every watch has: "Hẻm 391/31 · số 9". nil for a house at the street.
    public var brief: String? {
        let alleys = isAlley ? path : path.dropLast()
        return alleys.isEmpty ? nil : "Hẻm " + alleys.joined(separator: "/") + (isAlley ? "" : " · số \(path[path.count - 1])")
    }
    public var number: String { path.joined(separator: "/") }
}
