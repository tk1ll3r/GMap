import Foundation

/// What a file with the roads of a region says about itself. scripts/data/build_roads.sh makes these files:
/// a tar with Valhalla's index first, then its tiles, then about.json.
public struct RoadData: Codable, Equatable, Sendable {
    public enum Problem: Error { case notRoads, cutShort }

    /// "Miền Nam".
    public let name: String
    /// Day of the map, as in 2026-12-22.
    public let date: String
    /// West, south, east, north.
    public let box: [Double]

    public func covers(_ c: Coord) -> Bool {
        box.count == 4 && c.lon >= box[0] && c.lat >= box[1] && c.lon <= box[2] && c.lat <= box[3]
    }

    /// Goes through the list of contents only. Finds files that were not copied to the end.
    public static func read(_ url: URL) throws -> RoadData {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        var at: UInt64 = 0, tiles = 0
        var about: RoadData?
        while true {
            guard at + 512 <= length else { throw at == 0 ? Problem.notRoads : .cutShort }
            try file.seek(toOffset: at)
            guard let block = try file.read(upToCount: 512), block.count == 512 else { throw Problem.cutShort }
            let head = [UInt8](block)
            if head.allSatisfy({ $0 == 0 }) { break }
            guard head[257..<262].elementsEqual("ustar".utf8) else { throw at == 0 ? Problem.notRoads : .cutShort }
            let name = String(decoding: head[0..<100].prefix { $0 != 0 }, as: UTF8.self)
            guard at > 0 || name == "index.bin",
                  let size = UInt64(String(decoding: head[124..<136].filter { (48...55).contains($0) }, as: UTF8.self), radix: 8) else { throw Problem.notRoads }
            guard at + 512 + size <= length else { throw Problem.cutShort }
            if name.hasSuffix(".gph") { tiles += 1 }
            if name == "about.json", size < 10_000, let text = try file.read(upToCount: Int(size)) { about = try? JSONDecoder().decode(RoadData.self, from: text) }
            at += 512 + (size + 511) / 512 * 512
        }
        guard tiles > 0, let about else { throw Problem.notRoads }
        return about
    }
}
