import BandMap
import Foundation
import NavCore

/// Riding without a route: gets what `RoadScout` asks for, the squares of the map around the rider and the limits of the road.
@MainActor
final class RoadReader {
    private var things = (cameras: PlaceStore([]), signs: RoadSignStore([]), vehicle: Vehicle.motorbike)
    private lazy var scout = fresh()
    private var tiles: [VectorTile.Place: VectorTile] = [:]
    private var loading: Set<VectorTile.Place> = []
    private var failedAt: [VectorTile.Place: Date] = [:]
    /// Questions about limits, counted, and the newest one with an answer.
    private var asked = 0, answered = 0
    /// The map of this place could not be loaded.
    private(set) var isBlind = false

    var street: String? { scout.street }
    var limit: SpeedSection? { scout.limit }
    func ahead(_ topics: Set<RoadTopic>) -> [Ahead] { scout.ahead(topics) }
    /// What has to be said now; nil most of the time.
    func say(_ fix: Fix, _ topics: Set<RoadTopic>) -> String? { scout.say(fix, topics) }

    func use(cameras: PlaceStore, signs: RoadSignStore, vehicle: Vehicle) {
        // Limits differ from vehicle to vehicle: what is still on its way is of no use.
        if vehicle != things.vehicle { answered = asked }
        things = (cameras, signs, vehicle)
        scout.change(cameras: cameras, signs: signs, vehicle: vehicle, now: Date())
    }
    func update(_ fix: Fix) {
        let wants = scout.update(fix, tiles: tiles)
        if tiles.count > 9 { tiles = tiles.filter { wants.tiles.contains($0.key) } }
        for place in wants.tiles { load(place) }
        let here = VectorTile.Place(at: fix.coord)
        isBlind = tiles[here] == nil && failedAt[here] != nil
        if let stretch = wants.stretch { ask(stretch) }
    }
    func stop() {
        answered = asked
        scout = fresh()
        tiles = [:]
    }
    private func fresh() -> RoadScout { RoadScout(cameras: things.cameras, signs: things.signs, vehicle: things.vehicle) }

    private func ask(_ stretch: [Coord]) {
        asked += 1
        let number = asked, vehicle = things.vehicle
        Task {
            let found = try? await Services.stretch(stretch, vehicle: vehicle)
            // A slow answer still helps, unless a newer one has overtaken it.
            guard number > answered else { return }
            answered = number
            scout.learn(found, now: Date())
        }
    }
    private func load(_ place: VectorTile.Place) {
        guard tiles[place] == nil, !loading.contains(place), failedAt[place].map({ $0.timeIntervalSinceNow < -30 }) ?? true else { return }
        loading.insert(place)
        Task {
            let tile = await TileStore.shared.tile(place)
            loading.remove(place)
            tiles[place] = tile
            failedAt[place] = tile == nil ? Date() : nil
        }
    }
}
