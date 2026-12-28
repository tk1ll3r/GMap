import CoreBluetooth
import Foundation

/// Finds the Band and moves bytes. Knows nothing about their meaning.
final class BandRadio: NSObject {
    enum Trouble: Equatable { case bluetoothOff, bluetoothDenied, notFound, unsupported, busy, lost }
    enum Event { case joining, open(UUID), bytes(Data), trouble(Trouble) }

    private static let service = CBUUID(string: "FE95")
    private static let notify = CBUUID(string: "005E"), write = CBUUID(string: "005F")

    var onEvent: (Event) -> Void = { _ in }
    private(set) var sent = 0
    private(set) var writeCalls = 0
    private(set) var blockedWrites = 0
    var outboxBytes: Int { outbox.reduce(0) { $0 + $1.count } }
    /// The maximum payload CoreBluetooth accepted for a write without response.
    private(set) var maximumWriteLength = 0
    /// Bytes still waiting inside the phone.
    var isBusy: Bool { !outbox.isEmpty }

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var input: CBCharacteristic?
    private var output: CBCharacteristic?
    private var outbox: [Data] = []
    private var limit: DispatchWorkItem?
    private var known: UUID?
    /// End of the name of the Band to look for, when the user has more than one.
    private var suffix: String?
    private var patient = false
    private var searching = false
    private var isOpen = false
    /// The link is up. Before that the end of an earlier one may still be reported.
    private var isJoined = false
    /// No other app had the Band when we came: this link has just come up, and they are about to log in on it as well.
    private(set) var isFresh = false

    /// `patient`: wait for the known Band for as long as it takes. Looking for others does not work in the background.
    func open(known: UUID?, suffix: String?, patient: Bool) {
        close()
        self.known = known
        self.suffix = suffix
        self.patient = patient
        searching = true
        // Creating the manager is what makes iOS ask for permission.
        if let central { centralManagerDidUpdateState(central) } else { central = CBCentralManager(delegate: self, queue: .main) }
    }
    func close() {
        limit?.cancel()
        searching = false
        isOpen = false
        outbox = []
        maximumWriteLength = 0
        writeCalls = 0
        blockedWrites = 0
        input = nil
        output = nil
        peripheral?.delegate = nil
        // Below this state the system has let go of everything by itself.
        if let central, central.state == .poweredOn {
            central.stopScan()
            if let peripheral { central.cancelPeripheralConnection(peripheral) }
        }
        peripheral = nil
    }
    func send(_ data: Data) {
        guard let peripheral, isOpen else { return }
        let size = max(20, peripheral.maximumWriteValueLength(for: .withoutResponse))
        var rest = data[...]
        while !rest.isEmpty { outbox.append(Data(rest.prefix(size))); rest = rest.dropFirst(size) }
        drain()
    }
    private func drain() {
        guard let peripheral, let output else { return }
        while !outbox.isEmpty, peripheral.canSendWriteWithoutResponse {
            sent += outbox[0].count
            writeCalls += 1
            peripheral.writeValue(outbox.removeFirst(), for: output, type: .withoutResponse)
        }
        if !outbox.isEmpty { blockedWrites += 1 }
    }

