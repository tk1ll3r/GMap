import Foundation
import NavCore

/// What every GPS fix changes. It stands apart from `AppModel`, which watches over all screens: with these values there, the pages behind the
/// map were worked out again every second of a ride too. Only `AppModel` writes here.
@MainActor
final class RideMoment: ObservableObject {
    @Published var fix: Fix?
    /// Where the phone points; only of use while standing.
    @Published var compass: Double?
    @Published var progress: RideProgress?
    /// The rider follows the route right now, so the map draws them on its line.
    @Published var isOnLine = false
    /// Why there is no next turn to show.
    @Published var note: RideNote?
    /// Seconds and metres to the destination, as known last.
    @Published var remaining: (seconds: Double, meters: Double)?
    /// "GPS yếu" and the like; nil when all is well.
    @Published var problem: String?
    @Published var limit: SpeedSection?
    @Published var camera: CameraAlert?
    /// Signs, cameras and limits on the road ahead of a ride without a route, nearest first.
    @Published var ahead: [Ahead] = []
    /// The street under the wheels while riding without a route.
    @Published var street: String?
    /// In the last metres: the house numbers beside the road, or the way into the alleys.
    @Published var house: String?

    /// Where the map draws the rider. On the route they stick to the road instead of wobbling with the GPS; off it they are where they are.
    var place: Coord? { isOnLine ? progress?.coord ?? fix?.coord : fix?.coord }
    var kph: Double { max(0, (fix?.speed ?? 0) * 3.6) }
}
