import Foundation

/// Reads coordinates that are already in a shared link or text. It never contacts Google.
public enum SharedLink {
    public static func coordinate(in text: String) -> Coord? {
        let decoded = text.removingPercentEncoding ?? text
        // The pin (!3d!4d) is the place itself; @lat,lng is only the middle of the map view.
        let patterns = [
            #"!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)"#,
            #"[?&](?:q|query|ll|sll|daddr|destination)=(?:loc:)?(-?\d{1,2}\.\d+),\s*\+?(-?\d{1,3}\.\d+)"#,
            #"geo:(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)"#,
            #"@(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)"#,
            #"^\s*(-?\d{1,2}\.\d+)\s*[,; ]\s*(-?\d{1,3}\.\d+)\s*$"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let m = regex.firstMatch(in: decoded, range: NSRange(decoded.startIndex..., in: decoded)),
                  let a = Range(m.range(at: 1), in: decoded), let b = Range(m.range(at: 2), in: decoded),
                  let lat = Double(decoded[a]), let lon = Double(decoded[b]) else { continue }
            let c = Coord(lat, lon)
            if c.isValid { return c }
        }
        return nil
    }
}
