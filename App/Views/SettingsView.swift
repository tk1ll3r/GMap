import NavCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: Settings
    @Environment(\.dismiss) private var dismiss
    @State private var log: LogFile?

    var body: some View {
        NavigationStack {
            Form {
                Section("Tuyến đường") {
                    Picker("Phương tiện", selection: $settings.vehicle) { ForEach(Vehicle.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Toggle("Tránh trạm thu phí", isOn: $settings.avoidTolls)
                    Toggle("Tránh cao tốc", isOn: $settings.avoidHighways)
                    Toggle("Tránh phà", isOn: $settings.avoidFerries)
                    Toggle("Ít đường lớn", isOn: $settings.calmRoads)
                }
                Section {
                    Toggle("Đọc chỉ dẫn", isOn: $settings.voice)
                    Toggle("Báo quá tốc độ", isOn: $settings.speedWarning)
                    Toggle("Báo camera phía trước", isOn: $settings.cameraWarning)
                } header: { Text("Cảnh báo") } footer: {
                    Text((Voice.hasVietnamese ? "" : "Máy chưa có giọng tiếng Việt. Tải trong Cài đặt › Trợ năng › Nội dung được đọc. ")
                         + "Giới hạn ghi “ước tính” là mức mặc định theo Thông tư 38/2024 cho loại đường đó. Biển báo trên đường luôn đúng hơn app.")
                }
                Section("Vòng tay") {
                    NavigationLink("Xiaomi Smart Band") { BandView() }
                }
                Section {
                    if model.library.cameras.isEmpty { Text("Chưa có camera nào. Bấm nút camera khi đang dẫn đường để lưu.").foregroundStyle(.secondary) }
                    ForEach(model.library.cameras) { c in
                        VStack(alignment: .leading) {
                            Text(c.limit.map { "Camera tốc độ \($0)" } ?? "Camera")
                            Text(String(format: "%.5f, %.5f", c.coord.lat, c.coord.lon)).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { model.library.removeCameras(at: $0) }
                } header: { Text("Camera của tôi") }
                Section("Dữ liệu") {
                    LabeledContent("Trạm và camera", value: model.places.date)
                    Link("© OpenStreetMap contributors (ODbL)", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    Text("Bản đồ: OpenFreeMap, OpenMapTiles. Tìm đường: Valhalla (FOSSGIS). Tìm địa điểm: Photon (komoot).").font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Button { log = Journal.export().map(LogFile.init) } label: { Label("Chia sẻ nhật ký", systemImage: "square.and.arrow.up") }
                    Button("Xoá nhật ký", role: .destructive) { Journal.clear() }
                } header: { Text("Tìm lỗi") } footer: { Text("Nhật ký nằm trên máy này và có vị trí các chuyến bạn đã đi. Khoá ghép đôi và địa chỉ của vòng được che.") }
            }
            .sheet(item: $log) { ShareSheet(file: $0.url) }
            .navigationTitle("Cài đặt").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Xong") { dismiss() } } }
        }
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

struct BandView: View {
    @EnvironmentObject var band: BandManager
    @EnvironmentObject var settings: Settings
    @State private var key = ""
    @State private var found: [String] = []
    @State private var picking = false
    @State private var scanning = false
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                HStack {
                    Text(status)
                    Spacer()
                    if band.state == .searching || band.state == .connecting { ProgressView() }
                }
                if let model = band.model { LabeledContent("Kiểu máy", value: model) }
                if let battery = band.battery { LabeledContent("Pin", value: "\(battery)%") }
                if band.hasKey {
                    if band.state == .ready || band.state == .searching || band.state == .connecting {
                        Button("Ngắt kết nối") { band.disconnect() }
                    } else { Button("Kết nối") { band.connect() } }
                }
                if band.state == .ready { Button("Gửi thử một chỉ dẫn") { band.test() } }
            } footer: { Text("Vòng phải được ghép với Mi Fitness trên iPhone này. Vuốt đóng hẳn Mi Fitness trước khi kết nối.") }

            if band.state == .ready, band.packageURL != nil {
                Section {
                    if let p = band.installing { ProgressView(value: p) { Text("Đang cài lên vòng… \(Int(p * 100))%") } }
                    else if band.needsInstall { Button(band.installedVersion == nil ? "Cài app Đường Đi lên vòng" : "Cập nhật app trên vòng") { band.install() } }
                    else { Label("Đã cài trên vòng", systemImage: "checkmark.circle.fill") }
                } header: { Text("Màn hình dẫn đường") } footer: { Text("App này hiện mũi tên, khoảng cách và tốc độ liên tục. Khi chưa cài, vòng vẫn nhận từng lần báo rẽ như thông báo.") }
            }

            Section {
                if band.hasKey { Label("Đã lưu khoá", systemImage: "key.fill") }
                Button("Tìm trong thư mục Mi Fitness") { picking = true }.disabled(scanning)
                if scanning { HStack { ProgressView(); Text("Đang tìm khoá…") } }
                ForEach(found, id: \.self) { k in Button("Dùng khoá \(k.prefix(4))…\(k.suffix(4))") { save(k) } }
                SecureField("Hoặc dán khoá 32 ký tự", text: $key)
                if !key.isEmpty { Button("Lưu khoá") { save(key) } }
                if let problem { Text(problem).foregroundStyle(.red) }
                if band.hasKey { Button("Quên vòng này", role: .destructive) { band.forget() } }
            } header: { Text("Khoá ghép đôi") } footer: { Text("Chọn Trên iPhone › Mi Fitness. Khoá chỉ lưu trong Keychain của máy này. Ghép lại vòng sẽ tạo khoá mới.") }

            Section {
                Toggle("Báo rẽ bằng thông báo iPhone", isOn: Binding(get: { settings.phoneNotices }, set: { on in
                    guard on else { settings.phoneNotices = false; return }
                    Task { if await PhoneNotices.allow() { settings.phoneNotices = true } else { problem = "Hãy cho phép thông báo trong Cài đặt." } }
                }))
                Toggle("Khai báo như máy Android", isOn: $band.asAndroid)
            } header: { Text("Khi kết nối trực tiếp không được") } footer: { Text("Thông báo iPhone cần bật Đường Đi trong mục thông báo của Mi Fitness. Đổi khai báo xong thì kết nối lại.") }
        }
        .navigationTitle("Vòng tay").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder, .data], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            scanning = true
            problem = nil
            Task {
                found = await Task.detached { KeyImport.scan(urls) }.value
                scanning = false
                if found.isEmpty { problem = "Không thấy khoá trong mục đã chọn. Mở Mi Fitness, đợi đồng bộ xong rồi thử lại." }
            }
        }
        .alert("Vòng tay", isPresented: Binding(get: { band.notice != nil }, set: { if !$0 { band.notice = nil } })) { Button("OK") {} } message: { Text(band.notice ?? "") }
    }

    private var status: String {
        switch band.state {
        case .off: return "Chưa kết nối"
        case .searching: return "Đang tìm vòng…"
        case .connecting: return "Đang kết nối…"
        case .ready: return "Đã kết nối"
        case .failed(let why): return why
        }
    }
    private func save(_ text: String) {
        guard band.save(key: text) else { problem = "Khoá phải gồm đúng 32 ký tự 0-9 và a-f."; return }
        key = ""
        found = []
        problem = nil
        band.connect()
    }
}
