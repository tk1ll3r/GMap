import BandMap
import Foundation
import NavCore

/// Choices kept between launches.
final class Settings: ObservableObject {
    private let store = UserDefaults.standard

    @Published var vehicle: Vehicle { didSet { store.set(vehicle.rawValue, forKey: "vehicle") } }
    @Published var voice: Bool { didSet { store.set(voice, forKey: "voice") } }
    @Published var speedWarning: Bool { didSet { store.set(speedWarning, forKey: "speedWarning") } }
    @Published var cameraWarning: Bool { didSet { store.set(cameraWarning, forKey: "cameraWarning") } }
    @Published var avoidTolls: Bool { didSet { store.set(avoidTolls, forKey: "avoidTolls") } }
    @Published var avoidHighways: Bool { didSet { store.set(avoidHighways, forKey: "avoidHighways") } }
    @Published var avoidFerries: Bool { didSet { store.set(avoidFerries, forKey: "avoidFerries") } }
    @Published var roadStyle: RoadStyle { didSet { store.set(roadStyle.rawValue, forKey: "roadStyle") } }
    /// Turn notices as iPhone notifications, for Mi Fitness to mirror when the direct link is not used.
    @Published var phoneNotices: Bool { didSet { store.set(phoneNotices, forKey: "phoneNotices") } }
    enum Appearance: String, CaseIterable { case system, light, dark }
    @Published var appearance: Appearance { didSet { store.set(appearance.rawValue, forKey: "appearance") } }
    /// nil: light or dark like the rest of the app.
    @Published var mapStyle: MapStyle? { didSet { store.set(mapStyle?.rawValue, forKey: "mapStyle") } }
    @Published var buildings: Bool { didSet { store.set(buildings, forKey: "buildings") } }
    @Published var terrain: Bool { didSet { store.set(terrain, forKey: "terrain") } }
    /// Traffic signs on the map.
    @Published var mapSigns: Bool { didSet { store.set(mapSigns, forKey: "mapSigns") } }
    /// The map seen at a slant: while riding, and at other times.
    @Published var tiltedRide: Bool { didSet { store.set(tiltedRide, forKey: "tiltedRide") } }
    @Published var tiltedMap: Bool { didSet { store.set(tiltedMap, forKey: "tiltedMap") } }
    /// The map glides with the rider instead of jumping from fix to fix. Can be turned off as long as it is being tried out.
    @Published var glides: Bool { didSet { store.set(glides, forKey: "glides") } }
    /// Routes from the roads on this phone even when there is a network.
    @Published var ownRoads: Bool { didSet { store.set(ownRoads, forKey: "ownRoads") } }
    /// Limit, speed and signs on the Band while no ride is on, and whether they are read out.
    @Published var hud: Bool { didSet { store.set(hud, forKey: "hud") } }
    @Published var hudVoice: Bool { didSet { store.set(hudVoice, forKey: "hudVoice") } }
    /// What two shakes of the Band do.
    @Published var shake: ShakePlan { didSet { if shake != oldValue, let data = try? JSONEncoder().encode(shake) { store.set(data, forKey: "shakePlan") } } }
    /// While GNavi is on the glass of the Band, notifications of other apps stay off it.
    @Published var bandQuiet: Bool { didSet { store.set(bandQuiet, forKey: "bandQuiet") } }
    @Published var band: BandLook { didSet { if band != oldValue, let data = try? JSONEncoder().encode(band) { store.set(data, forKey: "bandLook") } } }

