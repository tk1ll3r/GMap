import BandLink
import CoreBluetooth
import Foundation
import NavCore
import Security
import UIKit

/// What the Đường Đi app on the Band draws.
struct BandFrame: Encodable, Equatable {
    let t = "nav"
    let turn: String
    let dist: String
    let text: String
    let street: String
    let left: String
    let eta: String
    let kph: Int
    let limit: Int
    let cam: String
    /// 0 none, 1 short, 2 long.
    let buzz: Int

    private enum CodingKeys: String, CodingKey { case t, turn, dist, text, street, left, eta, kph, limit, cam, buzz }

    init(progress p: RideProgress, kph: Int, limit: Int?, camera: CameraAlert?, prompt: Prompt?) {
        turn = p.next.turn.rawValue
        dist = Say.short(p.toNext)
        text = p.next.turn.label
        street = String(p.next.street.prefix(40))
        left = Say.short(p.left)
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        eta = clock.string(from: Date().addingTimeInterval(p.secondsLeft))
        self.kph = kph
        self.limit = limit ?? 0
        cam = camera.map { Say.short($0.meters) } ?? ""
        buzz = prompt.map { $0.urgent ? 2 : 1 } ?? 0
    }
}

/// Bluetooth side of the Band link. Everything runs on the main queue.
final class BandManager: NSObject, ObservableObject {
    enum State: Equatable { case off, searching, connecting, ready, failed(String) }

    static let package = "vn.duongdi.app"
    static let watchVersion = 1
    private static let service = CBUUID(string: "FE95")
    private static let rx = CBUUID(string: "005E"), tx = CBUUID(string: "005F")

