import BandLink
import BandMap
import SwiftUI

/// The Band: how it is, what is on it, and what can be done with it.
struct WatchView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var band: BandManager
    @EnvironmentObject var settings: Settings
    @Environment(\.scenePhase) private var phase
    @State private var isShown = false
    /// The user has let go of the Band: it is left alone until they come back.
    @State private var isLeft = false
    @State private var setUp: SetUpView.Step?
    @State private var forgetting = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(spacing: 12) { if band.isSetUp { known } else { unknown } }.padding(.horizontal, 16).padding(.bottom, 24)
                }
            }
            .background(Color.ground)
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear {
            isShown = true
            isLeft = false
            band.findWatches()
            reach(phase)
        }
        .onDisappear {
            isShown = false
            reach(phase)
        }
        .onChange(of: phase) { reach($0) }
        .sheet(item: $setUp) { SetUpView(step: $0) }
        .confirmationDialog("Quên vòng này?", isPresented: $forgetting, titleVisibility: .visible) {
            Button("Quên vòng", role: .destructive) { band.forget() }
        } message: { Text("Muốn dùng lại thì phải chọn thư mục Mi Fitness lần nữa.") }
        .alert("Đồng hồ", isPresented: Binding(get: { band.notice != nil }, set: { if !$0 { band.notice = nil } })) {
            Button("OK") {}
        } message: { Text(band.notice ?? "") }
    }
    /// The Band is held only while this page is in sight; at other times it belongs to Mi Fitness.
    private func reach(_ phase: ScenePhase) {
        if isShown, !isLeft, phase == .active { band.hold(.screen) } else if !isShown || phase == .background { band.release(.screen) }
    }

    // MARK: Head

    private var header: some View {
        HStack(spacing: 12) {
            Text("Đồng hồ").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if band.isSetUp { chooser }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 10)
    }
    private var chooser: some View {
        Menu {
            ForEach(band.watches) { watch in
                Button { band.choose(watch) } label: {
                    if watch.id == band.watch?.id { Label(watch.title, systemImage: "checkmark") } else { Text(watch.title) }
                }
            }
            Button { setUp = .folder } label: { Label("Chọn lại thư mục Mi Fitness", systemImage: "folder") }
        } label: {
            HStack(spacing: 8) {
                Badge(symbol: "applewatch", colour: .orange, size: 26)
                Text(brief).font(.headline)
                Image(systemName: "chevron.down").font(.footnote.weight(.bold))
            }
            .foregroundStyle(.blue).padding(.leading, 10).padding(.trailing, 14).frame(height: 46).glass(in: Capsule())
        }
        .accessibilityLabel("Chọn đồng hồ, đang dùng \(band.name)")
    }
    /// "Xiaomi Smart Band 10 1A2B" is too long for a corner.
    private var brief: String {
        guard let at = band.name.range(of: "Band", options: .caseInsensitive) else { return "Vòng" }
        return band.name[at.lowerBound...].split(separator: " ").prefix(2).joined(separator: " ")
    }

    // MARK: A Band that is known

    @ViewBuilder private var known: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(band.name).font(.headline)
                Text(line).font(.footnote).foregroundStyle(isTroubled ? Color.warning : .secondary)
            }
            Spacer(minLength: 0)
            menu
        }
        .padding(.leading, 4)
        link
        if band.isListed, band.needsInstall || band.installing != nil { InstallCard() }
        if settings.hud { HudPicture() } else {
            HStack(spacing: 12) {
                NavigationLink { BandLookView() } label: { BandPreview(look: settings.band, scale: 0.44) }.buttonStyle(Pressable())
                    .accessibilityHidden(true)
                VStack(spacing: 12) {
                    fact(battery.symbol, battery.colour, battery.label, battery.value)
                    NavigationLink { BandLookView() } label: { fact("paintbrush.fill", .orange, nil, "Tuỳ chỉnh giao diện", opens: true) }.buttonStyle(Pressable())
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        HudCard()
        ShakeCard()
        if band.facts.tellsQuiet == true || band.owesQuiet { QuietCard() }
        if settings.hud {
            FactCard(symbol: battery.symbol, colour: battery.colour, label: battery.label, value: battery.value)
            customize
        }
        NavigationLink { BandAppsView() } label: {
            FactCard(symbol: "square.grid.2x2.fill", colour: .blue, label: "Ứng dụng", value: band.facts.apps.map { "\($0.count)" } ?? "—", opens: true)
        }
        .buttonStyle(Pressable())
        FactCard(symbol: "internaldrive.fill", colour: .indigo, label: "Bộ nhớ", value: room)
        NavigationLink { SoftwareView() } label: {
            FactCard(symbol: "gearshape.fill", colour: .gray, label: "Phần mềm", value: software, opens: true, calls: band.isListed && band.needsInstall)
        }
        .buttonStyle(Pressable())
        trial
        if !band.watches.isEmpty {
            Text("Đồng hồ trong Mi Fitness").font(.headline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 8).padding(.top, 10).accessibilityAddTraits(.isHeader)
            ForEach(band.watches) { watch in
                Button { band.choose(watch) } label: { row(watch) }.buttonStyle(Pressable())
            }
        }
    }
    private var battery: (symbol: String, colour: Color, label: String, value: String) {
        (band.isCharging ? "battery.100.bolt" : "battery.100", band.isCharging ? .green : .gray, band.isCharging ? "Pin, đang sạc" : "Pin",
         band.battery.map { "\($0)%" } ?? "—")
    }
    private var customize: some View {
        NavigationLink { BandLookView() } label: {
            FactCard(symbol: "paintbrush.fill", colour: .orange, label: "Chữ, bản đồ, độ sáng, rung", value: "Tuỳ chỉnh giao diện", opens: true)
        }
        .buttonStyle(Pressable())
    }
    /// Fills the height beside the picture.
    private func fact(_ symbol: String, _ colour: Color, _ label: String?, _ value: String, opens: Bool = false) -> some View {
        HStack(spacing: 12) {
            Badge(symbol: symbol, colour: colour)
            VStack(alignment: .leading, spacing: 2) {
                if let label { Text(label).font(.subheadline).foregroundStyle(.secondary) }
                Text(value).font(label == nil ? .subheadline.weight(.semibold) : .title3.weight(.semibold)).foregroundStyle(.primary).multilineTextAlignment(.leading)
            }
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if opens { Chevron() }
        }
        .frame(maxHeight: .infinity).card()
        .accessibilityElement(children: .combine)
    }
    private func row(_ watch: PairedWatch) -> some View {
        HStack(spacing: 14) {
            Badge(symbol: "applewatch", colour: watch.isBand ? .orange : .gray)
            VStack(alignment: .leading, spacing: 2) {
                Text(watch.title).font(.body.weight(.semibold)).foregroundStyle(.primary).multilineTextAlignment(.leading)
                if !watch.isBand { Text("GNavi chỉ nối được Xiaomi Smart Band").font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if watch.id == band.watch?.id { Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(.blue) }
        }
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(watch.id == band.watch?.id ? .isSelected : [])
    }
    private var trial: some View {
        Button { model.trySample() } label: {
            FactCard(symbol: "play.fill", colour: .teal, label: "Tuyến mẫu ở Quận 3, không cần di chuyển", value: "Chạy thử 30 km/h", opens: true)
        }
        .buttonStyle(Pressable()).disabled(model.isRiding)
    }
    private var menu: some View {
        Menu {
            Button { band.test() } label: { Label("Gửi thử một chỉ dẫn", systemImage: "paperplane") }.disabled(band.state != .ready)
            Button { band.tryBuzzes() } label: { Label("Rung thử", systemImage: "waveform") }.disabled(band.state != .ready)
            Divider()
            Button { setUp = .folder } label: { Label("Chọn lại thư mục Mi Fitness", systemImage: "folder") }
            Button(role: .destructive) { forgetting = true } label: { Label("Quên vòng này", systemImage: "trash") }
        } label: { Image(systemName: "ellipsis.circle").font(.title2).foregroundStyle(.blue).frame(width: 44, height: 44) }
            .accessibilityLabel("Việc khác")
    }

    private var isTroubled: Bool { if case .failed = band.state { return true } else { return false } }
    private var line: String {
        switch band.state {
        case .off: return "Đã lưu, chưa kết nối"
        case .searching: return "Đang tìm vòng…"
        case .connecting: return "Đang kết nối…"
        case .ready: return "Đã kết nối"
        case .failed(let trouble): return trouble.text
        }
    }
    @ViewBuilder private var link: some View {
        switch band.state {
        case .ready: Button("Ngắt kết nối") { leave() }.buttonStyle(QuietButton(isWide: false))
        case .searching, .connecting:
            Button { leave() } label: { HStack(spacing: 10) { ProgressView(); Text("Dừng") } }.buttonStyle(QuietButton(isWide: false))
        case .failed(.noKey), .failed(.keyRejected): Button("Chọn thư mục Mi Fitness") { setUp = .folder }.buttonStyle(MainButton(isWide: false))
        case .failed(.radio(.bluetoothDenied)): Button("Mở Cài đặt") { PhoneSettings.open() }.buttonStyle(MainButton(isWide: false))
        case .off, .failed:
            Button("Kết nối") {
                isLeft = false
                band.hold(.screen)
            }
            .buttonStyle(MainButton(isWide: false))
        }
    }
    private func leave() {
        isLeft = true
        model.letGoOfBand()
    }
    private var room: String {
        guard let used = band.facts.used, let total = band.facts.total, total > 0 else { return "—" }
        return "\(used >> 20) / \(total >> 20) MB"
    }
    private var software: String {
        let own = band.installedVersion.map { "GNavi \($0)" }
        return [band.facts.firmware, own].compactMap { $0 }.joined(separator: " · ").nonEmpty ?? "—"
    }

    // MARK: No Band yet

    @ViewBuilder private var unknown: some View {
        BandPreview(look: settings.band, scale: 0.6).padding(.vertical, 8)
        Text("Chỉ đường trên cổ tay").font(.title2.bold()).multilineTextAlignment(.center)
        Text("Nối Xiaomi Smart Band để xem bản đồ, chỗ rẽ, tốc độ và camera khi đang đi. Vòng rung trước mỗi lần rẽ.")
            .foregroundStyle(.secondary).multilineTextAlignment(.center)
        Button("Nối vòng tay") { setUp = .pair }.buttonStyle(MainButton()).padding(.top, 6)
        customize
        trial
    }
}

extension String { var nonEmpty: String? { isEmpty ? nil : self } }

enum PhoneSettings {
    /// This app's page in the Settings of the iPhone.
    static func open() { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
}

/// Whether other apps may put their notifications over the map on the Band.
struct QuietCard: View {
    @EnvironmentObject var band: BandManager
    @EnvironmentObject var settings: Settings
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Ẩn thông báo khi xem bản đồ", isOn: Binding(get: { settings.bandQuiet }, set: { on in glide { settings.bandQuiet = on } }))
            if settings.bandQuiet {
                if band.quietState == .refused { warning("Vòng không nhận lệnh Không làm phiền nên thông báo vẫn hiện.") }
                Text(Self.about).font(.subheadline).foregroundStyle(.secondary)
            }
            if band.owesQuiet, band.state != .ready {
                warning("Vòng còn đang Không làm phiền từ chuyến trước. Bấm Kết nối để GNavi trả lại như cũ, hoặc tự tắt trên vòng.")
            }
        }
        .card(padding: 18)
    }
    private func warning(_ words: String) -> some View { Text(words).font(.subheadline).foregroundStyle(Color.warning) }
    private static let about = "Khi GNavi đang hiện trên vòng, lúc dẫn đường hay lúc bật HUD, vòng chuyển sang Không làm phiền: "
        + "tin nhắn và cuộc gọi không rung, không bật lên. iPhone vẫn báo như thường. "
        + "Rời GNavi trên vòng hoặc kết thúc chuyến thì vòng trở lại như trước."
}

/// Our app on the Band: missing, old, on its way, or refused.
struct InstallCard: View {
    @EnvironmentObject var band: BandManager
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let done = band.installing {
                Text("Đang cài app lên vòng, \(Int(done * 100))%").font(.headline).monospacedDigit()
                ProgressView(value: done).tint(.blue)
                Text("Để iPhone gần vòng cho tới khi xong.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(band.installedVersion == nil ? "Vòng chưa có app GNavi" : "App trên vòng là bản cũ").font(.headline)
                if let trouble = band.installTrouble { Text(trouble).font(.subheadline).foregroundStyle(Color.warning) } else {
                    Text(band.installedVersion == nil ? "App này hiện bản đồ và chỗ rẽ. Khi chưa cài, vòng chỉ nhận thông báo." : "Cập nhật để vòng hiện đúng giao diện đã chọn.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Button(band.installedVersion == nil ? "Cài app lên vòng" : "Cập nhật app trên vòng") { band.install() }.buttonStyle(MainButton())
                    .disabled(band.state != .ready)
            }
        }
        .card()
    }
}

/// What is installed on the Band.
struct BandAppsView: View {
    @EnvironmentObject var band: BandManager
    @State private var asked: BandManager.Facts.App?

    var body: some View {
        List {
            Section {
                ForEach(band.facts.apps ?? []) { app in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.package == BandManager.package ? "GNavi" : app.name)
                            Text("Bản \(app.version)").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if band.removing == app.package { ProgressView() } else {
                            Button(role: .destructive) { asked = app } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                                .buttonStyle(.borderless).disabled(band.state != .ready || band.removing != nil || band.installing != nil)
                                .accessibilityLabel("Xoá \(app.name)")
                        }
                    }
                }
                if band.facts.apps?.isEmpty ?? true { Text(band.isListed ? "Chưa có app nào cài thêm." : "Kết nối vòng để xem danh sách.").foregroundStyle(.secondary) }
            } footer: { Text(band.state == .ready ? "Đây là các app cài thêm. App có sẵn của vòng không nằm trong danh sách." : "Kết nối vòng để xoá app.") }
        }
        .navigationTitle("Ứng dụng trên vòng").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Xoá app khỏi vòng?", isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), titleVisibility: .visible, presenting: asked) { app in
            Button("Xoá \(app.package == BandManager.package ? "GNavi" : app.name)", role: .destructive) { band.remove(app.package) }
        } message: { app in
            Text(app.package == BandManager.package ? "Vòng sẽ chỉ còn nhận chỉ dẫn dạng thông báo. Có thể cài lại bất cứ lúc nào." : "Muốn dùng lại thì phải cài từ nơi bạn đã lấy app.")
        }
    }
}

struct SoftwareView: View {
    @EnvironmentObject var band: BandManager
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                FactCard(symbol: "gearshape.fill", colour: .gray, label: "Phần mềm của vòng", value: band.facts.firmware ?? "—")
                FactCard(symbol: "location.north.fill", colour: .blue, label: "App GNavi trên vòng", value: own)
                if band.isListed, band.needsInstall || band.installing != nil { InstallCard() } else if band.state != .ready {
                    Text("Kết nối vòng để cài hoặc cập nhật app.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
                }
            }
            .padding(16)
        }
        .background(Color.ground)
        .navigationTitle("Phần mềm").navigationBarTitleDisplayMode(.inline)
    }
    private var own: String {
        guard let version = band.installedVersion else { return band.isListed ? "Chưa cài" : "—" }
        return "Bản \(version)" + (version < BandManager.watchVersion ? ", có bản \(BandManager.watchVersion)" : "")
    }
}
