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
        if let link, let end = destination(in: link, asksGoogle: asksGoogle) { return end }
        // Without exact coordinates the number is worth more than the middle of the map view.
        if asksGoogle, let link, isGoogle(link), coordinate(in: text, orView: false) == nil, let id = number(in: plain(link.absoluteString)) {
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

    /// What stands beside the link: often the name and the address, one below the other.
    public static func words(in text: String) -> String {
        let lines = text.replacingOccurrences(of: link, with: "\n", options: [.regularExpression, .caseInsensitive]).components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",:").union(.whitespaces)) }
        return String(lines.filter { !$0.isEmpty && $0.lowercased() != "google maps" }.joined(separator: ", ").prefix(200))
    }
    private static let link = #"(?:https?|geo|comgooglemaps)://?[^\s<>"]+"#
    private static func plain(_ text: String) -> String { text.removingPercentEncoding ?? text }

    static func isGoogle(_ url: URL) -> Bool {
        (url.host?.lowercased() ?? "").range(of: #"(^|\.)google\.[a-z]{2,3}(\.[a-z]{2})?$"#, options: .regularExpression) != nil
    }
    /// The second half of a pair such as 0x31752f6a86db62e3:0x5e26be111bfd42e3, which is the place itself.
    /// Pairs before the last one are from what was looked at earlier.
    private static func number(in link: String) -> UInt64? {
        let id = match(#"(?:!1s|[?&]ftid=)0x[0-9a-f]+:0x([0-9a-f]{1,16})(?![0-9a-f])(?!.*!1s0x[0-9a-f]+:0x)"#, link).flatMap { UInt64($0[1], radix: 16) }
            ?? match(#"[?&]cid=(\d+)"#, link).flatMap { UInt64($0[1]) }
            ?? match(#"[?&](?:query|destination)_place_id=(ChIJ[\w-]{23})(?![\w-])"#, link).flatMap { number(placeID: $0[1]) }
        return id == 0 ? nil : id
    }
    /// ChIJlclXM5WrNTERDqL5tGu_ugE, as websites write it, is the same pair in base64.
    private static func number(placeID: String) -> UInt64? {
        let text = placeID.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="
        guard let bytes = Data(base64Encoded: text).map({ [UInt8]($0) }), bytes.count == 20, bytes[11] == 0x11 else { return nil }
        return bytes[12...].reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }
    /// The end of a way: /maps/dir/start/stop/end/@…/data=…
    private static func destination(in link: URL, asksGoogle: Bool) -> Found? {
        let halves = link.absoluteString.components(separatedBy: "/maps/dir/")
        guard halves.count > 1, let path = halves[1].components(separatedBy: "?").first else { return nil }
        let stops = path.components(separatedBy: "/").prefix { !$0.hasPrefix("@") && !$0.hasPrefix("data=") && !$0.hasPrefix("am=") }
        guard let last = stops.last(where: { !$0.isEmpty }) else { return nil }
        let name = (last.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? last).trimmingCharacters(in: .whitespaces)
        if let c = coordinate(in: name) { return .point(c, name: nil) }
        // A stop of which nothing more is known is written !1m0. What comes behind the last of these is about the end.
        let data = plain(path).components(separatedBy: "!1m0").last ?? ""
        // Here the longitude comes first.
        if let m = match(#"!1d(-?\d{1,3}\.\d+)!2d(-?\d{1,2}\.\d+)(?!.*!1d-?\d)"#, data), let lon = Double(m[1]), let lat = Double(m[2]), Coord(lat, lon).isValid {
            return .point(Coord(lat, lon), name: name)
        }
        if asksGoogle, isGoogle(link), let id = number(in: data) { return .google(id, name: name) }
        return name.count >= 2 ? .name(name) : nil
    }

    /// `orView`: the middle of the map view will do when there is nothing better.
    public static func coordinate(in text: String, orView: Bool = true) -> Coord? {
        let decoded = plain(text)
        let exact = [
            #"!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)"#,
            #"[?&](?:q|query|daddr|destination|coordinate)=(?:loc:)?(-?\d{1,2}\.\d+),\s*\+?(-?\d{1,3}\.\d+)"#,
            #"/maps/(?:search|place|dir/)/?(-?\d{1,2}\.\d+),\s*\+?(-?\d{1,3}\.\d+)"#,
            #"geo:(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)"#,
            #"^\s*\(?(-?\d{1,2}\.\d+)\s*[,; ]\s*(-?\d{1,3}\.\d+)\)?\s*$"#,
        ]
        // Apple means the place with ll, Google only the view.
        let view = [#"[?&]s?ll=(-?\d{1,2}\.\d+),\s*\+?(-?\d{1,3}\.\d+)"#, #"@(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)"#]
        func first(_ patterns: [String]) -> Coord? {
            for pattern in patterns {
                guard let m = match(pattern, decoded), let lat = Double(m[1]), let lon = Double(m[2]) else { continue }
                let c = Coord(lat, lon)
                // geo:0,0?q=… carries its place in q.
                if c.isValid, c != Coord(0, 0) { return c }
            }
            return nil
        }
        return first(exact) ?? degrees(in: decoded) ?? (orView ? first(view) : nil)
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
        // In a message a full stop or a bracket may follow.
        match(link, text).flatMap { URL(string: $0[0].trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)]}”»"))) }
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
