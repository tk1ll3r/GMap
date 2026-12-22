import BandLink
import BandMap
import Foundation
import NavCore
import UIKit

/// The stored map on disk. Reading works from any thread; only `OfflineMaps` writes.
enum OfflineFiles {
    /// Younger than this, a stored piece goes before the network.
    private static let goodFor = 30.0 * 86400

    static let folder: URL = {
        var folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Offline", isDirectory: true)
        for part in ["tiles", "parts"] {
            try? FileManager.default.createDirectory(at: folder.appendingPathComponent(part), withIntermediateDirectories: true)
        }
        // All of it can be downloaded again.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        return folder
    }()
    static func file(_ resource: MapResource) -> URL {
        switch resource {
        case .tile(let p): return folder.appendingPathComponent("tiles/\(p.zoom)-\(p.x)-\(p.y)")
        case .part(let name): return folder.appendingPathComponent("parts/" + name)
        }
    }
    static func date(_ resource: MapResource) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file(resource).path))?[.modificationDate] as? Date
    }
    static func data(_ resource: MapResource) -> Data? {
        guard let packed = try? Data(contentsOf: file(resource)) else { return nil }
        return packed.isEmpty ? packed : try? (packed as NSData).decompressed(using: .zlib) as Data
    }
    /// Only what is young enough to do without the network.
    static func fresh(_ resource: MapResource) -> Data? {
        guard let date = date(resource), date.timeIntervalSinceNow > -goodFor else { return nil }
        return data(resource)
    }
    /// Bytes on disk.
    static func store(_ data: Data, as resource: MapResource) throws -> Int {
        let packed = data.isEmpty ? data : try (data as NSData).compressed(using: .zlib) as Data
        try packed.write(to: file(resource), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return packed.count
    }

    static func missing(_ area: OfflineArea) -> (all: Int, missing: [VectorTile.Place]) {
        let tiles = area.tiles
        return (tiles.count, tiles.filter { (date(.tile($0)) ?? .distantPast) <= area.since })
    }
    static func size(_ area: OfflineArea) -> Int {
        area.tiles.reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: file(.tile($1)).path))?[.size] as? Int ?? 0) }
    }

    // MARK: Names of places, a line each, added while the tiles arrive

    private static let namesStart = "names-"
    static func names(_ area: UUID, old: Bool = false) -> URL { folder.appendingPathComponent("\(namesStart)\(area)\(old ? "-old" : "").tsv") }
    static func append(_ names: PlaceIndex, to file: URL) {
        guard !names.entries.isEmpty else { return }
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        guard let out = try? FileHandle(forWritingTo: file) else { return }
        _ = try? out.seekToEnd()
        try? out.write(contentsOf: names.data + Data("\n".utf8))
        try? out.close()
    }
    static func allNames() -> PlaceIndex {
        var index = PlaceIndex()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(namesStart) { if let data = try? Data(contentsOf: file) { index.add(data) } }
        index.tidy()
        return index
    }

    /// Takes away what no other area needs.
    static func remove(_ area: OfflineArea, others: [OfflineArea]) {
        let needed = others.reduce(into: Set<VectorTile.Place>()) { $0.formUnion($1.tiles) }
        let gone = Set(area.tiles).subtracting(needed)
        for tile in gone { try? FileManager.default.removeItem(at: file(.tile(tile))) }
        for file in [names(area.id), names(area.id, old: true)] {
            // Names on tiles that stay go to one of the areas that keep them.
            if let heir = others.first, let data = try? Data(contentsOf: file) {
                var rest = PlaceIndex()
                rest.add(data)
                rest.remove(gone)
                append(rest, to: names(heir.id))
            }
            try? FileManager.default.removeItem(at: file)
        }
    }
}

/// Looks for places in the stored map.
actor OfflineNames {
    static let shared = OfflineNames()
    private var index: PlaceIndex?

    func find(_ text: String, near: Coord?) -> [SavedPlace] {
        let names = index ?? OfflineFiles.allNames()
        index = names
        return names.find(text, near: near).map { SavedPlace(name: $0.name, address: $0.kind, coord: $0.coord) }
    }
    /// The stored map has changed.
    func forget() { index = nil }
    /// Here, because writing on the main thread would make the screen stutter.
    func append(_ names: PlaceIndex, to file: URL) { OfflineFiles.append(names, to: file) }
}

/// The areas the rider has chosen to keep, and their download.
@MainActor
final class OfflineMaps: ObservableObject {
    struct Download: Equatable { let area: UUID; var done = 0, total = 0 }
    @Published private(set) var areas: [OfflineArea] = []
    @Published private(set) var download: Download?
    @Published private(set) var sizes: [UUID: Int] = [:]
    /// Why the last download stopped too early.
    @Published private(set) var problem: String?
    private var work: Task<Void, Never>?
    private let list = OfflineFiles.folder.appendingPathComponent("areas.json")

