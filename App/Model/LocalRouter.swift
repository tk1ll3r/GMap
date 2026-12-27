import Foundation
import NavCore
import UniformTypeIdentifiers
import Valhalla

/// Files with the roads of a region, made by scripts/data/build_roads.sh. The rider copies them into the app's folder,
/// by cable or with the Files app.
@MainActor
final class RoadFiles: ObservableObject {
    struct File: Identifiable, Equatable {
        let url: URL, bytes: Int, changed: Date
        /// nil when the file is no good; `problem` says why.
        let roads: RoadData?, problem: String?
        var id: URL { url }
    }
    @Published private(set) var files: [File] = []
    @Published private(set) var copying = false
    @Published var problem: String?

    static let type = UTType(filenameExtension: "tar") ?? .data
    private nonisolated static let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    init() {
        #if targetEnvironment(simulator)
        // Tests hand over a small file this way.
        if let path = UserDefaults.standard.string(forKey: "roads") {
            let from = URL(fileURLWithPath: path)
            try? FileManager.default.copyItem(at: from, to: Self.folder.appendingPathComponent(from.lastPathComponent))
        }
        #endif
        Task { await scan() }
    }
    func scan() async {
        let found = await Task.detached(priority: .userInitiated) { Self.look() }.value
        if found != files { files = found }
        await LocalRouter.shared.use(found)
    }
    private nonisolated static func look() -> [File] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        return all.filter { $0.pathExtension.lowercased() == "tar" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { url in
            var url = url
            let facts = try? url.resourceValues(forKeys: keys)
            // Hundreds of megabytes that the rider has elsewhere do not belong in the backup.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
            var roads: RoadData?, problem: String?
            do { roads = try RoadData.read(url) } catch RoadData.Problem.cutShort { problem = "Tệp chưa chép xong hoặc bị thiếu." } catch {
                problem = "Đây không phải dữ liệu đường của GNavi."
            }
            return File(url: url, bytes: facts?.fileSize ?? 0, changed: facts?.contentModificationDate ?? .distantPast, roads: roads, problem: problem)
        }
    }
    /// From the Files app into the app's own folder.
    func copy(_ from: URL) {
        guard !copying else { return }
        copying = true
        problem = nil
        Task {
            let error = await Task.detached(priority: .userInitiated) { () -> Error? in
                let open = from.startAccessingSecurityScopedResource()
                defer { if open { from.stopAccessingSecurityScopedResource() } }
                let to = Self.folder.appendingPathComponent(from.lastPathComponent)
                do {
                    if FileManager.default.fileExists(atPath: to.path) { try FileManager.default.removeItem(at: to) }
                    try FileManager.default.copyItem(at: from, to: to)
                    return nil
                } catch { return error }
            }.value
            problem = error?.localizedDescription
            await scan()
            copying = false
        }
    }
    func delete(_ file: File) {
        try? FileManager.default.removeItem(at: file.url)
        Task { await scan() }
    }
}

/// Finds routes and speed limits with the roads on this phone. Speaks Valhalla's language, like the public server.
actor LocalRouter {
    static let shared = LocalRouter()
    private var files: [RoadFiles.File] = []
    private var open: (file: RoadFiles.File, engine: Valhalla)?

    func use(_ found: [RoadFiles.File]) {
        // The newest map first, then the one that reaches further.
        files = found.filter { $0.roads != nil }.sorted { ($0.roads!.date, $0.bytes) > ($1.roads!.date, $1.bytes) }
        if let now = open?.file, !files.contains(now) { open = nil }
    }
    private func file(_ points: [Coord]) -> RoadFiles.File? { files.first { file in points.allSatisfy { file.roads!.covers($0) } } }
    func knows(_ points: [Coord]) -> Bool { file(points) != nil }

    /// `path`: "route" or "trace_attributes". The answer and a status as the server would give it; nil without roads there.
    func ask(_ path: String, _ body: Data, for points: [Coord]) -> (Data, Int)? {
        guard let file = file(points) else { return nil }
        let started = Date(), question = String(decoding: body, as: UTF8.self)
        do {
            let engine = try engine(file)
            let answer = try path == "route" ? engine.route(rawRequest: question) : engine.traceAttributes(rawRequest: question)
            Journal.add(.route, "Hỏi trên máy: \(path), \(Int(-started.timeIntervalSinceNow * 1000)) ms")
            return (Data(answer.utf8), 200)
        } catch {
            Journal.add(.route, "Hỏi trên máy: \(path), \(error.localizedDescription)")
            return open == nil ? nil : (Data(), 400)
        }
    }
    private func engine(_ file: RoadFiles.File) throws -> Valhalla {
        if let open, open.file == file { return open.engine }
        open = nil
        guard let plan = Bundle.main.url(forResource: "valhalla", withExtension: "json"),
              var config = try JSONSerialization.jsonObject(with: Data(contentsOf: plan)) as? [String: Any], var roads = config["mjolnir"] as? [String: Any]
        else { throw ServiceError.busy }
        // The app's folder has another name after every installation.
        roads["tile_extract"] = file.url.path
        config["mjolnir"] = roads
        let to = FileManager.default.temporaryDirectory.appendingPathComponent("valhalla.json")
        try JSONSerialization.data(withJSONObject: config).write(to: to)
        let engine = try Valhalla(configPath: to.path)
        open = (file, engine)
        return engine
    }
}
