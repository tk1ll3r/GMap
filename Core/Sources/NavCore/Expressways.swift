import Foundation

/// Motorbikes may not use expressways in Vietnam, except for a few stretches with a lane for them.
/// The route engines let them on to every one: the map marks the open stretches and says nothing about the closed ones.
public struct Expressways: Sendable {
    /// Lines of the open stretches.
    let open: [[Coord]]
    /// The corners of a box round each of them: a long route has thousands of places to look up.
    private let boxes: [(low: Coord, high: Coord)]
    /// How far a route may be drawn from the open line.
    private static let reach = 30.0

    init(_ open: [[Coord]] = []) {
        self.open = open.filter { $0.count > 1 }
        boxes = self.open.map { line in
            let lat = line.map(\.lat), lon = line.map(\.lon), room = Self.reach / Geo.metersPerDegree * 1.5
            return (Coord(lat.min()! - room, lon.min()! - room), Coord(lat.max()! + room, lon.max()! + room))
        }
    }
    /// Made by scripts/data/update_expressways.py. Without it every expressway counts as closed.
    public static let bundled: Expressways = Bundle.module.url(forResource: "expressways", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? Expressways(json: $0) } ?? Expressways()
    init(json: Data) throws {
        struct File: Decodable { let open: [String] }
        self.init(try JSONDecoder().decode(File.self, from: json).open.compactMap(Geo.decodePolyline6))
    }

    /// Whether a motorbike may ride all of a route. An expressway that is not known to be open counts as closed.
    public func allows(_ route: Route) -> Bool { closed(on: route).isEmpty }
    /// Places on every closed stretch of a route, one for about each 2 km: a request can leave out the roads there.
    public func ways(round routes: [Route]) -> [Coord] {
        routes.flatMap { route in
            // Without knowing where the expressway is there is nothing to leave out.
            closed(on: route).filter { $0 != 0...route.length }.flatMap { part -> [Coord] in
                let length = part.upperBound - part.lowerBound, n = max(Int(length / 2000), 1)
                return (0..<n).map { route.position(at: part.lowerBound + length * (Double($0) + 0.5) / Double(n)).0 }
            }
        }
    }
    /// Metres from the start of the route.
    func closed(on route: Route) -> [ClosedRange<Double>] {
        guard route.hasHighway else { return [] }
        let parts = route.maneuvers.indices.filter { route.maneuvers[$0].isHighway }
        // The answer speaks of an expressway without saying where.
        guard !parts.isEmpty else { return [0...route.length] }
        return parts.compactMap { i in
            let from = route.maneuvers[i].at, to = i + 1 < route.maneuvers.count ? route.maneuvers[i + 1].at : route.length
            let spots = stride(from: from, through: to, by: 25).map { route.position(at: $0).0 }
            // The ends lie on the roads before and after.
            return Double(spots.filter(isOpen).count) >= Double(spots.count) * 0.9 - 2 ? nil : from...max(from, to)
        }
    }
    private func isOpen(_ c: Coord) -> Bool {
        zip(open, boxes).contains { line, box in
            box.low.lat <= c.lat && c.lat <= box.high.lat && box.low.lon <= c.lon && c.lon <= box.high.lon
                && zip(line, line.dropFirst()).contains { Geo.away(c, from: $0, to: $1) <= Self.reach }
        }
    }
}
