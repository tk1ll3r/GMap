import Foundation
import NavCore

/// A piece of the map that stays on the phone: what a frame on the screen shows, or what lies along a route.
public struct OfflineArea: Codable, Equatable, Identifiable, Sendable {
    /// OpenFreeMap's limits for one download. More takes several, each started by the user: openfreemap.org.
    public static let mostTiles = 3000, mostBytes = 50_000_000, mostAtOnce = 4
    /// A frame larger than this many tiles is a mistake rather than a wish.
    public static let mostEver = 4 * mostTiles

    public let id: UUID
    public var name: String
    /// The corners of the frame.
    private let southWest: Coord, northEast: Coord
    /// Along a route: its points, a few hundred metres apart. Empty for a frame.
    private let along: [Coord]
    /// Tiles from before this moment are to be fetched again.
    public private(set) var since = Date.distantPast
    /// When the last of its tiles arrived; nil while some are missing.
    public private(set) var finishedAt: Date?

    public init(name: String, _ a: Coord, _ b: Coord) {
        id = UUID()
        self.name = name
        southWest = Coord(min(a.lat, b.lat), min(a.lon, b.lon))
        northEast = Coord(max(a.lat, b.lat), max(a.lon, b.lon))
        along = []
    }
    public init(name: String, along route: Route) {
        id = UUID()
        self.name = name
        along = stride(from: 0, to: route.length, by: 400).map { route.position(at: $0).0 } + [route.position(at: route.length).0]
        southWest = Coord(along.map(\.lat).min()!, along.map(\.lon).min()!)
        northEast = Coord(along.map(\.lat).max()!, along.map(\.lon).max()!)
    }

    public mutating func finish(_ now: Date) { finishedAt = now }
    /// Asks for a newer map of the same area. Until it is there, the old one serves.
    public mutating func renew(_ now: Date) {
        since = now
        finishedAt = nil
    }

    public var center: Coord { along.isEmpty ? Coord((southWest.lat + northEast.lat) / 2, (southWest.lon + northEast.lon) / 2) : along[along.count / 2] }

    /// Width and height of the frame in metres.
    public var size: (Double, Double) {
        let middle = (southWest.lat + northEast.lat) / 2
        return (Geo.distance(Coord(middle, southWest.lon), Coord(middle, northEast.lon)), Geo.distance(southWest, Coord(northEast.lat, southWest.lon)))
    }
    /// Downloads that the user has to start one after the other.
    public var rounds: Int { (count + Self.mostTiles - 1) / Self.mostTiles }

    /// Columns and rows of the most detailed tiles in the frame.
    private var frame: (x: ClosedRange<Int>, y: ClosedRange<Int>) {
        let n = 1 << MapCell.tileZoom
        let low = MapFrame.flat(Coord(northEast.lat, southWest.lon)) * Double(n), high = MapFrame.flat(Coord(southWest.lat, northEast.lon)) * Double(n)
        func whole(_ v: Double) -> Int { min(max(Int(v), 0), n - 1) }
        return (whole(low.x)...max(whole(high.x), whole(low.x)), whole(low.y)...max(whole(high.y), whole(low.y)))
    }
    /// How many tiles there are, without listing them: a frame may be large while it is being chosen.
    public var count: Int {
        guard along.isEmpty else { return tiles.count }
        let (x, y) = frame
        return (0...MapCell.tileZoom).reduce(0) { $0 + ((x.upperBound >> $1) - (x.lowerBound >> $1) + 1) * ((y.upperBound >> $1) - (y.lowerBound >> $1) + 1) }
    }
    /// From the whole world down to single streets, so that a download cut short still leaves a usable map.
    public var tiles: [VectorTile.Place] {
        let top = MapCell.tileZoom
        var fine: Set<SIMD2<Int>> = []
        if along.isEmpty {
            let (x, y) = frame
            for column in x { for row in y { fine.insert(SIMD2(column, row)) } }
        } else {
            // Room for the glass of the Band and for a detour around a block.
            let n = Double(1 << top)
            for c in along {
                let room = 1800 * n / (40_075_016.686 * cos(c.lat * .pi / 180)), p = MapFrame.flat(c) * n
                for column in Int(p.x - room)...Int(p.x + room) { for row in Int(p.y - room)...Int(p.y + room) { fine.insert(SIMD2(column, row)) } }
            }
        }
        var out: [VectorTile.Place] = []
        for zoom in 0...top {
            let level = Set(fine.map { SIMD2($0.x >> (top - zoom), $0.y >> (top - zoom)) })
            out += level.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.map { VectorTile.Place(zoom: zoom, x: $0.x, y: $0.y) }
        }
        return out
    }
}

/// What the iPhone's map asks OpenFreeMap for, recognised by its address.
public enum MapResource: Hashable, Sendable {
    public static let host = "tiles.openfreemap.org"
    case tile(VectorTile.Place)
    /// Letters, icons, and the note that says where the tiles are. Named so that it can be a file.
    case part(String)
    /// That note: it changes every week.
    public static let planet = part("planet")

    public init?(_ url: URL) {
        guard url.host == Self.host else { return nil }
        let steps = url.path.split(separator: "/").map(String.init)
        guard let last = steps.last else { return nil }
        // planet/20261220_080001_pt/14/13047/7698.pbf: the date changes every week, the place does not.
        if steps.count == 5, steps[0] == "planet", last.hasSuffix(".pbf"), let zoom = Int(steps[2]), let x = Int(steps[3]), let y = Int(last.dropLast(4)) {
            self = .tile(VectorTile.Place(zoom: zoom, x: x, y: y))
        } else {
            self = .part(steps.joined(separator: "_"))
        }
    }

    /// The parts that a map of Vietnam needs in any style.
    public static func parts(_ styles: [Data]) -> [URL] {
        var out: Set<String> = []
        func fonts(_ value: Any?) -> [String] {
            guard let list = value as? [Any] else { return [] }
            if let names = list as? [String], names.first?.hasPrefix("Noto") == true { return [names.joined(separator: ",")] }
            return list.flatMap(fonts)
        }
        for data in styles {
            guard let style = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            for case let source as [String: Any] in (style["sources"] as? [String: Any] ?? [:]).values { if let url = source["url"] as? String { out.insert(url) } }
            if let sprite = style["sprite"] as? String { for end in [".json", ".png", "@2x.json", "@2x.png"] { out.insert(sprite + end) } }
            guard let letters = style["glyphs"] as? String else { continue }
            for case let layer as [String: Any] in style["layers"] as? [Any] ?? [] {
                for font in fonts((layer["layout"] as? [String: Any])?["text-font"]) {
                    // Latin, Vietnamese, accents that stand alone, and punctuation.
                    for range in ["0-255", "256-511", "512-767", "768-1023", "7680-7935", "8192-8447"] {
                        out.insert(letters.replacingOccurrences(of: "{fontstack}", with: font.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? font)
                            .replacingOccurrences(of: "{range}", with: range))
                    }
                }
            }
        }
        return out.sorted().compactMap(URL.init)
    }
}