    @Published private(set) var state = State.off
    @Published private(set) var battery: Int?
    @Published private(set) var model: String?
    /// Version of our app on the Band; nil when it is not installed.
    @Published private(set) var installedVersion: Int?
    @Published private(set) var installing: Double?
    @Published var notice: String?
    @Published private(set) var hasKey = Keychain.load() != nil
    /// Some firmware may only accept a phone that says it runs Android.
    @Published var asAndroid = UserDefaults.standard.bool(forKey: "bandAsAndroid") {
        didSet { UserDefaults.standard.set(asAndroid, forKey: "bandAsAndroid") }
    }
    private var wanted: Bool {
        get { UserDefaults.standard.bool(forKey: "bandWanted") }
        set { UserDefaults.standard.set(newValue, forKey: "bandWanted") }
    }
    private var knownID: UUID? {
        get { UserDefaults.standard.string(forKey: "bandID").flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "bandID") }
    }

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var input: CBCharacteristic?
    private var output: CBCharacteristic?
    private var session: BandSession?
    private var outbox: [Data] = []
    private var timer: Timer?
    private var giveUp: DispatchWorkItem?
    private var riding = false
    private var appOpen = false
    private var lastFrame: BandFrame?
    private var lastSent = Date.distantPast
    private var pendingBuzz = 0

    var packageURL: URL? { Bundle.main.url(forResource: "DuongDi", withExtension: "rpk") }
    var needsInstall: Bool { packageURL != nil && (installedVersion ?? 0) < Self.watchVersion }

    // MARK: Connecting

    func save(key text: String) -> Bool {
        guard let key = PairingKey.parse(text), Keychain.save(Data(key)) else { return false }
        hasKey = true
        knownID = nil
        return true
    }
    func forget() {
        disconnect()
        Keychain.delete()
        knownID = nil
        hasKey = false
    }
    /// At launch, only when the user connected before.
    func reconnect() { if wanted && hasKey { connect() } }

    func connect() {
        guard hasKey else { state = .failed("Chưa có khoá ghép đôi."); return }
        close()
        wanted = true
        state = .searching
        if let central, central.state == .poweredOn { search() } else if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        } else { centralManagerDidUpdateState(central!) }
    }
    func disconnect() {
        wanted = false
        close()
        state = .off
    }
    private func close() {
        giveUp?.cancel()
        timer?.invalidate()
        central.map { if $0.state == .poweredOn { $0.stopScan() } }
        if let peripheral {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
        peripheral = nil
        input = nil
        output = nil
        session = nil
        outbox = []
        appOpen = false
        installing = nil
        lastFrame = nil
    }
    private func fail(_ text: String, retry: Bool) {
        close()
        state = .failed(text)
        guard retry, wanted else { return }
        let next = DispatchWorkItem { [weak self] in if self?.wanted == true { self?.connect() } }
        giveUp = next
        DispatchQueue.main.asyncAfter(deadline: .now() + (riding ? 5 : 30), execute: next)
    }

    private func search() {
        guard let central else { return }
        // Mi Fitness usually holds the link already; iOS lets a second app share it.
        if let id = knownID, let p = central.retrievePeripherals(withIdentifiers: [id]).first { return join(p) }
        let linked = central.retrieveConnectedPeripherals(withServices: [Self.service])
        if let p = linked.first(where: { Self.isBand($0.name) }) ?? (linked.count == 1 ? linked[0] : nil) { return join(p) }
        central.scanForPeripherals(withServices: nil)
        let stop = DispatchWorkItem { [weak self] in
            self?.fail("Không thấy vòng tay. Đưa vòng lại gần iPhone, bật Bluetooth rồi thử lại.", retry: self?.riding == true)
        }
        giveUp = stop
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: stop)
    }
    private static func isBand(_ name: String?) -> Bool {
        guard let name = name?.lowercased() else { return false }
        return name.contains("smart band") || name.contains("mi band")
    }
    private func join(_ p: CBPeripheral) {
        giveUp?.cancel()
        central?.stopScan()
        peripheral = p
        p.delegate = self
        state = .connecting
        // No time limit from iOS: the request stays open until the Band is in range again.
        central?.connect(p)
    }

    private func startSession() {
        guard let key = Keychain.load(), let output else { return fail("Chưa có khoá ghép đôi.", retry: false) }
        let device = UIDevice.current
        let phone = BandSession.Phone(name: "iPhone", system: Float(device.systemVersion.split(separator: ".").prefix(2).joined(separator: ".")) ?? 16,
                                      region: "VI", kind: asAndroid ? 0 : 1)
        session = BandSession(key: Bytes(key), phone: phone, write: { [weak self] in self?.send($0, to: output) },
                              event: { [weak self] in self?.handle($0) })
        session?.start()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.session?.tick()
        }
    }
    private func send(_ data: Data, to characteristic: CBCharacteristic) {
        guard let peripheral else { return }
        let size = max(20, peripheral.maximumWriteValueLength(for: .withoutResponse))
        var rest = data[...]
        while !rest.isEmpty { outbox.append(Data(rest.prefix(size))); rest = rest.dropFirst(size) }
        drain()
    }
    private func drain() {
        guard let peripheral, let output else { return }
        while !outbox.isEmpty, peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(outbox.removeFirst(), for: output, type: .withoutResponse)
        }
    }

    private func handle(_ event: BandEvent) {
        switch event {
        case .ready:
            state = .ready
            knownID = peripheral?.identifier
        case .battery(let level): battery = level
        case .model(let name): model = name
        case .apps(let apps):
            installedVersion = apps.first { $0.package == Self.package }?.version
            if riding, !appOpen { session?.open(Self.package) }
        case .appOpened(let package): if package == Self.package { appOpen = true; lastFrame = nil }
        case .installProgress(let p): installing = p
        case .installed:
            installing = nil
            notice = "Đã cài Đường Đi lên Band."
        case .installFailed(let reason):
            installing = nil
            if case .installRejected(let code) = reason {
                notice = "Band từ chối cài (mã \(code)). Có thể vòng đã hết chỗ."
            } else { notice = "Gói cài cho Band bị hỏng." }
        case .failed(.keyRejected):
            wanted = false
            fail("Khoá không khớp với vòng này. Lấy lại khoá mới nhất rồi thử lại.", retry: false)
        case .failed(.noAnswer):
            fail("Vòng không trả lời. Vuốt đóng hẳn Mi Fitness rồi thử lại.", retry: riding)
        case .failed: fail("Mất kết nối với vòng.", retry: true)
        }
    }

    // MARK: Riding

    func startRide() {
        riding = true
        lastFrame = nil
        if state == .ready { if !appOpen { session?.open(Self.package) } } else if wanted, state != .searching, state != .connecting { connect() }
    }
    func show(_ frame: BandFrame) {
        guard state == .ready, appOpen, let session else { return }
        // A buzz is never dropped; plain positions wait until earlier ones have arrived.
        pendingBuzz = max(pendingBuzz, frame.buzz)
        guard frame != lastFrame, pendingBuzz > 0 || session.backlog == 0 && Date().timeIntervalSince(lastSent) >= 1 else { return }
        guard let data = try? JSONEncoder().encode(frame) else { return }
        pendingBuzz = 0
        lastFrame = frame
        lastSent = Date()
        session.message(Self.package, Bytes(data))
    }
    /// Without our app on the Band, turns arrive as ordinary notifications.
    func prompt(_ prompt: Prompt, title: String) {
        if case .far = prompt { return }
        if !appOpen { notify(title, prompt.text) }
    }
    func buzz(_ title: String, _ body: String) {
        guard riding else { return }
        if appOpen { send(["t": "alert", "title": title, "body": body]) } else { notify(title, body) }
    }
    func test() {
        if state == .ready { notify("Đường Đi", "Sau 120 m, rẽ phải vào Lê Lợi"); notice = "Đã gửi. Xem trên vòng tay." }
    }
    func arrive() {
        if !appOpen { notify("Đường Đi", "Bạn đã đến nơi") }
        endRide(text: "Đã đến nơi")
    }
    func endRide(text: String = "Đã kết thúc") {
        if riding, appOpen {
            send(["t": "end", "text": text])
            session?.endMessages(Self.package)
        }
        riding = false
        appOpen = false
        lastFrame = nil
    }
    private func send(_ message: [String: String]) {
        if let data = try? JSONEncoder().encode(message) { session?.message(Self.package, Bytes(data)) }
    }
    private func notify(_ title: String, _ body: String) {
        guard state == .ready else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        // One id: each notice replaces the last instead of piling up on the Band.
        session?.dismiss(id: 7001, package: Self.package)
        session?.notify(id: 7001, title: title, body: body, appName: "Đường Đi", package: Self.package, timestamp: f.string(from: Date()))
    }

    func install() {
        guard state == .ready, installing == nil, !riding, let url = packageURL, let data = try? Data(contentsOf: url) else { return }
        installing = 0
        session?.install(package: Self.package, version: Self.watchVersion, bytes: Bytes(data))
    }
}

