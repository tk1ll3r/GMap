import BandLink
import Foundation
import Security
import SQLite3

/// The pairing keys: read afresh from the Mi Fitness folder at every connection, with the last one
/// that worked kept in the Keychain.
enum PairingStore {
    private static let bookmarkKey = "miFitnessFolder", chosenKey = "bandChosen"

    static var hasKey: Bool { Keychain.load() != nil || isLinked }
    static var isLinked: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }

    /// The watch the user has chosen among those of Mi Fitness, by `PairedWatch.id`.
    static var chosen: String? {
        get { UserDefaults.standard.string(forKey: chosenKey) }
        set { UserDefaults.standard.set(newValue, forKey: chosenKey) }
    }

    /// Every key that may fit: of the chosen watch, then the one that worked last time, then the others.
    /// Touches files: call it off the main queue.
    static func keys() -> [Bytes] {
        let linked = linked()
        var found: [Bytes] = []
        func add(_ key: Bytes?) { if let key, !found.contains(key) { found.append(key) } }
        add(linked.watches.first { $0.id == chosen }?.key)
        add(Keychain.load().map { Bytes($0) })
        linked.keys.forEach(add)
        return found
    }
    /// The watches Mi Fitness knows. Touches files.
    static func watches() -> [PairedWatch] { linked().watches }
    static func remember(_ key: Bytes) { if Keychain.load() != Data(key) { _ = Keychain.save(Data(key)) } }
    static func save(text: String) -> Bool { PairingKey.parse(text).map { Keychain.save(Data($0)) } ?? false }
    static func forget() {
        Keychain.delete()
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        chosen = nil
    }

    /// Remembers the folder when it holds a key.
    static func link(_ folder: URL) -> Bool {
        let open = folder.startAccessingSecurityScopedResource()
        defer { if open { folder.stopAccessingSecurityScopedResource() } }
        guard !MiFitness.keys(MiFitness.records(in: folder)).isEmpty, let bookmark = try? folder.bookmarkData() else { return false }
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        // Pairing again makes a new key, so the old one must not come first any more.
        Keychain.delete()
        return true
    }
    private static func linked() -> (keys: [Bytes], watches: [PairedWatch]) {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return ([], []) }
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else {
            Journal.add(.band, "Thư mục Mi Fitness không mở được nữa")
            return ([], [])
        }
        let open = folder.startAccessingSecurityScopedResource()
        defer { if open { folder.stopAccessingSecurityScopedResource() } }
        if stale, let fresh = try? folder.bookmarkData() { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        let records = MiFitness.records(in: folder), keys = MiFitness.keys(records), watches = MiFitness.watches(records)
        Journal.add(.band, "Đọc thư mục Mi Fitness: \(keys.count) khoá, \(watches.count) đồng hồ")
        return (keys, watches)
    }
}

/// Mi Fitness keeps the devices of each account in a small cache database that shows in the Files app.
/// Read only, and on a copy: the app may be writing to it.
enum MiFitness {
    static func records(in folder: URL) -> [Data] { stores(in: folder).flatMap(records(of:)) }
    static func keys(_ records: [Data]) -> [Bytes] {
        var found: [Bytes] = []
        for text in records.flatMap(PairingKey.candidates(in:)) {
            if let key = PairingKey.parse(text), !found.contains(key) { found.append(key) }
        }
        return found
    }
    static func watches(_ records: [Data]) -> [PairedWatch] {
        var found: [PairedWatch] = []
        for watch in records.flatMap(PairedWatch.list(in:)) where !found.contains(where: { $0.id == watch.id }) { found.append(watch) }
        return found
    }

    /// `MHWCahe/<account>/VirtualDevice_registerList`, whichever folder above it the user picked.
    private static func stores(in folder: URL) -> [URL] {
        let files = FileManager.default
        let name = "VirtualDevice_registerList"
        if folder.lastPathComponent == name { return [folder] }
        for root in [folder.appendingPathComponent("MHWCahe"), folder.appendingPathComponent("Mi Fitness/MHWCahe"), folder] {
            let accounts = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            let stores = ([root] + accounts).map { $0.appendingPathComponent(name) }.filter { files.fileExists(atPath: $0.path) }
            if !stores.isEmpty { return stores }
        }
        return []
    }

    private static func records(of store: URL) -> [Data] {
        let files = FileManager.default
        let copy = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: copy) }
        guard (try? files.createDirectory(at: copy, withIntermediateDirectories: true)) != nil else { return [] }
        // Recent changes may still sit in the log next to the database.
        for name in ["manifest.sqlite", "manifest.sqlite-wal", "manifest.sqlite-shm"] {
            try? files.copyItem(at: store.appendingPathComponent(name), to: copy.appendingPathComponent(name))
        }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open(copy.appendingPathComponent("manifest.sqlite").path, &database) == SQLITE_OK else { return [] }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(database, "select inline_data, filename from manifest where key like 'registerList%'", -1, &query, nil) == SQLITE_OK else { return [] }
        var found: [Data] = []
        while sqlite3_step(query) == SQLITE_ROW {
            let size = Int(sqlite3_column_bytes(query, 0))
            if size > 0, let bytes = sqlite3_column_blob(query, 0) {
                found.append(Data(bytes: bytes, count: size))
            } else if let text = sqlite3_column_text(query, 1) {
                let name = String(cString: text)
                // Only a plain file name: never follow it out of this folder.
                guard !name.isEmpty, !name.contains("/") else { continue }
                if let data = try? Data(contentsOf: store.appendingPathComponent("data").appendingPathComponent(name)) { found.append(data) }
            }
        }
        return found
    }
}

/// The pairing key never leaves this device, not even in backups.
enum Keychain {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "vn.duongdi.app", kSecAttrAccount as String: "band"]
    static func load() -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    static func save(_ data: Data) -> Bool {
        delete()
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    static func delete() { SecItemDelete(query as CFDictionary) }
}
