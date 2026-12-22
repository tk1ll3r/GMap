import BandMap
import Foundation
import NavCore

/// Riding without a route: the street's name comes from the map, its speed limit from Valhalla.
@MainActor
final class RoadReader {
    private(set) var name: String?
    private(set) var limit: SpeedSection?
    private var probe = RoadProbe()
    /// The street the limit belongs to.
    private var askedName: String?
    private var tile: (place: VectorTile.Place, tile: VectorTile)?
    private var loading: VectorTile.Place?
    private var work: Task<Void, Never>?

    func update(_ fix: Fix, vehicle: Vehicle) {
        read(fix)
        guard let trail = probe.update(fix, newRoad: name != askedName) else { return }
        let asked = name
        askedName = name
        work?.cancel()
        work = Task {
            guard let road = try? await Services.road(trail, vehicle: vehicle), !Task.isCancelled else { return }
            limit = road.limit
            // The map may have nothing here: no tile yet, or a street without a name on it.
            if asked == nil, let found = road.name { name = found; askedName = found }
        }
    }
    func stop() {
        work?.cancel()
        name = nil
        limit = nil
        askedName = nil
        tile = nil
        probe = RoadProbe()
    }

    private func read(_ fix: Fix) {
        let place = VectorTile.Place(at: fix.coord)
        if let tile, tile.place == place {
            // Standing still says nothing about the direction, so the last name stays.
            if (fix.speed ?? 0) >= 1.5, fix.accuracy <= 40, let found = tile.tile.street(at: fix.coord, heading: fix.course) { name = found }
        } else if loading != place {
            loading = place
            Task {
                let found = await TileStore.shared.tile(place)
                guard loading == place else { return }
                loading = nil
                tile = found.map { (place, $0) }
            }
        }
    }
}
