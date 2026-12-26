import CoreBluetooth
import CoreLocation
import NavCore
import SwiftUI
import UserNotifications

/// One list. Every line says how things stand; an orange dot marks what still has to be done.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var offline: OfflineMaps
    @EnvironmentObject var roads: RoadFiles
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationStack {
            List {
                Section {
                    line("arrow.triangle.turn.up.right.diamond", "Tuyến đường", settings.vehicle.title) { RoutePage() }
                    line("speaker.wave.2", "Giọng đọc", settings.voice ? "Bật" : "Tắt", calls: settings.voice && !Voice.hasVietnamese) { VoicePage() }
                    line("exclamationmark.triangle", "Cảnh báo", warnings) { WarningPage() }
                    line("camera", "Camera của tôi", model.library.cameras.isEmpty ? "Chưa có" : "\(model.library.cameras.count)") { CamerasPage() }
                }
                Section {
                    line("map", "Bản đồ và giao diện", settings.style(scheme).title) { MapChoices().navigationTitle("Bản đồ và giao diện").navigationBarTitleDisplayMode(.inline) }
                    line("arrow.down.circle", "Bản đồ offline", stored) { OfflineView() }
                }
                Section {
                    line("bell", "Thông báo", settings.phoneNotices ? "Bật" : "Tắt") { NoticePage() }
                    line("waveform.path.ecg", "Lắc vòng để mở", settings.shakeToOpen ? "Bật" : "Tắt") { ShakePage() }
                    line("location", "Quyền truy cập", access, calls: model.locationDenied) { AccessPage() }
                }
                Section {
                    line("doc.text.magnifyingglass", "Nguồn dữ liệu", "") { CreditsView() }
                    line("list.bullet.rectangle", "Nhật ký", "") { LogPage() }
                } footer: { Text("GNavi \(Self.version). Trạm và camera cập nhật ngày \(model.places.date).") }
            }
            .navigationTitle("Cài đặt")
        }
    }
    private func line<Page: View>(_ symbol: String, _ title: String, _ value: String, calls: Bool = false, @ViewBuilder _ page: () -> Page) -> some View {
        NavigationLink { page() } label: { SettingRow(symbol: symbol, title: title, value: value, calls: calls) }
    }
    private var warnings: String {
        switch (settings.speedWarning, settings.cameraWarning) {
        case (true, true): return "Bật"
        case (true, false): return "Tốc độ"
        case (false, true): return "Camera"
        case (false, false): return "Tắt"
        }
    }
    private var stored: String {
        if offline.download != nil { return "Đang tải" }
        let parts = [offline.areas.isEmpty ? nil : "\(offline.areas.count) vùng", roads.files.contains { $0.roads != nil } ? "có đường" : nil].compactMap { $0 }
        return parts.isEmpty ? "Chưa tải" : parts.joined(separator: ", ")
    }
    private var access: String { model.locationDenied ? "Chưa cho dùng vị trí" : "Khi dùng app" }
    private static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
}

private struct RoutePage: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        Form {
            Section("Phương tiện") {
                Picker("Phương tiện", selection: $settings.vehicle) { ForEach(Vehicle.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.inline).labelsHidden()
            }
            Section {
                if settings.vehicle == .car {
                    Toggle("Tránh trạm thu phí", isOn: $settings.avoidTolls)
                    Toggle("Tránh cao tốc", isOn: $settings.avoidHighways)
                }
                Toggle("Tránh phà", isOn: $settings.avoidFerries)
                Toggle("Ít đường lớn", isOn: $settings.calmRoads)
            } footer: { Text(settings.vehicle == .car ? "Áp dụng từ lần tìm đường sau." : Self.bike) }
        }
        .navigationTitle("Tuyến đường").navigationBarTitleDisplayMode(.inline)
    }
    private static let bike = "Áp dụng từ lần tìm đường sau. Xe máy không trả phí cầu đường và không được đưa vào cao tốc, trừ đoạn có làn riêng. "
        + "Đường qua phà chỉ đứng đầu khi đường bộ xa hơn nhiều."
}

