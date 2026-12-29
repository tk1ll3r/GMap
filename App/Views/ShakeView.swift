import NavCore
import SwiftUI

/// Two shakes of the wrist in place of a button: the switch, and what they do now.
struct ShakeCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var band: BandManager
    @EnvironmentObject var settings: Settings
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Lắc cổ tay để điều khiển", isOn: Binding(get: { settings.shake.isOn }, set: { on in glide { settings.shake.isOn = on } }))
            if settings.shake.isOn {
                if band.isListed, band.needsInstall { Text("Cập nhật app GNavi trên vòng để dùng.").font(.subheadline).foregroundStyle(Color.warning) }
                if settings.shake.waiting != .nothing, !model.isAlwaysAllowed { AlwaysButton() }
                NavigationLink { ShakeView() } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(ShakePlan.Moment.allCases, id: \.self) { moment in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(moment.title).font(.footnote).foregroundStyle(.secondary)
                                    Text(settings.shake[moment].title(at: moment)).foregroundStyle(Color.primary)
                                }
                            }
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Chevron()
                    }
                    .contentShape(Rectangle()).accessibilityElement(children: .combine)
                }
                .buttonStyle(Pressable())
                Text(Self.about).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .card(padding: 18)
    }
    private static let about = "Lắc hai cái, iPhone cứ để trong túi. Bấm vào trên để đổi việc cho cú lắc hoặc lắc thử."
}

/// What two shakes do, how hard they have to be, and a place to try them.
struct ShakeView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var band: BandManager
    @EnvironmentObject var settings: Settings
    @Environment(\.scenePhase) private var phase
    @State private var isShown = false

    var body: some View {
        Form {
            Section {
                choice(.waiting)
                missing(.waiting)
                if settings.shake.isOn, settings.shake.waiting != .nothing, !model.isAlwaysAllowed { AlwaysButton() }
            } header: { Text("Khi lắc hai cái") } footer: { Text(settings.shake.waiting == .nothing ? Self.unused : Self.waiting + (model.isAlwaysAllowed ? Self.asleep : Self.awake)) }
            Section {
                choice(.hud)
                missing(.hud)
                choice(.ride)
            } footer: { Text(Self.moving) }
            Section {
                Picker("Lực lắc", selection: $settings.shake.force) { ForEach(ShakePlan.Force.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            } header: { Text("Lực lắc") } footer: { Text("Hay bật nhầm thì chọn Mạnh. Lắc mà vòng không nhận thì chọn Nhẹ.") }
            Section { trial } header: { Text("Lắc thử") } footer: { Text("Khi trang này đang mở, lắc chỉ để thử. Vòng rung một cái là đã nhận.") }
        }
        .navigationTitle("Lắc cổ tay").navigationBarTitleDisplayMode(.inline)
        .onAppear { isShown = true; reach(phase) }
        .onDisappear { isShown = false; reach(phase) }
        .onChange(of: phase) { reach($0) }
    }
    private func reach(_ phase: ScenePhase) {
        if isShown, phase == .active { model.tryShake(true) } else if !isShown || phase == .background { model.tryShake(false) }
    }

    private func choice(_ moment: ShakePlan.Moment) -> some View {
        Picker(moment.title, selection: $settings.shake[moment]) { ForEach(moment.deeds, id: \.self) { Text($0.title(at: moment)).tag($0) } }
    }
    /// The way home needs to know where that is.
    @ViewBuilder private func missing(_ moment: ShakePlan.Moment) -> some View {
        let spot: Library.Spot? = settings.shake[moment] == .home ? .home : settings.shake[moment] == .work ? .work : nil
        if let spot {
            NavigationLink { SpotEditor(spot: spot) } label: {
                PlaceRow(symbol: spot.symbol, colour: model.library.spots[spot] == nil ? .orange : .blue, name: "Vị trí \(spot.title)", note: model.library.note(spot))
            }
        }
    }

    @ViewBuilder private var trial: some View {
        if let trouble {
            Text(trouble).foregroundStyle(.secondary)
        } else if band.felt.shakes > 0 {
            Label("Đã nhận \(band.felt.shakes) lần" + (band.felt.last > 0 ? ", cú vừa rồi \(g(band.felt.last))" : ""), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            Text("Lắc cổ tay hai cái…")
            if band.felt.most >= 0.3 { Text("Mạnh nhất \(g(band.felt.most)), cần ba cú giật từ \(g(Double(settings.shake.force.jolt) / 10))").font(.subheadline).foregroundStyle(.secondary) }
        }
    }
    private var trouble: String? {
        if !settings.shake.isOn { return "Bật Lắc cổ tay để điều khiển ở tab Đồng hồ trước." }
        if model.isRiding { return "Đang đi, dừng chuyến rồi thử." }
        if band.state != .ready || !band.isListed { return "Đang nối vòng…" }
        if band.needsInstall { return "Cập nhật app GNavi trên vòng để thử." }
        return nil
    }
    private func g(_ force: Double) -> String { String(format: "%.1f g", force).replacingOccurrences(of: ".", with: ",") }

    private static let waiting = "Vòng chỉ nghe được cú lắc khi GNavi đang mở, nên iPhone tự mở sẵn một trang chờ có giờ và ngày. "
        + "Vuốt để thoát thì mặt đồng hồ trở lại, tới khi xe chạy hoặc bạn mở GNavi trên iPhone.\n"
    private static let asleep = "iPhone chờ mà không bật GPS, lắc rồi GPS mới chạy. Đã vuốt đóng GNavi trên iPhone thì mở lại app một lần."
    private static let awake = "Khi chưa cho phép vị trí Luôn luôn, iPhone phải giữ định vị suốt lúc chờ, nên chỉ chờ 30 phút sau lần dùng cuối. Sau đó, hoặc khi đã vuốt đóng GNavi trên iPhone, thì mở lại app một lần."
    private static let unused = "iPhone không mở sẵn trang chờ trên vòng, đỡ tốn pin hơn."
    private static let moving = "Hai trường hợp này chỉ nhận lắc khi xe đứng yên hoặc nhích chậm. Lúc xe chạy, đường xóc cũng làm rung tay."
}

/// Without the right to know the place at any time the phone cannot sleep while it waits for a shake.
private struct AlwaysButton: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button { model.askAlways() } label: {
            HStack(spacing: 12) {
                Image(systemName: "location.fill").foregroundStyle(.orange).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cho phép vị trí Luôn luôn").foregroundStyle(Color.primary)
                    Text("Để iPhone không phải bật định vị suốt lúc chờ lắc").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Chevron()
            }
            .multilineTextAlignment(.leading).contentShape(Rectangle())
        }
        .buttonStyle(Pressable())
    }
}
