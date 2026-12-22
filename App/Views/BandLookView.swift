import BandMap
import SwiftUI

/// What the Band shows, how its map looks, when it buzzes and how bright it is.
struct BandLookView: View {
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var band: BandManager

    var body: some View {
        VStack(spacing: 0) {
            BandPreview(look: settings.band).frame(maxWidth: .infinity).padding(.vertical, 8).background(Color(.systemGroupedBackground))
            Form {
                shown
                map
                turns
                warnings
                glass
                Section { Button("Về mặc định", role: .destructive) { settings.band = BandLook() }.disabled(settings.band == BandLook()) }
            }
        }
        .navigationTitle("Mặt vòng và rung").navigationBarTitleDisplayMode(.inline)
        .onAppear { band.hold(.options) }
        .onDisappear { band.release(.options) }
        .alert("Vòng tay", isPresented: Binding(get: { band.notice != nil }, set: { if !$0 { band.notice = nil } })) {
            Button("OK") {}
        } message: { Text(band.notice ?? "") }
    }

    private var shown: some View {
        Section {
            ForEach(BandLook.Item.allCases, id: \.self) { item in
                Toggle(item.title, isOn: Binding(get: { settings.band.shown.contains(item) }, set: { on in
                    if on { settings.band.shown.insert(item) } else { settings.band.shown.remove(item) }
                }))
            }
        } header: { Text("Hiện trên vòng") } footer: {
            Text("Mũi tên và khoảng cách tới chỗ rẽ luôn hiện. Đồng hồ, giờ đến, thời gian và quãng đường còn lại nằm chung một dòng: chọn hơn hai mục thì chúng thay nhau mỗi 5 giây.")
        }
    }

    private var map: some View {
        Section {
            Toggle("Hiện bản đồ", isOn: $settings.band.map)
            Toggle("Cuộn tên đường dài", isOn: $settings.band.scroll)
            if settings.band.map {
                Picker("Mức phóng", selection: $settings.band.zoom) { ForEach(BandLook.Zoom.allCases, id: \.self) { Text($0.title).tag($0) } }
                Toggle("Tự thu xa khi đi nhanh", isOn: $settings.band.autoZoom)
                Picker("Độ nét", selection: $settings.band.sharpness) { ForEach(BandLook.Sharpness.allCases, id: \.self) { Text($0.title).tag($0) } }
                Toggle("Tên đường trên bản đồ", isOn: $settings.band.names).disabled(!settings.band.canWrite)
                Picker("Dấu xe", selection: $settings.band.mark) { ForEach(BandLook.Mark.allCases, id: \.self) { Text($0.title).tag($0) } }
                Picker("Màu tuyến đường", selection: $settings.band.route) { ForEach(BandLook.routePaints, id: \.self) { Text($0.title).tag($0) } }
                Picker("Mũi tên ở chỗ rẽ", selection: $settings.band.arrow) { ForEach(BandLook.arrowPaints, id: \.self) { Text($0.title).tag($0) } }
            }
        } header: { Text("Bản đồ") } footer: {
            Text("Độ nét càng thấp thì ảnh gửi sang vòng càng nhanh. Nếu bản đồ hiện chậm, hãy hạ một mức. Tên đường trên bản đồ cần mức Khá trở lên.")
        }
    }

    private var turns: some View {
        Section {
            Toggle("Rung ở chỗ rẽ", isOn: $settings.band.buzz)
            if settings.band.buzz {
                meters("Báo trước khi còn", $settings.band.before, [0, 100, 150, 200, 300, 500])
                meters("Rung tại chỗ rẽ khi còn", $settings.band.at, [20, 30, 50, 80, 100])
                pulses("Báo trước", "nhịp ngắn", $settings.band.beforePulses)
                pulses("Rẽ trái", "nhịp dài", $settings.band.leftPulses)
                pulses("Rẽ phải", "nhịp dài", $settings.band.rightPulses)
                Button("Rung thử trên vòng") { band.tryBuzzes() }.disabled(band.state != .ready)
            }
        } header: { Text("Rung ở chỗ rẽ") } footer: {
            Text("Cho hai bên số nhịp khác nhau thì không cần nhìn cũng biết rẽ bên nào. Rung thử: báo trước, rẽ trái, rồi rẽ phải.")
        }
    }