private struct VoicePage: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        Form {
            Section {
                Toggle("Đọc chỉ dẫn", isOn: $settings.voice)
            } footer: { Text("Khi đang đi có thể tắt tiếng bằng nút loa trên bản đồ.") }
            if !Voice.hasVietnamese {
                Section {
                    Label("iPhone chưa có giọng tiếng Việt", systemImage: "exclamationmark.circle.fill").foregroundStyle(Color.warning)
                } footer: { Text("Mở app Cài đặt của iPhone, vào Trợ năng › Nội dung được đọc › Giọng nói › Tiếng Việt rồi tải một giọng.") }
            }
        }
        .navigationTitle("Giọng đọc").navigationBarTitleDisplayMode(.inline)
    }
}

private struct WarningPage: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        Form {
            Section {
                Toggle("Báo quá tốc độ", isOn: $settings.speedWarning)
                Toggle("Báo camera phía trước", isOn: $settings.cameraWarning)
            } footer: { Text("Đây là lời nhắc trên iPhone. Rung và cảnh báo trên vòng chỉnh ở tab Đồng hồ, mục Tuỳ chỉnh giao diện.") }
            Section("Danh sách camera") {
                Group {
                    Text("Danh sách còn thiếu rất nhiều. Không thấy báo không có nghĩa là đoạn đường đó không có camera. Chạm vào camera trên bản đồ để xem loại, nguồn và ngày.")
                    Text("Ở TP.HCM có đủ 28 vị trí camera AI mà CSGT công bố tháng 11/2025. Theo báo Thanh Niên ngày 01/04/2026, CSGT còn phạt nguội qua khoảng 2.000 camera giám sát khác. GNavi chưa tìm được danh sách vị trí của số camera này.")
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Section("Giới hạn tốc độ") {
                Group {
                    Text("Số ghi “ước tính” là mức mặc định theo Thông tư 38/2024 cho loại đường đó. Biển báo trên đường luôn đúng hơn app.")
                    Text("Khi đi không có tuyến hoặc bật HUD, chỗ bạn đang đi và khoảng 1 km đường phía trước được gửi tới máy chủ Valhalla để hỏi giới hạn tốc độ, trừ khi máy đã có dữ liệu đường.")
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Cảnh báo").navigationBarTitleDisplayMode(.inline)
    }
}

private struct CamerasPage: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        List {
            Section {
                ForEach(model.library.cameras) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.title)
                        Text(String(format: "%.5f, %.5f", c.coord.lat, c.coord.lon)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .onDelete { model.library.removeCameras(at: $0) }
                if model.library.cameras.isEmpty { Text("Chưa có camera nào.").foregroundStyle(.secondary) }
            } footer: { Text("Khi đang đi, bấm nút camera để lưu vị trí ấy. Lần sau tới gần, GNavi báo trước. Vuốt sang trái để xoá.") }
        }
        .navigationTitle("Camera của tôi").navigationBarTitleDisplayMode(.inline)
        .toolbar { if !model.library.cameras.isEmpty { EditButton() } }
    }
}

private struct NoticePage: View {
    @EnvironmentObject var settings: Settings
    @State private var refused = false
    var body: some View {
        Form {
            Section {
                Toggle("Báo rẽ bằng thông báo iPhone", isOn: Binding(get: { settings.phoneNotices }, set: { on in
                    guard on else { settings.phoneNotices = false; return }
                    Task { if await PhoneNotices.allow() { settings.phoneNotices = true } else { refused = true } }
                }))
                if refused { Button("Cho phép thông báo trong Cài đặt") { PhoneSettings.open() } }
            } footer: { Text("Dùng khi không nối trực tiếp được với vòng: Mi Fitness chuyển thông báo này sang vòng. Cần bật GNavi trong mục thông báo của Mi Fitness.") }
        }
        .navigationTitle("Thông báo").navigationBarTitleDisplayMode(.inline)
    }
}

private struct ShakePage: View {
    @EnvironmentObject var settings: Settings
    @State private var refused = false

