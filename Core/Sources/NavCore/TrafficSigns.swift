import Foundation

/// A traffic sign Mapillary detected in street imagery, as in `traffic-signs.json`.
public struct TrafficSign: Equatable, Sendable {
    public enum Category: String, CaseIterable, Sendable { case regulatory, warning, information, complementary, other }

    public let coord: Coord
    /// Mapillary's class, e.g. `regulatory--maximum-speed-limit-60--g1`.
    public let value: String
    public let category: Category
    /// Posted speed in km/h for a speed-limit sign.
    public let limit: Int?

    public init(value: String, coord: Coord) {
        self.value = value
        self.coord = coord
        let parts = value.components(separatedBy: "--")
        category = Category(rawValue: parts.first ?? "") ?? .other
        let prefix = "maximum-speed-limit-"
        let name = parts.count > 1 ? parts[1] : ""
        limit = name.hasPrefix(prefix) ? Int(name.dropFirst(prefix.count)).flatMap { (5...130).contains($0) ? $0 : nil } : nil
    }

    /// Name of the picture the map draws for this sign.
    public var icon: String { limit.map { "sign-limit-\($0)" } ?? "sign-\(category.rawValue)" }
}

public struct SignStore: Sendable {
    public let signs: [TrafficSign]

    public init(_ signs: [TrafficSign] = []) { self.signs = signs }

    public init(json: Data) throws {
        struct File: Decodable { let features: [Feature] }
        struct Feature: Decodable { let geometry: Geometry; let properties: Properties }
        struct Geometry: Decodable { let coordinates: [Double] }
        struct Properties: Decodable { let value: String }
        let features = try JSONDecoder().decode(File.self, from: json).features
        signs = features.compactMap { feature in
            guard feature.geometry.coordinates.count >= 2 else { return nil }
            let coord = Coord(feature.geometry.coordinates[1], feature.geometry.coordinates[0])
            guard coord.isValid, !feature.properties.value.isEmpty else { return nil }
            return TrafficSign(value: feature.properties.value, coord: coord)
        }
    }
}
