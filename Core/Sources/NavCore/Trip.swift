import Foundation

public struct SavedPlace: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var address: String
    public var coord: Coord
    /// The words were looked up for this very point; nobody has asked for them. nil in what was saved before 1.9.
    public var isLookedUp: Bool?
    public init(id: UUID = UUID(), name: String, address: String, coord: Coord, isLookedUp: Bool? = nil) {
        self.id = id; self.name = name; self.address = address; self.coord = coord; self.isLookedUp = isLookedUp
    }
    /// Metres by which a map may be wrong about a house, and those to the house next door.
    static let doubt = 150.0, nextDoor = 20.0
    /// The same place with its pin put right; nil when it has gone so far that this is some other place.
    public func moved(to c: Coord) -> SavedPlace? {
        guard Geo.distance(coord, c) <= (isLookedUp == true ? Self.nextDoor : Self.doubt) else { return nil }
        return SavedPlace(id: id, name: name, address: address, coord: c, isLookedUp: isLookedUp)
    }
}

/// Where the rider is going, and by way of what.
public struct Trip: Codable, Equatable, Sendable {
    public static let maxStops = 5
    /// nil: from where the rider is now.
    public var start: SavedPlace?
    public var stops: [SavedPlace]
    public var destination: SavedPlace
    public init(to destination: SavedPlace, stops: [SavedPlace] = [], start: SavedPlace? = nil) {
        self.destination = destination; self.stops = stops; self.start = start
    }

    /// The points to route through when leaving from `here`.
    public func points(from here: Coord) -> [Coord] { [start?.coord ?? here] + stops.map(\.coord) + [destination.coord] }

    /// What is left of the trip once `passed` stops are behind the rider.
    public func rest(after passed: Int) -> Trip { Trip(to: destination, stops: Array(stops.dropFirst(passed))) }
}

/// A ride that was cut off: the app was closed, or iOS ended it.
public struct RideResume: Codable, Equatable, Sendable {
    /// Save at least this often while riding.
    public static let interval = 30.0
    public let trip: Trip
    /// Missing in rides from before 1.5.
    public let options: RouteOptions?
    public let savedAt: Date
    public init(trip: Trip, options: RouteOptions? = nil, savedAt: Date) { self.trip = trip; self.options = options; self.savedAt = savedAt }

    /// Later than 20 minutes the rider is most likely there, or doing something else.
    public func isFresh(_ now: Date) -> Bool { (0...1200).contains(now.timeIntervalSince(savedAt)) }
}
