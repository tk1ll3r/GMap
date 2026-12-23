import Foundation

/// Motorbikes may not use expressways in Vietnam, except for a few stretches with a lane for them.
/// The route engines let them on to every one: the map marks the open stretches and says nothing about the closed ones.
public struct Expressways: Sendable {
    /// Lines of the open stretches.
    let open: [[Coord]]
    /// How far a route may be drawn from the open line.
    private static let reach = 30.0

    init(_ open: [[Coord]] = []) { self.open = open.filter { $0.count > 1 } }
    /// Made by scripts/update_expressways.py. Without it every expressway counts as closed.
    public static let bundled: Expressways = Bundle.module.url(forResource: "expressways", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? Expressways(json: $0) } ?? Expressways()
    init(json: Data) throws {
        struct File: Decodable { let open: [String] }
        self.init(try JSONDecoder().decode(File.self, from: json).open.compactMap(Geo.decodePolyline6))
    }

    /// Whether a motorbike may ride all of a route. An expressway that is not known to be open counts as closed.
    public func allows(_ route: Route) -> Bool {
        guard route.hasHighway else { return true }
        let parts = route.maneuvers.indices.filter { route.maneuvers[$0].isHighway }
        // The answer speaks of an expressway without saying where.
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { i in
            let from = route.maneuvers[i].at, to = i + 1 < route.maneuvers.count ? route.maneuvers[i + 1].at : route.length
            let spots = stride(from: from, through: to, by: 25).map { route.position(at: $0).0 }
            // The ends lie on the roads before and after.
            return Double(spots.filter(isOpen).count) >= Double(spots.count) * 0.9 - 2
        }
    }
    private func isOpen(_ c: Coord) -> Bool {
        open.contains { line in zip(line, line.dropFirst()).contains { Geo.away(c, from: $0, to: $1) <= Self.reach } }
    }
}
