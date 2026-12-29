import Foundation

/// Signs from a file of the rider's own, with their names and pictures; README.md describes it. For the map only: such a file does not say
/// which way a sign faces, so nothing in it is read out or sent to the Band.
public struct SignData: Equatable, Sendable {
    /// When the map shows them.
    public enum Show: String, CaseIterable, Codable, Sendable {
        /// Already from afar: what one must or must not do.
        case far
        /// From close by: warnings.
        case near
        /// From close by and never during a ride: where one may not park.
        case still
        /// With the cameras, and only when the rider wants to see those. Nobody knows what such a camera is for: nothing warns of it.
        case camera
    }
    public struct Kind: Equatable, Sendable, Decodable {
        public let title: String
        /// What one should know about all signs of this kind.
        public let note: String?
        public let show: Show
        /// nil: the file does not say.
        public let vehicles: Set<Vehicle>?
        /// A PNG.
        public let picture: Data
    }
    public struct Sign: Equatable, Sendable {
        /// Its place in the list of kinds.
        public let kind: Int
        /// The months in which it was first and last seen, such as 202609; 0 when nobody knows.
        let first: Int, last: Int
        /// "Thấy từ tháng 3/2023 đến tháng 9/2026".
        public var seen: String? {
            func month(_ n: Int) -> String? { (1...12).contains(n % 100) && n > 190_000 ? "tháng \(n % 100)/\(n / 100)" : nil }
            guard let last = month(last) else { return nil }
            guard let first = month(first), first != last else { return "Thấy \(last)" }
            return "Thấy từ \(first) đến \(last)"
        }
    }
    /// Signs on one pole, drawn side by side.
    public struct Post: Equatable, Sendable {
        public let coord: Coord
        public let signs: [Sign]
    }
    /// Who has collected the signs, and how.
    public let source: String, about: String, link: URL?
    public let kinds: [Kind], posts: [Post]
    public var count: Int { posts.reduce(0) { $0 + $1.signs.count } }

    public enum Problem: Error { case noSigns }

    private struct File: Decodable { let source: String, about: String?, link: URL?, kinds: [Kind], posts: [Row] }
    /// [lat, lon], then [kind, first, last] for each sign.
    private struct Row: Decodable {
        let coord: Coord, signs: [Sign]
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            coord = Coord(try c.decode(Double.self), try c.decode(Double.self))
            var signs: [Sign] = []
            while !c.isAtEnd {
                let sign = try c.decode([Int].self), months = sign.dropFirst()
                guard let kind = sign.first else { continue }
                signs.append(Sign(kind: kind, first: months.first ?? 0, last: months.last ?? 0))
            }
            self.signs = signs
        }
    }
    public init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        source = file.source
        about = file.about ?? ""
        link = file.link
        kinds = file.kinds
        posts = file.posts.compactMap { row in
            let signs = row.signs.filter { file.kinds.indices.contains($0.kind) }
            return row.coord.isValid && !signs.isEmpty ? Post(coord: row.coord, signs: signs) : nil
        }
        if posts.isEmpty { throw Problem.noSigns }
    }

    /// What somebody in this vehicle has to know; nil: whoever it is.
    public func posts(for vehicle: Vehicle?, _ show: Show) -> [Post] {
        let wanted = kinds.map { kind -> Bool in
            guard kind.show == show else { return false }
            guard let vehicle, let only = kind.vehicles else { return true }
            return only.contains(vehicle)
        }
        return posts.compactMap { post in
            let signs = post.signs.filter { wanted[$0.kind] }
            return signs.isEmpty ? nil : Post(coord: post.coord, signs: signs)
        }
    }
}
