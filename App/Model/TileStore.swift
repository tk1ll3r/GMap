import BandLink
import BandMap
import Foundation

/// Vector tiles for the Band's map, kept on disk. The map on the iPhone screen has its own store.
actor TileStore {
    static let shared = TileStore()

    private static let index = URL(string: "https://tiles.openfreemap.org/planet")!
    private static let addressKey = "tileAddress"
    private static let goodFor = 30.0 * 86400
    /// About 200 MB.
    private static let most = 800

    private let folder: URL
    private let session: URLSession
    private var addressChecked = Date.distantPast
    private var running: [VectorTile.Place: Task<Bytes?, Never>] = [:]

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        folder = caches.appendingPathComponent("BandTiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpMaximumConnectionsPerHost = 3
        session = URLSession(configuration: c)
    }

    /// nil when there is neither a copy nor a network.
    func tile(_ place: VectorTile.Place) async -> VectorTile? { await bytes(place).flatMap(VectorTile.init) }
    /// Puts tiles on disk for later.
    func fetch(_ places: [VectorTile.Place]) async {
        for place in places where !Task.isCancelled && age(file(place)) == nil { _ = await bytes(place) }
        tidy()
    }

    private func file(_ p: VectorTile.Place) -> URL { folder.appendingPathComponent("\(p.zoom)-\(p.x)-\(p.y).pbf") }
    private func age(_ file: URL) -> TimeInterval? {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date).map { -$0.timeIntervalSinceNow }
    }
    private func bytes(_ place: VectorTile.Place) async -> Bytes? {
        if let task = running[place] { return await task.value }
        let file = file(place)
        let copy = age(file)
        if let copy, copy < Self.goodFor, let data = try? Data(contentsOf: file) { return Bytes(data) }
        let task = Task { () -> Bytes? in
            if let data = await self.download(place) {
                try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                return Bytes(data)
            }
            // An old map is better than none.
            return (try? Data(contentsOf: file)).map(Bytes.init)
        }
        running[place] = task
        let result = await task.value
        running[place] = nil
        return result
    }
    private func download(_ place: VectorTile.Place) async -> Data? {
        guard let address = await address() else { return nil }
        let text = address.replacingOccurrences(of: "{z}", with: "\(place.zoom)").replacingOccurrences(of: "{x}", with: "\(place.x)")
            .replacingOccurrences(of: "{y}", with: "\(place.y)")
        guard let url = URL(string: text), let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
    /// The address carries the date of the map and changes every week.
    private func address() async -> String? {
        let known = UserDefaults.standard.string(forKey: Self.addressKey)
        if let known, addressChecked.timeIntervalSinceNow > -86400 { return known }
        struct Index: Decodable { let tiles: [String] }
        if let (data, _) = try? await session.data(from: Self.index), let found = try? JSONDecoder().decode(Index.self, from: data).tiles.first {
            UserDefaults.standard.set(found, forKey: Self.addressKey)
            addressChecked = Date()
            return found
        }
        return known
    }
    private func tidy() {
        let files = FileManager.default
        guard let all = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil), all.count > Self.most else { return }
        for old in all.sorted(by: { (age($0) ?? 0) > (age($1) ?? 0) }).prefix(all.count - Self.most) { try? files.removeItem(at: old) }
    }
}