extension BandManager: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: if state == .searching { search() }
        case .poweredOff: close(); state = .failed("Bluetooth đang tắt."); if wanted { state = .searching }
        case .unauthorized: close(); state = .failed("Hãy cho phép Đường Đi dùng Bluetooth trong Cài đặt.")
        case .unsupported: state = .failed("Máy này không có Bluetooth LE.")
        default: break
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        if peripheral == nil, Self.isBand(p.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String) { join(p) }
    }
    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        if p == peripheral { p.discoverServices([Self.service]) }
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        if p == peripheral { fail("Không kết nối được với vòng.", retry: true) }
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        if p == peripheral { fail("Mất kết nối với vòng.", retry: true) }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == Self.service }) else {
            return fail("Vòng này không có dịch vụ cần dùng.", retry: false)
        }
        p.discoverCharacteristics([Self.rx, Self.tx], for: s)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        input = service.characteristics?.first { $0.uuid == Self.rx }
        output = service.characteristics?.first { $0.uuid == Self.tx }
        guard let input, output != nil else { return fail("Vòng này dùng giao thức cũ, chưa hỗ trợ.", retry: false) }
        p.setNotifyValue(true, for: input)
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard c == input, session == nil else { return }
        if error != nil || !c.isNotifying { fail("Vòng không cho nhận dữ liệu. Đóng Mi Fitness rồi thử lại.", retry: false) } else { startSession() }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        if c == input, let data = c.value { session?.receive(data) }
    }
    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { drain() }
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

/// Looks for the pairing key in the files or folder the user picked. Read-only, and nothing is copied.
enum KeyImport {
    static func scan(_ urls: [URL]) -> [String] {
        var keys: [String] = []
        let deadline = Date().addingTimeInterval(20)
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            var files = [url]
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
                files = (walker?.compactMap { $0 as? URL } ?? [])
            }
            for file in files where Date() < deadline {
                guard let v = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true,
                      let size = v.fileSize, size > 32, size < 20_000_000,
                      let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
                for key in PairingKey.find(in: data) where !keys.contains(key) { keys.append(key) }
            }
        }
        return keys
    }
}
