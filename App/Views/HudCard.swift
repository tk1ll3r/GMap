import BandMap
import NavCore
import SwiftUI

/// The HUD as it sits on the arm, with a bit of the strap.
struct HudPicture: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        NavigationLink { BandLookView(isHud: true) } label: {
            BandPreview(look: settings.band, face: .hud, scale: 0.5)
                .background {
                    Rectangle().fill(LinearGradient(colors: [.clear, Color(white: 0.2), Color(white: 0.2), .clear], startPoint: .top, endPoint: .bottom))
                        .frame(width: 84).padding(.vertical, -24)
                }
                .padding(.vertical, 28).frame(maxWidth: .infinity)
        }
        .buttonStyle(Pressable()).accessibilityHidden(true)
    }
}

/// Riding without a route: the switch for the HUD on the Band, how it stands, and what it shows and reads out.
struct HudCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var band: BandManager
    @EnvironmentObject var settings: Settings
    @State private var isExplained = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 4) {
                Text("HUD khi không dẫn đường").font(.title3.weight(.semibold)).accessibilityHidden(true)
                Button { glide { isExplained.toggle() } } label: { Image(systemName: "info.circle").font(.title3).foregroundStyle(.blue).frame(width: 44, height: 44) }
                    .buttonStyle(Pressable()).accessibilityLabel(isExplained ? "Ẩn giải thích" : "HUD là gì")
                Spacer(minLength: 0)
                Toggle("HUD khi không dẫn đường", isOn: Binding(get: { settings.hud }, set: { on in glide { settings.hud = on } })).labelsHidden()
            }
            if isExplained { Text(Self.about).font(.subheadline).foregroundStyle(.secondary) }
            if settings.hud {
                state
                Divider()
                choices
            }
            Divider()
            shake
        }
        .card(padding: 18)
    }
    private static let about = "Khi bạn đi mà không cần chỉ đường, vòng hiện giới hạn tốc độ, tốc độ đang chạy, tên đường, biển cấm rẽ và camera phía trước. "
        + "iPhone đọc trước khi tới. HUD nghỉ khi xe đứng yên 5 phút và tự bật lại khi xe chạy. "
        + "Biển báo lấy từ OpenStreetMap nên còn thiếu nhiều: không thấy báo không có nghĩa là không có biển. "
        + "HUD dùng GPS và giữ kết nối với vòng cả khi tắt màn hình, nên tốn pin hơn."

    // MARK: How it stands

    @ViewBuilder private var state: some View {
        if model.isRough {
            notice("Cần Vị trí chính xác để biết bạn đang ở đường nào") { Button("Bật") { model.askPrecise() } }
        } else if model.hud == .on { onBand } else { notice("Tự bật khi xe chạy") { Button("Hiện ngay") { model.showHud() } } }
    }
    @ViewBuilder private var onBand: some View {
        if case .failed(let trouble) = band.state { Text("Đang chạy trên iPhone. " + trouble.text).foregroundStyle(Color.warning) } else {
            Text(progress).foregroundStyle(.secondary)
        }
    }
    /// How far the HUD has come on its way to the Band.
    private var progress: String {
        guard band.state == .ready, band.isListed else { return "Đang nối vòng…" }
        guard band.installedVersion != nil else { return "Đang chạy trên iPhone. Cài app GNavi lên vòng để xem trên cổ tay." }
        guard band.showsHud else { return "Đang mở app trên vòng…" }
        return band.needsInstall ? "Đang hiện trên vòng. Cập nhật app trên vòng để thấy hình biển báo." : "Đang hiện trên vòng"
    }
    private func notice<Action: View>(_ words: String, @ViewBuilder _ action: () -> Action) -> some View {
        HStack(spacing: 12) {
            Text(words).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            action().font(.body.weight(.semibold)).buttonStyle(.borderless).frame(minHeight: 44).fixedSize()
        }
    }

    // MARK: Without the phone

    @ViewBuilder private var shake: some View {
        Toggle("Lắc vòng để bật HUD", isOn: Binding(get: { settings.hudShake }, set: { on in glide { settings.hudShake = on } }))
        if settings.hudShake {
            if band.isListed, band.needsInstall { Text("Cập nhật app GNavi trên vòng để dùng.").font(.subheadline).foregroundStyle(Color.warning) }
            Text(Self.shaking).font(.subheadline).foregroundStyle(.secondary)
        }
    }
    private static let shaking = "Chỉ cần lắc cổ tay hai cái, iPhone cứ để trong túi. "
        + "Vòng chỉ nghe được cú lắc khi GNavi đang mở, nên iPhone tự mở sẵn GNavi trên vòng. Trang chờ hiện giờ và ngày thay cho mặt đồng hồ. "
        + "Vuốt để thoát thì mặt đồng hồ trở lại, tới khi xe chạy hoặc bạn mở GNavi trên iPhone.\n"
        + "iPhone chờ tới 2 giờ sau lần dùng cuối. Quá 2 giờ, hoặc khi đã vuốt đóng GNavi trên iPhone, thì mở lại app một lần."

    // MARK: What can be chosen

    @ViewBuilder private var choices: some View {
        row("Phương tiện") {
            Picker("Phương tiện", selection: $settings.vehicle) {
                Text("Xe máy").tag(Vehicle.motorbike)
                Text("Ô tô").tag(Vehicle.car)
                Text("Xe điện, 50cc").tag(Vehicle.moped)
            }
        }
        row("Tay đeo") {
            Picker("Tay đeo", selection: $settings.band.wrist) { ForEach(BandLook.Wrist.allCases, id: \.self) { Text($0.title).tag($0) } }
        }
        ItemToggle(item: .camera, face: .hud, title: "Camera phạt nguội")
        ItemToggle(item: .bans, face: .hud)
        ItemToggle(item: .limit, face: .hud)
        ItemToggle(item: .hazards, face: .hud)
        Divider()
        Toggle("Đọc bằng giọng nói", isOn: $settings.hudVoice)
        NavigationLink { BandLookView(isHud: true) } label: {
            HStack(spacing: 12) {
                Text("Giao diện HUD").foregroundStyle(Color.primary)
                Spacer(minLength: 0)
                Chevron()
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(Pressable())
    }
    private func row<Choice: View>(_ title: String, @ViewBuilder _ choice: () -> Choice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            choice().pickerStyle(.segmented)
        }
    }
}
