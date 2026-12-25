import Foundation

/// One answer of the place search, with what the map calls such a place: "tourism" and "theme_park".
public struct SearchHit: Equatable, Sendable {
    public let place: SavedPlace
    public let key: String, value: String
    public init(_ place: SavedPlace, key: String, value: String) { self.place = place; self.key = key; self.value = value }

    var isBusStop: Bool { value == "bus_stop" }
    /// A street comes in many pieces, each an answer of its own.
    var isStreet: Bool { key == "highway" && !isBusStop }
}

/// The server goes by the words and hardly by the way there: for "Suối Tiên" it puts a village 46 km off before the park next door.
/// This puts its answers into an order that suits a rider.
public enum SearchOrder {
    /// What it should leave out. Named pieces of expressways and rails fill the whole list, and nobody can stop at them.
    public static let useless = ["highway:motorway", "highway:motorway_link", "highway:construction", "highway:proposed",
                                 "railway:rail", "railway:subway", "railway:light_rail", "railway:construction", "railway:proposed"]
    /// Whoever writes the name of one of these means it, however far away it is.
    private static let towns: Set<String> = ["city", "town", "suburb", "borough", "municipality", "county", "district", "state", "province", "island",
                                             "administrative", "historic"]
    private static let ranks = ["thanh pho", "tinh", "quan", "huyen", "phuong", "thi xa", "thi tran", "xa"].map { " " + $0 }

    /// Small letters without accents, and a space before each word.
    public static func plain(_ text: String) -> String {
        let letters = text.lowercased().replacingOccurrences(of: "đ", with: "d").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return letters.split { !$0.isLetter && !$0.isNumber }.reduce("") { $0 + " " + $1 }
    }
    /// All words have to be there, each as the beginning of a word.
    private static func holds(_ name: String, _ words: String) -> Bool { words.split(separator: " ").allSatisfy { name.contains(" " + $0) } }
    /// "Long Thành, Đồng Nai": the name ends at the comma.
    private static func wanted(_ words: String) -> String { plain(words.split(separator: ",").first.map(String.init) ?? words) }

    /// `doors`: what the app knows by itself about a house number. The server may have the very house, which somebody has surveyed: that one goes first,
    /// and takes the place of the app's own answer for the same house.
    public static func merge(_ doors: [SavedPlace], _ found: [SavedPlace], words: String) -> (doors: [SavedPlace], found: [SavedPlace]) {
        guard let address = HouseAddress(words) else { return (doors, found) }
        let exact = found.filter { place in
            [place.name, place.address].contains { HouseAddress($0).map { $0.path == address.path && $0.isAlley == address.isAlley && address.street.hasPrefix($0.street) } ?? false }
        }
        return (exact.prefix(3) + doors.filter { door in !exact.contains { Geo.distance($0.coord, door.coord) < 500 } }, found.filter { !exact.prefix(3).contains($0) })
    }
    /// Whether any of them carries the name that was asked for.
    public static func isFound(_ words: String, in hits: [SearchHit]) -> Bool {
        let whole = wanted(words)
        return hits.contains { holds(plain($0.place.name), whole) }
    }
    /// `hits`: as the server ranks them. Without a place its order stays, apart from what is there twice.
    public static func sort(_ hits: [SearchHit], words: String, near: Coord?, most: Int = 15) -> [SavedPlace] {
        let whole = wanted(words)
        let all = hits.enumerated().map { rank, hit -> (hit: SearchHit, name: String, isTown: Bool, cost: Double) in
            let name = plain(hit.place.name), km = near.map { Geo.distance($0, hit.place.coord) / 1000 } ?? 0
            let rest = ranks.first { name.hasPrefix($0 + " ") }.map { String(name.dropFirst($0.count)) }
            if ["place", "boundary"].contains(hit.key), towns.contains(hit.value), name == whole || rest == whole {
                return (hit, name, true, near == nil ? Double(rank) : name == whole ? km * 0.8 : km)
            }
            // Beyond a few kilometres, twice as far counts as much as three places further down the list.
            var far = 3 * log2(1 + km / 5)
            // The very name of a sight or a shop may well be meant from afar; that of a street or a hamlet is common.
            if name == whole, !["highway", "place"].contains(hit.key) { far *= 0.7 }
            // Bus stops are named after the place they serve; that place is what people look for.
            let stop = hit.isBusStop ? 1.5 : 0, stray = rank == 0 || holds(name, whole) ? 0.0 : 12
            return (hit, name, false, Double(rank) + far + stop + stray)
        }
        var kept: [(hit: SearchHit, name: String)] = []
        for one in all.sorted(by: { $0.isTown != $1.isTown ? $0.isTown : $0.cost < $1.cost }) {
            let isTwice = kept.contains {
                $0.name == one.name && $0.hit.isStreet == one.hit.isStreet
                    && Geo.distance($0.hit.place.coord, one.hit.place.coord) < (one.hit.isStreet ? 5000 : 300)
            }
            if !isTwice { kept.append((one.hit, one.name)) }
            if kept.count == most { break }
        }
        return kept.map(\.hit.place)
    }
}
