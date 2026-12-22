import BandLink
import Foundation
import NavCore

/// The names on the stored tiles, to look for places without a network.
public struct PlaceIndex: Sendable {
    public struct Entry: Equatable, Sendable {
        public let name: String
        /// "Quán cà phê", "Đường"; empty when there is no good word.
        public let kind: String
        public let coord: Coord
        /// The name in plain small letters, with a space before each word.
        fileprivate let plain: String
    }
    public private(set) var entries: [Entry] = []
    public init() {}

    public mutating func add(_ tile: Bytes, at place: VectorTile.Place) {
        for (name, kind, spot) in VectorTile.names(tile) {
            let n = Double(1 << place.zoom)
            entries.append(Entry(name, kind, MapFrame.coord((SIMD2(Double(place.x), Double(place.y)) + SIMD2<Double>(spot)) / n)))
        }
    }
    public mutating func add(_ other: PlaceIndex) { entries += other.entries }
    /// Forgets what stood on these tiles.
    public mutating func remove(_ tiles: Set<VectorTile.Place>) { entries.removeAll { tiles.contains(VectorTile.Place(at: $0.coord)) } }
    /// A street appears on every tile it crosses, in many pieces: one every few hundred metres is enough.
    public mutating func tidy() {
        var seen: [String: [Coord]] = [:]
        entries = entries.filter { e in
            let key = e.kind + "\t" + e.plain, apart = e.kind == Self.street ? 1500.0 : 60
            if (seen[key] ?? []).contains(where: { Geo.distance($0, e.coord) < apart }) { return false }
            seen[key, default: []].append(e.coord)
            return true
        }
    }
    static let street = "Đường", busStop = "Trạm xe buýt"

    /// All words have to be there, each as the beginning of a word; accents do not matter.
    public func find(_ text: String, near: Coord?, most: Int = 15) -> [Entry] {
        let words = Self.plain(text).split(separator: " ").map { " " + $0 }
        guard !words.isEmpty else { return [] }
        let whole = Self.plain(text)
        return entries.lazy.filter { e in words.allSatisfy { e.plain.contains($0) } }
            .map { e -> (Entry, Double) in
                // A name that starts with the question comes before one that only contains it, unless it is far away.
                let far = near.map { Geo.distance($0, e.coord) } ?? 0
                // Bus stops are named after the place they serve; that place is what people look for.
                return (e, far + (e.plain == whole ? 0 : e.plain.hasPrefix(whole) ? 2000 : 10_000) + (e.kind == Self.busStop ? 1500 : 0))
            }
            .sorted { $0.1 < $1.1 }.prefix(most).map(\.0)
    }

    static func plain(_ text: String) -> String {
        let letters = text.lowercased().replacingOccurrences(of: "đ", with: "d").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return letters.split { !$0.isLetter && !$0.isNumber }.reduce("") { $0 + " " + $1 }
    }

    // MARK: On disk: a line for each place

    public var data: Data {
        Data(entries.map { [$0.name, $0.kind, String(format: "%.5f", $0.coord.lat), String(format: "%.5f", $0.coord.lon)].joined(separator: "\t") }.joined(separator: "\n").utf8)
    }
    public mutating func add(_ data: Data) {
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count == 4, let lat = Double(f[2]), let lon = Double(f[3]) else { continue }
            entries.append(Entry(String(f[0]), String(f[1]), Coord(lat, lon)))
        }
    }
}

extension PlaceIndex.Entry {
    fileprivate init(_ name: String, _ kind: String, _ coord: Coord) {
        self.name = name.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        self.kind = kind
        self.coord = coord
        plain = PlaceIndex.plain(name)
    }
}
