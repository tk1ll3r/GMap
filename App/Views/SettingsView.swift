import NavCore
import SwiftUI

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
                         + "Giới hạn ghi “ước tính” là mức mặc định theo Thông tư 38/2024 cho loại đường đó. Biển báo trên đường luôn đúng hơn app. "
                         + "Khi chạy không có tuyến, vài vị trí gần nhất được gửi tới máy chủ Valhalla để hỏi giới hạn của đường đang đi.")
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
                    Text("Bản đồ: OpenFreeMap, OpenMapTiles. Tìm đường: Valhalla (FOSSGIS). Tìm địa điểm: Photon (komoot). Phông chữ trên vòng: Barlow (SIL OFL 1.1).").font(.footnote).foregroundStyle(.secondary)
                    Text("Bóng địa hình: Terrain Tiles của Mapzen. SRTM, GMTED2010 và 3DEP: courtesy of the U.S. Geological Survey. ETOPO1: U.S. National Oceanic and Atmospheric Administration.").font(.footnote).foregroundStyle(.secondary)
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
