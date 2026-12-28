import Foundation
import UIKit

/// A plain text log kept on this phone, to find out afterwards what went wrong on a ride.
/// It leaves the phone only when the user shares it.
enum Journal {
    enum Topic: String { case app = "APP", gps = "GPS", route = "ROUTE", band = "BAND" }

    private static let queue = DispatchQueue(label: "vn.duongdi.journal", qos: .utility)
    private static let limit = 1_500_000
    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    private static let current = folder.appendingPathComponent("nhat-ky.txt")
    private static let previous = folder.appendingPathComponent("nhat-ky-cu.txt")
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func add(_ topic: Topic, _ text: String) {
        let now = Date()
        queue.async {
            let line = "\(clock.string(from: now)) \(topic.rawValue) \(hide(text))\n"
            if let file = try? FileHandle(forWritingTo: current) {
                // Asked of the file itself: a URL remembers the size it once had, and then every line threw away all the others.
                let size = (try? file.seekToEnd()) ?? 0
                try? file.write(contentsOf: Data(line.utf8))
                try? file.close()
                guard size > limit else { return }
                try? FileManager.default.removeItem(at: previous)
                try? FileManager.default.moveItem(at: current, to: previous)
            } else {
                try? Data(line.utf8).write(to: current, options: .completeFileProtectionUntilFirstUserAuthentication)
            }
        }
    }
    /// Pairing keys and Bluetooth addresses never reach the file.
    private static func hide(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<![0-9A-Fa-f])[0-9A-Fa-f]{32}(?![0-9A-Fa-f])"#, with: "<khoá>", options: .regularExpression)
            .replacingOccurrences(of: #"\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b"#, with: "<địa chỉ>", options: .regularExpression)
            .replacingOccurrences(of: "\n", with: " ")
    }

    /// Both files joined into one to share.
    static func export(trace: Data? = nil) -> URL? {
        queue.sync {
            let parts = [previous, current].compactMap { try? Data(contentsOf: $0) }
            guard !parts.isEmpty || trace?.isEmpty == false else { return nil }
            let info = Bundle.main.infoDictionary
            let head = "GNavi \(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?")), "
                + "iOS \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("gnavi-nhat-ky.txt")
            var data = Data(head.utf8) + parts.reduce(Data(), +)
            if let trace, !trace.isEmpty {
                data.append(Data("\n--- latency.ndjson ---\n".utf8))
                data.append(trace)
            }
            do { try data.write(to: out) } catch { return nil }
            return out
        }
    }
    static func clear() {
        queue.async { for file in [current, previous] { try? FileManager.default.removeItem(at: file) } }
    }
}
