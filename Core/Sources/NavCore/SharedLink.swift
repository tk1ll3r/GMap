import Foundation

/// Reads places out of shared links and text, from nothing but the text itself.
public enum SharedLink {
    public enum Found: Equatable, Sendable {
        case point(Coord, name: String?)
        /// A short link: its redirect has to be read first.
        case short(URL)
        /// Google's number of a place, and its name and address: all that the iPhone app shares. Only Google knows where that is, see `GooglePlace`.
        case google(UInt64, name: String)
        /// Only a name or an address; the rider must pick from search results.
        case name(String)
        case plusCode(PlusCode)
    }

    /// `asksGoogle`: false once Google has been asked in vain, for whatever else the link says.
    public static func read(_ text: String, asksGoogle: Bool = true) -> Found? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let link = firstLink(in: text)
        if let link, let end = destination(in: link) { return end }
        // The pin is exact; without one the number is worth more than the middle of the map view.
        if asksGoogle, let link, isGoogle(link), match(pin, text.removingPercentEncoding ?? text) == nil, let id = number(in: link) {
            return .google(id, name: name(in: link) ?? "")
        }
        if let c = coordinate(in: text) { return .point(c, name: link.flatMap(name)) }
        if let link {
            if isShort(link) { return .short(link) }
            if let name = name(in: link) { return PlusCode.find(in: name).map { .plusCode($0) } ?? .name(name) }
            return nil
        }
        return PlusCode.find(in: text).map { .plusCode($0) }
    }

    private static let pin = #"!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)"#

    static func isGoogle(_ url: URL) -> Bool {
        (url.host?.lowercased() ?? "").range(of: #"(^|\.)google\.[a-z]{2,3}(\.[a-z]{2})?$"#, options: .regularExpression) != nil
    }
    /// The second half of a pair such as 0x31752f6a86db62e3:0x5e26be111bfd42e3, which is the place itself.
    static func number(in link: URL) -> UInt64? {
        let text = link.absoluteString.removingPercentEncoding ?? link.absoluteString
        let id = match(#"(?:!1s|[?&]ftid=)0x[0-9a-f]+:0x([0-9a-f]{1,16})(?![0-9a-f])"#, text).flatMap { UInt64($0[1], radix: 16) }
            ?? match(#"[?&]cid=(\d+)"#, text).flatMap { UInt64($0[1]) }
        return id == 0 ? nil : id
    }
    /// The end of a way: /maps/dir/start/stop/end/@…/data=…
    private static func destination(in link: URL) -> Found? {
        let halves = link.absoluteString.components(separatedBy: "/maps/dir/")
        guard halves.count > 1, let path = halves[1].components(separatedBy: "?").first else { return nil }
        let stops = path.components(separatedBy: "/").prefix { !$0.hasPrefix("@") && !$0.hasPrefix("data=") && !$0.hasPrefix("am=") }
        guard let last = stops.last(where: { !$0.isEmpty }) else { return nil }
        let name = (last.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? last).trimmingCharacters(in: .whitespaces)
        if let c = coordinate(in: name) { return .point(c, name: nil) }
        // Here the longitude comes first. The last pair belongs to the last stop.
        let pairs = #"!1d(-?\d{1,3}\.\d+)!2d(-?\d{1,2}\.\d+)(?!.*!1d-?\d)"#
        if let m = match(pairs, path.removingPercentEncoding ?? path), let lon = Double(m[1]), let lat = Double(m[2]), Coord(lat, lon).isValid {
            return .point(Coord(lat, lon), name: name)
        }
        return name.count >= 2 ? .name(name) : nil
    }

    public static func coordinate(in text: String) -> Coord? {
        let decoded = text.removingPercentEncoding ?? text
        // The pin (!3d!4d) is the place itself; @lat,lng is only the middle of the map view.
        let patterns = [
            pin,
            #"[?&](?:q|query|ll|sll|daddr|destination|coordinate)=(?:loc:)?(-?\d{1,2}\.\d+),\s*\+?(-?\d{1,3}\.\d+)"#,
            #"/maps/(?:search|place|dir/)/?(-?\d{1,2}\.\d+),\s*\+?(-?\d{1,3}\.\d+)"#,
            #"geo:(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)"#,
            #"@(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)"#,
            #"^\s*\(?(-?\d{1,2}\.\d+)\s*[,; ]\s*(-?\d{1,3}\.\d+)\)?\s*$"#,
        ]
        for pattern in patterns {
            guard let m = match(pattern, decoded), let lat = Double(m[1]), let lon = Double(m[2]) else { continue }
            let c = Coord(lat, lon)
            // geo:0,0?q=… carries its place in q.
            if c.isValid, c != Coord(0, 0) { return c }
        }
        return degrees(in: decoded)
    }

    /// 10°46'37.0"N 106°41'43.0"E, as map apps show a dropped pin.
    private static func degrees(in text: String) -> Coord? {
        let part = #"(\d{1,3})\s*°\s*(\d{1,2})\s*['′’]\s*(\d{1,2}(?:\.\d+)?)\s*["″”]?\s*"#
        guard let m = match(part + "([NS])[,\\s+]*" + part + "([EWĐT])", text) else { return nil }
        func value(_ i: Int) -> Double { (Double(m[i]) ?? 0) + (Double(m[i + 1]) ?? 0) / 60 + (Double(m[i + 2]) ?? 0) / 3600 }
        let c = Coord(value(1) * (m[4] == "S" ? -1 : 1), value(5) * (m[8] == "W" || m[8] == "T" ? -1 : 1))
        return c.isValid ? c : nil
    }

    static func firstLink(in text: String) -> URL? {
        match(#"((?:https?|geo|comgooglemaps)://?[^\s<>"]+)"#, text).flatMap { URL(string: $0[1]) }
    }
    public static func isShort(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return host == "maps.app.goo.gl" || host == "g.co" || host == "maps.apple" || host == "goo.gl" && url.path.hasPrefix("/maps")
    }

    /// The place's name in a map link, or the address it searches for.
    static func name(in url: URL) -> String? {
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = parts?.queryItems?.first { ["q", "query", "name", "destination", "daddr"].contains($0.name) }?.value
        let folders = url.absoluteString.components(separatedBy: "/maps/place/")
        let path = folders.count > 1 ? folders[1].components(separatedBy: CharacterSet(charactersIn: "/?")).first : nil
        for raw in [path, query].compactMap({ $0 }) {
            let clean = (raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // A plus code keeps its plus sign.
            if let code = raw.removingPercentEncoding, PlusCode.find(in: code) != nil { return code }
            if clean.count >= 2, coordinate(in: clean) == nil { return clean }
        }
        return nil
    }

    static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).map { String(text[$0]) } ?? "" }
    }
}