    private func fail(_ trouble: Trouble) {
        close()
        onEvent(.trouble(trouble))
    }
    /// One time limit at a time.
    private func after(_ seconds: Double, _ action: @escaping () -> Void) {
        limit?.cancel()
        let work = DispatchWorkItem(block: action)
        limit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func search(_ central: CBCentralManager) {
        // Mi Fitness usually holds the link already; iOS lets a second app share it.
        let linked = central.retrieveConnectedPeripherals(withServices: [Self.service])
        isFresh = false
        if let p = linked.first(where: { $0.identifier == known }) ?? linked.first(where: { isWanted($0.name) })
            ?? (linked.count == 1 && suffix == nil ? linked[0] : nil) { return join(p, central) }
        isFresh = true
        if let known, let p = central.retrievePeripherals(withIdentifiers: [known]).first { return join(p, central) }
        central.scanForPeripherals(withServices: nil)
        after(20) { [weak self] in self?.fail(.notFound) }
    }
    private func isWanted(_ name: String?) -> Bool {
        guard let name = name?.lowercased(), name.contains("smart band") || name.contains("mi band") else { return false }
        // Names end in four digits of the address, unless the Band has not told its name yet.
        guard let suffix, let end = name.split(separator: " ").last, end.count == 4, end.allSatisfy(\.isHexDigit) else { return true }
        return end == suffix.lowercased()
    }
    private func join(_ p: CBPeripheral, _ central: CBCentralManager) {
        central.stopScan()
        searching = false
        isJoined = false
        peripheral = p
        p.delegate = self
        onEvent(.joining)
        central.connect(p)
        guard !(patient && p.identifier == known) else { return askAgain() }
        after(15) { [weak self] in
            guard let self else { return }
            // A Band that was reset gets a new identifier: look for it once more by name.
            if self.known != nil {
                Journal.add(.band, "Không nối được vòng đã nhớ, tìm lại từ đầu")
                self.known = nil
                self.searchAgain()
            } else { self.fail(.notFound) }
        }
    }
    /// A connection that is asked for waits as long as it takes. Should the system have lost track of it, asking again does no harm;
    /// taking the question back first does: the Band then counts as lost.
    private func askAgain() {
        after(60) { [weak self] in
            guard let self, let central = self.central, central.state == .poweredOn, let peripheral = self.peripheral else { return }
            central.connect(peripheral)
            self.askAgain()
        }
    }
    private func searchAgain() {
        guard let central, central.state == .poweredOn, let peripheral else { return }
        peripheral.delegate = nil
        central.cancelPeripheralConnection(peripheral)
        self.peripheral = nil
        searching = true
        search(central)
    }
}

extension BandRadio: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: if searching, peripheral == nil { search(central) }
        case .poweredOff:
            // The search goes on by itself when Bluetooth comes back.
            let wanted = searching || peripheral != nil
            fail(.bluetoothOff)
            searching = wanted
        case .unauthorized: fail(.bluetoothDenied)
        case .unsupported: fail(.unsupported)
        // The Bluetooth service of the system starts anew: the connection is gone, and nobody says so. The search waits for `.poweredOn`.
        default: if peripheral != nil { Journal.add(.band, "Bluetooth của máy khởi động lại"); fail(.lost) }
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard peripheral == nil, isWanted(p.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String) else { return }
        Journal.add(.band, "Thấy \(p.name ?? "vòng"), sóng \(rssi) dBm")
        join(p, central)
    }
    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard p == peripheral else { return }
        isJoined = true
        Journal.add(.band, "Đã nối Bluetooth")
        after(10) { [weak self] in self?.fail(.lost) }
        p.discoverServices([Self.service])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        Journal.add(.band, "Nối lỗi: \(error?.localizedDescription ?? "không rõ")")
        fail(.lost)
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        // The end of an earlier link, reported late. The new one must not go with it: nothing else would wake the phone.
        guard isJoined else { return central.connect(p) }
        Journal.add(.band, "Mất nối: \(error?.localizedDescription ?? "vòng ngắt")")
        fail(.lost)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard p == peripheral else { return }
        guard let s = p.services?.first(where: { $0.uuid == Self.service }) else { return failToDiscover(error) }
        p.discoverCharacteristics([Self.notify, Self.write], for: s)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard p == peripheral else { return }
        input = service.characteristics?.first { $0.uuid == Self.notify }
        output = service.characteristics?.first { $0.uuid == Self.write }
        guard let input, output != nil else { return failToDiscover(error) }
        p.setNotifyValue(true, for: input)
    }
    /// Only a Band that has shown what it can do, and for the first time, is one this app does not know.
    private func failToDiscover(_ error: Error?) {
        guard error != nil || peripheral?.identifier == known else { return fail(.unsupported) }
        Journal.add(.band, "Chưa dò được dịch vụ của vòng: \(error?.localizedDescription ?? "vòng trả lời thiếu")")
        fail(.lost)
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard p == peripheral, c == input, !isOpen else { return }
        guard error == nil, c.isNotifying else { return fail(.busy) }
        limit?.cancel()
        isOpen = true
        maximumWriteLength = p.maximumWriteValueLength(for: .withoutResponse)
        Journal.add(.band, "Đã mở kênh, mỗi gói \(maximumWriteLength) byte")
        onEvent(.open(p.identifier))
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        if p == peripheral, c == input, let data = c.value { onEvent(.bytes(data)) }
    }
    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { if p == peripheral { drain() } }
}
