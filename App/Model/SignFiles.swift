import Foundation
import NavCore
import UniformTypeIdentifiers

/// Files with signs of the rider's own. They get into the app's folder like those with roads: by cable, or from the Files app.
@MainActor
final class SignFiles: ObservableObject {
    struct File: Identifiable, Equatable {
        let url: URL, changed: Date
        /// nil when the file is no good.
        let signs: SignData?
        var id: URL { url }
        /// The map asks this many times a second.
        static func == (a: File, b: File) -> Bool { a.url == b.url && a.changed == b.changed }
    }
    @Published private(set) var files: [File] = []
    @Published private(set) var problem: String?

    static let type = UTType.json
    nonisolated static let notSigns = "Đây không phải tệp biển báo của GNavi, hoặc tệp chưa chép xong."
    /// Comes with the app when scripts/ipa.sh has found one on the computer. It is not in git, nor in the builds of GitHub.
    nonisolated static let builtIn = Bundle.main.url(forResource: "own-signs", withExtension: "json")
    private nonisolated static let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private var looks = 0

    func scan() async {
        looks += 1
        let mine = looks, known = files
        let found = await Task.detached(priority: .userInitiated) { Self.look(known) }.value
        // One that began later knows better, for instance that a file is gone.
        if mine == looks, found != files { files = found }
    }
    /// Reads only what is new since the last look.
    private nonisolated static func look(_ known: [File]) -> [File] {
        let copied = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let mine = copied.filter { $0.pathExtension.lowercased() == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let read = mine.map { file($0, known) }
        // One that the rider has brought is newer than the one in the app, and would lie on top of it.
        return read.contains { $0.signs != nil } ? read : read + [builtIn].compactMap { $0 }.map { file($0, known) }
    }
    private nonisolated static func file(_ url: URL, _ known: [File]) -> File {
        let changed = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        if let same = known.first(where: { $0.url == url && $0.changed == changed }) { return same }
        // The rider has it elsewhere, and it is nobody else's business.
        if url != builtIn {
            var url = url, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return File(url: url, changed: changed, signs: (try? Data(contentsOf: url)).flatMap { try? SignData(json: $0) })
    }
    /// From the Files app into the app's own folder.
    func copy(_ from: URL) {
        problem = nil
        Task {
            problem = await Task.detached(priority: .userInitiated) { () -> String? in
                let open = from.startAccessingSecurityScopedResource()
                defer { if open { from.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: from)
                    guard (try? SignData(json: data)) != nil else { return Self.notSigns }
                    try data.write(to: Self.folder.appendingPathComponent(from.lastPathComponent), options: .atomic)
                    return nil
                } catch { return error.localizedDescription }
            }.value
            await scan()
        }
    }
    func delete(_ file: File) {
        try? FileManager.default.removeItem(at: file.url)
        Task { await scan() }
    }
}