    var body: some View {
        Form {
            Section {
                Toggle("Lắc vòng để mở GNavi", isOn: Binding(get: { settings.shakeToOpen }, set: change))
                if refused {
                    Button("Cho phép thông báo trong Cài đặt") { PhoneSettings.open() }
                }
            } footer: {
                Text("Lắc hai lần trong khoảng một giây. Vòng cần đang mở app GNavi và giữ kết nối với iPhone. Khi GNavi chạy nền, iPhone hiện thông báo để bạn chạm mở app.")
            }
            Section {
                Label("Cần firmware có API cảm biến gia tốc của Vela", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Lắc vòng để mở")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func change(_ on: Bool) {
        guard on else { settings.shakeToOpen = false; return }
        Task {
            if await PhoneNotices.allow() {
                settings.shakeToOpen = true
                refused = false
            } else {
                refused = true
            }
        }
    }
}

/// What iOS lets this app do.
private struct AccessPage: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var notices = "…"
    var body: some View {
        Form {
            Section {
                SettingRow(symbol: "location", title: "Vị trí", value: place, calls: model.locationDenied)
                SettingRow(symbol: "dot.radiowaves.left.and.right", title: "Bluetooth", value: bluetooth, calls: CBCentralManager.authorization == .denied)
                SettingRow(symbol: "bell", title: "Thông báo", value: notices)
            } footer: { Text("Vị trí để chỉ đường, kể cả khi màn hình tắt lúc đang đi. Bluetooth để nối vòng. Thông báo chỉ cần khi vòng không nối trực tiếp được.") }
            Section { Button("Mở Cài đặt của iPhone") { PhoneSettings.open() } }
        }
        .navigationTitle("Quyền truy cập").navigationBarTitleDisplayMode(.inline)
        // Again after coming back from the Settings.
        .task(id: phase) {
            let state = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            notices = state == .denied ? "Đã tắt" : state == .notDetermined ? "Chưa hỏi" : "Cho phép"
        }
    }
    private var place: String {
        let manager = CLLocationManager()
        switch manager.authorizationStatus {
        case .denied, .restricted: return "Đã tắt"
        case .notDetermined: return "Chưa hỏi"
        default: return manager.accuracyAuthorization == .fullAccuracy ? "Khi dùng app" : "Chỉ gần đúng"
        }
    }
    private var bluetooth: String {
        switch CBCentralManager.authorization {
        case .allowedAlways: return "Cho phép"
        case .notDetermined: return "Chưa hỏi"
        default: return "Đã tắt"
        }
    }
}

private struct LogPage: View {
    @EnvironmentObject private var band: BandManager
    @State private var log: LogFile?
    @State private var cleared = false
    var body: some View {
        Form {
            Section {
                Button { log = Journal.export(trace: band.latencyTrace.ndjson).map(LogFile.init) } label: { Label("Chia sẻ nhật ký", systemImage: "square.and.arrow.up") }
                Button(role: .destructive) { Journal.clear(); band.latencyTrace.clear(); cleared = true } label: { Label(cleared ? "Đã xoá" : "Xoá nhật ký", systemImage: "trash") }.disabled(cleared)
            } footer: { Text("Nhật ký nằm trên máy này và có vị trí các chuyến bạn đã đi. Khoá ghép đôi và địa chỉ của vòng được che.") }
        }
        .sheet(item: $log) { ShareSheet(file: $0.url) }
        .navigationTitle("Nhật ký").navigationBarTitleDisplayMode(.inline)
    }
}

struct LogFile: Identifiable { let url: URL; var id: URL { url } }

struct ShareSheet: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