    private var warnings: some View {
        Section("Rung cảnh báo") {
            Toggle("Quá tốc độ", isOn: $settings.band.speeding)
            if settings.band.speeding {
                Picker("Khi vượt quá", selection: $settings.band.margin) { ForEach([0, 3, 5, 10], id: \.self) { Text("\($0) km/h").tag($0) } }
            }
            Toggle("Sắp tới camera", isOn: $settings.band.cameras)
            meters("Hiện và rung khi còn", $settings.band.cameraMeters, [200, 300, 500, 800, 1000])
        }
    }

    private var glass: some View {
        Section {
            Toggle("Độ sáng theo vòng", isOn: Binding(get: { settings.band.brightness == nil }, set: { settings.band.brightness = $0 ? nil : 70 }))
            if let level = settings.band.brightness {
                HStack {
                    Image(systemName: "sun.min").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { Double(level) }, set: { settings.band.brightness = Int($0.rounded()) }), in: 10...100, step: 5)
                        .accessibilityLabel("Độ sáng")
                    Image(systemName: "sun.max.fill").foregroundStyle(.secondary)
                }
            }
            Picker("Khi còn xa chỗ rẽ", selection: $settings.band.saving) { ForEach(BandLook.Saving.allCases, id: \.self) { Text($0.title).tag($0) } }
            if settings.band.saving != .none { meters("Sáng lại khi còn", $settings.band.wake, [100, 200, 300, 500]) }
        } header: { Text("Màn hình và pin") } footer: {
            switch settings.band.saving {
            case .none: Text("Màn hình vòng sáng suốt chuyến đi.")
            case .dim: Text("Màn hình giảm sáng giữa hai chỗ rẽ, sáng lại khi gần tới hoặc khi có cảnh báo. Dưới nắng có thể khó nhìn.")
            case .rest: Text("Màn hình tắt giữa hai chỗ rẽ; giơ tay để xem. Hãy bật nâng cổ tay để sáng màn hình trong cài đặt của vòng. Nếu vòng không tự sáng lại được, app chuyển sang giảm sáng tới hết chuyến.")
            }
        }
    }

    private func meters(_ title: String, _ value: Binding<Int>, _ choices: [Int]) -> some View {
        Picker(title, selection: value) { ForEach(choices, id: \.self) { Text($0 == 0 ? "Tắt" : "\($0) m").tag($0) } }
    }
    private func pulses(_ title: String, _ kind: String, _ value: Binding<Int>) -> some View {
        Stepper("\(title): \(value.wrappedValue) \(kind)", value: value, in: 1...4)
    }
}

extension BandLook.Item {
    var title: String {
        switch self {
        case .street: return "Tên đường"
        case .action: return "Cách rẽ bằng chữ"
        case .speed: return "Tốc độ"
        case .limit: return "Giới hạn tốc độ"
        case .camera: return "Camera phía trước"
        case .clock: return "Đồng hồ"
        case .eta: return "Giờ đến"
        case .time: return "Thời gian còn lại"
        case .far: return "Quãng đường còn lại"
        case .bar: return "Thanh tiến độ"
        case .steps: return "Chỗ rẽ sau đó"
        }
    }
}
extension BandLook.Zoom {
    var title: String { switch self { case .wide: return "Xa"; case .standard: return "Vừa"; case .close: return "Gần" } }
}
extension BandLook.Sharpness {
    var title: String {
        switch self { case .economy: return "Tiết kiệm"; case .medium: return "Vừa"; case .balanced: return "Khá"; case .sharp: return "Nét nhất" }
    }
}
extension BandLook.Mark {
    var title: String { switch self { case .arrow: return "Mũi tên"; case .bike: return "Xe máy"; case .car: return "Ô tô"; case .dot: return "Chấm tròn" } }
}
extension BandLook.Paint {
    var title: String {
        switch self {
        case .blue: return "Xanh dương"
        case .green: return "Xanh lá"
        case .purple: return "Tím"
        case .orange: return "Cam"
        case .white: return "Trắng"
        case .yellow: return "Vàng"
        }
    }
}
extension BandLook.Saving {
    var title: String { switch self { case .none: return "Vẫn sáng"; case .dim: return "Giảm sáng"; case .rest: return "Tắt, giơ tay để xem" } }
}
