import Foundation

/// Where a place is that somebody shared from Google Maps. The iPhone app shares a name and a number without coordinates,
/// so the page Google serves for maps on other people's websites is asked for that one number.
public enum GooglePlace {
    public static func request(_ id: UInt64) -> URL { URL(string: "https://www.google.com/maps?cid=\(id)&output=embed&hl=vi")! }

    /// `name`: what the link calls the place. nil when the page has no place, or another one than was asked for.
    public static func read(_ page: String, id: UInt64, name: String) -> SavedPlace? {
        // ["0x31752f…:0x5e26…","Name, address",[10.78,106.69],"6784…"],"Name"
        let words = #""((?:[^"\\]|\\.)*+)""#
        let pattern = #"\["0x[0-9a-f]+:0x([0-9a-f]{1,16})","# + words + #",\[(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)\](?:,"\d+")?\](?:,"# + words + ")?"
        guard let m = SharedLink.match(pattern, page), let lat = Double(m[3]), let lon = Double(m[4]) else { return nil }
        let c = Coord(lat, lon), full = plain(m[2]), title = plain(m[5])
        guard c.isValid, c != Coord(0, 0), !full.isEmpty, fits(full, asked: name, isSame: UInt64(m[1], radix: 16) == id) else { return nil }
        guard !title.isEmpty, let end = full.range(of: title)?.upperBound else {
            let (first, rest) = split(full)
            return SavedPlace(name: title.isEmpty ? first : title, address: title.isEmpty ? rest : full, coord: c)
        }
        return SavedPlace(name: title, address: full[end...].trimmingCharacters(in: CharacterSet(charactersIn: ", ")), coord: c)
    }

    /// For a house it does not know Google may answer with the whole town, or with a neighbour.
    static func fits(_ full: String, asked name: String, isSame: Bool) -> Bool {
        guard name.first?.isNumber == true, let number = name.lowercased().split(whereSeparator: { " ,+".contains($0) }).first else { return isSame }
        return full.lowercased().split(whereSeparator: { " ,+".contains($0) }).contains(number)
    }

    /// "Name, address" in two.
    public static func split(_ text: String) -> (name: String, address: String) {
        guard let comma = text.firstIndex(of: ",") else { return (text, "") }
        return (text[..<comma].trimmingCharacters(in: .whitespaces), text[text.index(after: comma)...].trimmingCharacters(in: .whitespaces))
    }

    /// What to look for when Google does not tell. The search finds nothing for a whole line with ward, postcode and country,
    /// and much for a name with its city.
    public static func search(for text: String) -> String {
        let name = split(text).name
        let folded = HouseAddress.fold(text)
        let city = [("ho chi minh", "Hồ Chí Minh"), ("hcm", "Hồ Chí Minh"), ("ha noi", "Hà Nội"), ("hanoi", "Hà Nội"), ("da nang", "Đà Nẵng"), ("hai phong", "Hải Phòng"), ("can tho", "Cần Thơ")]
            .first { folded.contains($0.0) }?.1
        // Elsewhere the last part without its postcode is the province.
        let parts = text.split(separator: ",").dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !["viet nam", "vietnam"].contains(HouseAddress.fold($0)) }
        let end = city ?? parts.last?.replacingOccurrences(of: #"\s*\d{5,6}$"#, with: "", options: .regularExpression)
        guard let end, !end.isEmpty, !name.localizedCaseInsensitiveContains(end) else { return name }
        return "\(name), \(end)"
    }

    private static func plain(_ text: String) -> String {
        (try? JSONDecoder().decode([String].self, from: Data("[\"\(text)\"]".utf8)))?.first ?? text
    }
}
