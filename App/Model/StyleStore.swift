import Foundation
import NavCore

/// The styles of the iPhone's map: the copy that comes with the app until a newer one has been fetched.
enum StyleStore {
    private static let folder: URL? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = caches.appendingPathComponent("MapStyles", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
    private static func file(_ style: MapStyle) -> URL? { folder?.appendingPathComponent(style.rawValue + ".json") }

    /// Ready for the map. Looks for news in the background; they show the next time.
    static func style(_ choice: MapChoice) -> String {
        refresh(choice.style)
        let copies = [file(choice.style).flatMap { try? Data(contentsOf: $0) }, choice.style.bundled]
        for case let json? in copies {
            if let text = try? choice.style.adapted(json, buildings: choice.buildings, terrain: choice.terrain) { return text }
        }
        return #"{"version":8,"sources":{},"layers":[]}"#
    }

    private static func refresh(_ style: MapStyle) {
        guard !Services.isOff, let file = file(style) else { return }
        let age = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date).map { -$0.timeIntervalSinceNow }
        guard age ?? .infinity > 86_400 else { return }
        Task.detached(priority: .utility) {
            guard let (json, answer) = try? await URLSession.shared.data(from: style.url), (answer as? HTTPURLResponse)?.statusCode == 200,
                  // A page with an apology is no style.
                  (try? style.adapted(json, buildings: true, terrain: true)) != nil else { return }
            try? json.write(to: file, options: .atomic)
        }
    }
}