    init() {
        if let data = try? Data(contentsOf: list), let known = try? JSONDecoder().decode([OfflineArea].self, from: data) { areas = known }
    }
    private func save() { try? JSONEncoder().encode(areas).write(to: list, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }

    func measure() async {
        for area in areas { sizes[area.id] = await Task.detached(priority: .utility) { OfflineFiles.size(area) }.value }
    }
    func add(_ area: OfflineArea) {
        guard download == nil else { return }
        areas.append(area)
        save()
        start(area.id)
    }
    /// Fetches the area again; until the new tiles are there the old ones serve.
    func renew(_ id: UUID) {
        guard download == nil, let i = areas.firstIndex(where: { $0.id == id }) else { return }
        if areas[i].finishedAt != nil {
            areas[i].renew(Date())
            try? FileManager.default.removeItem(at: OfflineFiles.names(id, old: true))
            try? FileManager.default.moveItem(at: OfflineFiles.names(id), to: OfflineFiles.names(id, old: true))
            save()
        }
        start(id)
    }
    func delete(_ id: UUID) {
        guard let i = areas.firstIndex(where: { $0.id == id }) else { return }
        let running = download?.area == id ? work : nil
        running?.cancel()
        let area = areas.remove(at: i), others = areas
        sizes[id] = nil
        save()
        Task.detached(priority: .utility) {
            await running?.value
            OfflineFiles.remove(area, others: others)
            await OfflineNames.shared.forget()
        }
    }
    func stop() { work?.cancel() }

    /// One round: OpenFreeMap asks for the rest to be a download of its own.
    func start(_ id: UUID) {
        guard download == nil, let area = areas.first(where: { $0.id == id }) else { return }
        problem = nil
        download = Download(area: id)
        // Half a minute more when the app leaves the screen.
        let extra = UIApplication.shared.beginBackgroundTask { [weak self] in self?.work?.cancel() }
        work = Task {
            do {
                let whole = try await fetch(area)
                if whole, let i = areas.firstIndex(where: { $0.id == id }) {
                    areas[i].finish(Date())
                    save()
                    try? FileManager.default.removeItem(at: OfflineFiles.names(id, old: true))
                }
            } catch {
                if !Task.isCancelled, !(error is CancellationError) { problem = error.localizedDescription }
                Journal.add(.app, "Tải bản đồ dừng: \(error.localizedDescription)")
            }
            await OfflineNames.shared.forget()
            download = nil
            if areas.contains(where: { $0.id == id }) { sizes[id] = await Task.detached(priority: .utility) { OfflineFiles.size(area) }.value }
            UIApplication.shared.endBackgroundTask(extra)
        }
    }

    private nonisolated static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.httpMaximumConnectionsPerHost = OfflineArea.mostAtOnce
        c.httpAdditionalHeaders = ["User-Agent": Services.agent]
        return URLSession(configuration: c)
    }()
    private nonisolated static func get(_ url: URL) async throws -> Data {
        for attempt in 1... {
            do {
                guard !Services.isOff else { throw ServiceError.offline }
                let (data, answer) = try await session.data(from: url)
                guard [200, 204].contains((answer as? HTTPURLResponse)?.statusCode) else { throw ServiceError.busy }
                return data
            } catch {
                try Task.checkCancellation()
                if attempt == 3 { throw (error as? URLError)?.code == .notConnectedToInternet ? ServiceError.offline : error is URLError ? ServiceError.busy : error }
                try await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
            }
        }
        throw ServiceError.busy
    }
    /// Bytes on disk.
    private nonisolated static func piece(_ place: VectorTile.Place, _ address: String, names file: URL) async throws -> Int {
        guard let url = TileStore.url(place, address) else { throw ServiceError.busy }
        let data = try await get(url)
        if place.zoom == MapCell.tileZoom {
            var names = PlaceIndex()
            names.add(Bytes(data), at: place)
            // Before the tile: when this is cut off the tile comes again, and names that are there twice count once.
            await OfflineNames.shared.append(names, to: file)
        }
        return try OfflineFiles.store(data, as: .tile(place))
    }

    /// true when the area is complete.
    private func fetch(_ area: OfflineArea) async throws -> Bool {
        // Letters and icons for every style, and the note with this week's address of the tiles.
        for url in MapResource.parts(MapStyle.allCases.compactMap(\.bundled)) {
            guard let part = MapResource(url), part == .planet || OfflineFiles.fresh(part) == nil else { continue }
            _ = try OfflineFiles.store(try await Self.get(url), as: part)
        }
        guard let address = OfflineFiles.data(.planet).flatMap(TileStore.address) else { throw ServiceError.busy }

        let (all, missing) = await Task.detached { OfflineFiles.missing(area) }.value
        var done = all - missing.count, bytes = 0, shown = Date.distantPast
        download = Download(area: area.id, done: done, total: all)
        let names = OfflineFiles.names(area.id)
        var queue = missing.prefix(OfflineArea.mostTiles).makeIterator()
        try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<OfflineArea.mostAtOnce { if let place = queue.next() { group.addTask { try await Self.piece(place, address, names: names) } } }
            while let piece = try await group.next() {
                bytes += piece
                done += 1
                if shown.timeIntervalSinceNow < -0.3 {
                    shown = Date()
                    download?.done = done
                }
                if bytes < OfflineArea.mostBytes, let place = queue.next() { group.addTask { try await Self.piece(place, address, names: names) } }
            }
        }
        Journal.add(.app, "Tải bản đồ: \(done)/\(all) ô, \(bytes / 1000) KB")
        return done == all
    }
}