    init() {
        store.register(defaults: ["voice": true, "speedWarning": true, "cameraWarning": true, "avoidFerries": true, "buildings": true, "mapSigns": true, "tiltedRide": true, "glides": true,
                                  "hudVoice": true])
        vehicle = store.string(forKey: "vehicle").flatMap(Vehicle.init) ?? .motorbike
        voice = store.bool(forKey: "voice")
        speedWarning = store.bool(forKey: "speedWarning")
        cameraWarning = store.bool(forKey: "cameraWarning")
        avoidTolls = store.bool(forKey: "avoidTolls")
        avoidHighways = store.bool(forKey: "avoidHighways")
        avoidFerries = store.bool(forKey: "avoidFerries")
        // Until 1.4 there was only a switch for fewer big roads.
        roadStyle = store.string(forKey: "roadStyle").flatMap(RoadStyle.init) ?? (store.bool(forKey: "calmRoads") ? .small : .balanced)
        phoneNotices = store.bool(forKey: "phoneNotices")
        appearance = store.string(forKey: "appearance").flatMap(Appearance.init) ?? .dark
        mapStyle = store.string(forKey: "mapStyle").flatMap(MapStyle.init)
        buildings = store.bool(forKey: "buildings")
        terrain = store.bool(forKey: "terrain")
        mapSigns = store.bool(forKey: "mapSigns")
        tiltedRide = store.bool(forKey: "tiltedRide")
        tiltedMap = store.bool(forKey: "tiltedMap")
        glides = store.bool(forKey: "glides")
        ownRoads = store.bool(forKey: "ownRoads")
        hud = store.bool(forKey: "hud")
        hudVoice = store.bool(forKey: "hudVoice")
        // Until 1.8 there was only a switch, for the HUD.
        shake = store.data(forKey: "shakePlan").flatMap { try? JSONDecoder().decode(ShakePlan.self, from: $0) } ?? ShakePlan(isOn: store.bool(forKey: "hudShake"))
        bandQuiet = store.bool(forKey: "bandQuiet")
        band = store.data(forKey: "bandLook").flatMap { try? JSONDecoder().decode(BandLook.self, from: $0) } ?? BandLook()
    }

    var routeOptions: RouteOptions {
        var o = RouteOptions(style: roadStyle, ferries: avoidFerries ? .never : .rarely)
        o.avoidTolls = avoidTolls
        o.avoidHighways = avoidHighways
        return o
    }
}

struct MyCamera: Codable, Identifiable, Equatable {
    var id = UUID()
    var coord: Coord
    var heading: Double?
    var limit: Int?
    /// Missing in files from before 1.2.
    var kind: CameraKind?
    var title: String { limit.map { "Camera tốc độ \($0)" } ?? (kind ?? .other).title }
}

/// Lists saved as JSON in Application Support.
final class Library: ObservableObject {
    @Published private(set) var recents: [SavedPlace] = []
    @Published private(set) var favourites: [SavedPlace] = []
    @Published private(set) var cameras: [MyCamera] = []
    /// Home and work.
    @Published private(set) var spots: [Spot: SavedPlace] = [:]
    enum Spot: String, Codable, CaseIterable, Identifiable {
        case home, work
        var id: String { rawValue }
        var title: String { self == .home ? "Nhà" : "Cơ quan" }
        var symbol: String { self == .home ? "house.fill" : "briefcase.fill" }
    }

    private struct File: Codable { var recents: [SavedPlace]; var favourites: [SavedPlace]; var cameras: [MyCamera]; var spots: [Spot: SavedPlace]? }
    private let url: URL? = {
        let manager = FileManager.default
        guard let folder = try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        else { return nil }
        return folder.appendingPathComponent("library.json")
    }()

    init() {
        guard let url, let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data) else { return }
        recents = file.recents
        favourites = file.favourites
        cameras = file.cameras
        spots = file.spots ?? [:]
    }
    private func save() {
        guard let url, let data = try? JSONEncoder().encode(File(recents: recents, favourites: favourites, cameras: cameras, spots: spots)) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    func visited(_ place: SavedPlace) {
        recents.removeAll { Geo.distance($0.coord, place.coord) < 30 }
        recents = Array(([place] + recents).prefix(20))
        save()
    }
    func isFavourite(_ place: SavedPlace) -> Bool { favourites.contains { Geo.distance($0.coord, place.coord) < 30 } }
    func toggleFavourite(_ place: SavedPlace) {
        if isFavourite(place) { favourites.removeAll { Geo.distance($0.coord, place.coord) < 30 } } else { favourites.append(place) }
        save()
    }
    func clearRecents() { recents = []; save() }
    func set(_ spot: Spot, _ place: SavedPlace?) { spots[spot] = place; save() }
    func add(_ camera: MyCamera) { cameras.append(camera); save() }
    func removeCameras(at offsets: IndexSet) {
        cameras = cameras.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        save()
    }
}

/// The ride in progress, so that it can go on after the app was closed.
enum ResumeStore {
    private static let key = "rideResume"
    static func save(_ ride: RideResume) {
        if let data = try? JSONEncoder().encode(ride) { UserDefaults.standard.set(data, forKey: key) }
    }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
    /// nil when there is none or it is too old.
    static func load(_ now: Date = Date()) -> RideResume? {
        guard let data = UserDefaults.standard.data(forKey: key), let ride = try? JSONDecoder().decode(RideResume.self, from: data),
              ride.isFresh(now) else { return nil }
        return ride
    }
}
