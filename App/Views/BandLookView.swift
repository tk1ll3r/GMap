import BandMap
import SwiftUI

/// The Band's faces: a picture of the chosen one, and a card for everything that can be changed about it.
struct BandLookView: View {
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var band: BandManager
    /// The face for riding without a route is being changed. Of the other two, the one that is chosen here is the one for a route.
    @State var isHud = false
    @State private var asking = false

    private var look: BandLook { settings.band }
    private var face: BandLook.Face { isHud ? .hud : look.map ? .map : .text }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Picker("Mặt vòng", selection: Binding(get: { face }, set: { isHud = $0 == .hud; if $0 != .hud { settings.band.map = $0 == .map } })) {
                    Text("Chữ").tag(BandLook.Face.text)
                    Text("Bản đồ").tag(BandLook.Face.map)
                    Text("HUD").tag(BandLook.Face.hud)
                }
                .pickerStyle(.segmented)
                HStack(spacing: 14) {
                    // The picture leads to where its pieces can be moved.
                    NavigationLink { BandTuneView(face: face) } label: { BandPreview(look: look, face: face, scale: 0.72) }.buttonStyle(Pressable()).accessibilityHidden(true)
                    VStack(spacing: 10) { subjects }.frame(maxWidth: .infinity)
                }
                NavigationLink { SavingPage() } label: {
                    FactCard(symbol: "battery.75", colour: .green, label: "Tiết kiệm pin", value: look.savingWords, opens: true)
                }
                .buttonStyle(Pressable())
                Button("Về mặc định", role: .destructive) { asking = true }.font(.body).frame(minHeight: 44)
                    .disabled(look == BandLook())
                    .confirmationDialog("Đưa cả ba mặt vòng về mặc định?", isPresented: $asking, titleVisibility: .visible) {
                        Button("Về mặc định", role: .destructive) { settings.band = BandLook() }
                    }
            }
            .padding(.horizontal, 16).padding(.bottom, 20)
        }
        .background(Color.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text("Tuỳ chỉnh giao diện").font(.headline)
                    Text(band.name).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            }
        }
    }

    @ViewBuilder private var subjects: some View {
        if face == .map { subject("map.fill", .blue, "Bản đồ", look.paper.title + ", " + look.zoom.title.lowercased()) { MapPage() } }
        if isHud { subject("rectangle.3.group.fill", .blue, "Kiểu", look.hudStyle.title) { HudPage() } }
        subject("textformat.size", .orange, "Cỡ & vị trí", look.isTuned(face) ? "Đã sửa" : "Mặc định") { BandTuneView(face: face) }
        subject("clock.fill", .cyan, "Thông tin", "\(look.facts(on: face)) mục") { FactsPage(face: face) }
        subject("gauge.with.needle", .red, "Tốc độ", look.speedWords(on: face)) { SpeedPage(face: face) }
        subject("sun.max.fill", .orange, "Độ sáng", look.brightness.map { "\($0)%" } ?? "Theo vòng") { LightPage() }
        subject("waveform", .pink, "Rung", look.buzzes ? "Bật" : "Tắt") { BuzzPage() }
        subject("applewatch.side.right", .indigo, "Tay đeo", look.wrist.title) { WristPage(face: face) }
    }
    private func subject<Page: View>(_ symbol: String, _ colour: Color, _ title: String, _ value: String, @ViewBuilder _ page: () -> Page) -> some View {
        NavigationLink { page() } label: {
            HStack(spacing: 10) {
                Badge(symbol: symbol, colour: colour, size: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(value).font(.footnote).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 40).card(padding: 12)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(Pressable())
    }
}

/// One subject: the picture stays in sight while its choices are changed.
private struct LookPage<Content: View>: View {
    let title: String
    /// The picture to go with it; nil for choices that cannot be seen.
    var face: BandLook.Face?
    @ViewBuilder let content: Content
    @EnvironmentObject private var settings: Settings
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        let layout = height == .compact ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            if let face { BandPreview(look: settings.band, face: face, scale: 0.44, isLevel: true).padding(10).frame(maxWidth: height == .compact ? nil : .infinity) }
            Form { content }
        }
        .background(Color.ground)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

private struct MapPage: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        LookPage(title: "Bản đồ", face: .map) {
            Section {
                Picker("Mức phóng", selection: $settings.band.zoom) { ForEach(BandLook.Zoom.allCases, id: \.self) { Text($0.title).tag($0) } }
                Toggle("Tự thu xa khi đi nhanh", isOn: $settings.band.autoZoom)
                Picker("Nền", selection: $settings.band.paper) { ForEach(BandLook.Paper.allCases, id: \.self) { Text($0.title).tag($0) } }
                Picker("Màu tuyến đường", selection: $settings.band.route) { ForEach(BandLook.routePaints, id: \.self) { Text($0.title).tag($0) } }
                Picker("Mũi tên ở chỗ rẽ", selection: $settings.band.arrow) { ForEach(BandLook.arrowPaints, id: \.self) { Text($0.title).tag($0) } }
                Picker("Dấu xe", selection: $settings.band.mark) { ForEach(BandLook.Mark.allCases, id: \.self) { Text($0.title).tag($0) } }
            }
            Section {
                Picker("Độ nét", selection: $settings.band.sharpness) { ForEach(BandLook.Sharpness.allCases, id: \.self) { Text($0.title).tag($0) } }
                Toggle("Tên đường trên bản đồ", isOn: $settings.band.names).disabled(!settings.band.canWrite)
            } footer: { Text("Ảnh kém nét thì sang vòng nhanh hơn. Nếu bản đồ hiện chậm, hãy hạ một mức. Tên đường cần mức Khá trở lên.") }
        }
    }
}

private struct HudPage: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        LookPage(title: "Kiểu", face: .hud) {
            Section {
                Picker("Phần to nhất", selection: $settings.band.hudStyle) { ForEach(BandLook.HudStyle.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.inline).labelsHidden()
            } header: { Text("Phần to nhất") } footer: { Text("Cỡ và vị trí được nhớ riêng cho từng kiểu.") }
            Section {
                Stepper("Số biển báo: \(settings.band.hudRows)", value: $settings.band.hudRows, in: 1...BandLook.mostRows)
            } footer: { Text("Biển báo và camera phía trước, gần nhất nằm trên cùng. Bớt dòng thì phần còn lại to hơn.") }
        }
    }
}

private struct FactsPage: View {
    @EnvironmentObject var settings: Settings
    let face: BandLook.Face
    private static let words: [BandLook.Item] = [.street, .action, .steps, .camera], trip: [BandLook.Item] = [.clock, .eta, .time, .far, .bar]
    private static let signs: [BandLook.Item] = [.limit, .camera, .bans, .hazards], others: [BandLook.Item] = [.speed, .street, .clock]
    var body: some View {
        LookPage(title: "Thông tin", face: face) {
            if face == .hud {
                Section { toggles(Self.signs) } header: { Text("Biển báo và camera") } footer: { Text("Mục nào tắt thì vòng không hiện và iPhone cũng không đọc.") }
                Section { toggles(Self.others) }
            } else {
                Section { toggles(Self.words) } header: { Text("Chỗ rẽ và đường đi") } footer: {
                    Text(face == .map ? "Chọn riêng cho mặt bản đồ. Mặt chữ giữ lựa chọn của nó." : "Chọn riêng cho mặt chữ. Mặt bản đồ giữ lựa chọn của nó.")
                }
                Section { toggles(Self.trip) } header: { Text("Thời gian và quãng đường") } footer: {
                    Text("Giờ đến, thời gian và quãng đường còn lại nằm chung một dòng. Bật cả ba thì chúng thay nhau mỗi 5 giây.")
                }
            }
            Section { Toggle("Cuộn tên đường dài", isOn: $settings.band.scroll) } footer: { Text("Khi tắt, tên dài xuống tối đa hai dòng.") }
        }
    }
    private func toggles(_ items: [BandLook.Item]) -> some View { ForEach(items, id: \.self) { ItemToggle(item: $0, face: face) } }
}
struct ItemToggle: View {
    let item: BandLook.Item
    let face: BandLook.Face
    var title: String?
    @EnvironmentObject var settings: Settings
    var body: some View {
        Toggle(title ?? item.title, isOn: Binding(get: { settings.band.shows(item, on: face) }, set: { settings.band.show(item, on: face, $0) }))
    }
}

private struct SpeedPage: View {
    @EnvironmentObject var settings: Settings
    let face: BandLook.Face
    var body: some View {
        LookPage(title: "Tốc độ", face: face) {
            Section {
                ItemToggle(item: .speed, face: face)
                ItemToggle(item: .limit, face: face)
            }
            Section {
                Stepper(value: $settings.band.trim, in: -5...10) {
                    Text("Bù tốc độ: " + (settings.band.trim > 0 ? "+" : "") + "\(settings.band.trim) km/h")
                }
            } footer: { Text("GPS 50 km/h thì vòng hiện \(settings.band.shown(50)) km/h. Đồng hồ trên xe thường chỉ cao hơn GPS vài km/h.") }
            Section {
                Toggle("Rung khi quá tốc độ", isOn: $settings.band.speeding)
                if settings.band.speeding {
                    Picker("Khi vượt quá", selection: $settings.band.margin) { ForEach([0, 3, 5, 10], id: \.self) { Text("\($0) km/h").tag($0) } }
                }
            }
        }
    }
}

private struct LightPage: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        LookPage(title: "Độ sáng") {
            Section {
                Toggle("Theo vòng", isOn: Binding(get: { settings.band.brightness == nil }, set: { settings.band.brightness = $0 ? nil : 70 }))
                if let level = settings.band.brightness {
                    HStack(spacing: 12) {
                        Image(systemName: "sun.min").foregroundStyle(.secondary)
                        Slider(value: Binding(get: { Double(level) }, set: { settings.band.brightness = Int($0.rounded()) }), in: 10...100, step: 5)
                            .accessibilityLabel("Độ sáng")
                        Image(systemName: "sun.max.fill").foregroundStyle(.secondary)
                    }
                }
            } footer: { Text("Chỉ áp dụng khi GNavi đang hiện trên vòng.") }
        }
    }
}

private struct BuzzPage: View {
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var band: BandManager
    var body: some View {
        LookPage(title: "Rung") {
            Section {
                Toggle("Rung ở chỗ rẽ", isOn: $settings.band.buzz)
                if settings.band.buzz {
                    meters("Báo trước khi còn", $settings.band.before, [0, 100, 150, 200, 300, 500])
                    meters("Rung tại chỗ rẽ khi còn", $settings.band.at, [20, 30, 50, 80, 100])
                }
            }
            if settings.band.buzz {
                Section {
                    pulses("Báo trước", "nhịp ngắn", $settings.band.beforePulses)
                    pulses("Rẽ trái", "nhịp dài", $settings.band.leftPulses)
                    pulses("Rẽ phải", "nhịp dài", $settings.band.rightPulses)
                    Button("Rung thử trên vòng") { band.tryBuzzes() }.disabled(band.state != .ready)
                } header: { Text("Số nhịp") } footer: {
                    Text(band.state == .ready ? "Cho hai bên số nhịp khác nhau thì không cần nhìn cũng biết rẽ bên nào." : "Kết nối vòng ở tab Đồng hồ để rung thử.")
                }
            }
            Section {
                Toggle("Rung khi sắp tới camera", isOn: $settings.band.cameras)
                meters("Báo camera khi còn", $settings.band.cameraMeters, [200, 300, 500, 800, 1000])
            } footer: { Text("Hai nhịp ngắn, và hình camera hiện trên vòng tới khi đi qua. Còn 200 m mà vẫn chạy quá tốc độ thì vòng rung ba nhịp và hiện thẻ đỏ. Mặt HUD hiện camera từ 1 km.") }
            Section {
                Toggle("Rung khi sắp tới biển báo", isOn: $settings.band.signs)
            } footer: { Text("Chỉ có ở mặt HUD, một nhịp ngắn khi còn 200 m. Trong phố có nhiều biển cấm rẽ nên vòng sẽ rung khá thường xuyên.") }
        }
    }
    private func meters(_ title: String, _ value: Binding<Int>, _ choices: [Int]) -> some View {
        Picker(title, selection: value) { ForEach(choices, id: \.self) { Text($0 == 0 ? "Tắt" : "\($0) m").tag($0) } }
    }
    private func pulses(_ title: String, _ kind: String, _ value: Binding<Int>) -> some View {
        Stepper("\(title): \(value.wrappedValue) \(kind)", value: value, in: 1...4)
    }
}

private struct WristPage: View {
    @EnvironmentObject var settings: Settings
    let face: BandLook.Face
    var body: some View {
        LookPage(title: "Tay đeo", face: face) {
            Section {
                Picker("Hướng mặt vòng", selection: $settings.band.wrist) { ForEach(BandLook.Wrist.allCases, id: \.self) { Text($0.about).tag($0) } }
                    .pickerStyle(.inline).labelsHidden()
            } footer: { Text("Nằm ngang: chữ và bản đồ chạy dọc theo cẳng tay, đọc thẳng khi tay đang cầm lái. Cỡ và vị trí được nhớ riêng cho từng hướng.") }
        }
    }
}

private struct SavingPage: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        LookPage(title: "Tiết kiệm pin") {
            Section {
                Toggle("Chỉ hiện bản đồ gần chỗ rẽ", isOn: $settings.band.nearTurns).disabled(!settings.band.map)
            } footer: { Text("Còn hơn 1 km tới chỗ rẽ thì vòng chuyển sang mặt chữ và ngừng tải ảnh. Bản đồ trở lại từ 500 m.") }
            Section {
                Picker("Màn hình khi còn xa chỗ rẽ", selection: $settings.band.saving) { ForEach(BandLook.Saving.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.inline).labelsHidden()
                if settings.band.saving != .none {
                    Picker("Sáng lại khi còn", selection: $settings.band.wake) { ForEach([100, 200, 300, 500], id: \.self) { Text("\($0) m").tag($0) } }
                }
            } header: { Text("Màn hình khi còn xa chỗ rẽ") } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    switch settings.band.saving {
                    case .none: Text("Màn hình vòng sáng suốt chuyến đi.")
                    case .dim: Text("Màn hình giảm sáng giữa hai chỗ rẽ, sáng lại khi gần tới hoặc khi có cảnh báo. Dưới nắng có thể khó nhìn.")
                    case .rest: Text("Màn hình tắt giữa hai chỗ rẽ, giơ tay để xem. Hãy bật nâng cổ tay để sáng màn hình trong cài đặt của vòng. Nếu vòng không tự sáng lại được, app chuyển sang giảm sáng tới hết chuyến.")
                    }
                    if settings.band.saving != .none { Text("Trên mặt HUD, biển báo và camera được tính như chỗ rẽ.") }
                }
            }
        }
    }
}

/// Moves and resizes the pieces right on the picture.
private struct BandTuneView: View {
    @EnvironmentObject var settings: Settings
    @Environment(\.verticalSizeClass) private var height
    let face: BandLook.Face
    /// While a finger is on the glass. The Band hears of it when the finger is gone.
    @State private var draft: BandLook?
    @State private var held: (part: BandLayout.Part, tune: BandLook.Tune)?
    @State private var part: BandLayout.Part?

    private var look: BandLook { draft ?? settings.band }

    var body: some View {
        let isSide = height == .compact
        let layout = isSide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 14))
        layout {
            BandPreview(look: look, face: face, scale: isSide ? 0.5 : look.wrist == .upright ? 0.74 : 0.66, isLevel: true, marked: part, note: place) { drag($0, $1, $2) }
            ScrollView { controls.padding(.horizontal, 16).padding(.bottom, 20) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 8)
        .background(Color.ground)
        .navigationTitle("Cỡ & vị trí").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Đặt lại") { settings.band.untune(face); part = nil }.disabled(!look.isTuned(face))
            }
        }
    }

    @ViewBuilder private var controls: some View {
        if let part {
            let tune = look.tune(part, on: face)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    chooser
                    Spacer()
                    Text("\(tune.size)%").foregroundStyle(.secondary).monospacedDigit()
                }
                Slider(value: Binding(get: { Double(tune.size) }, set: { settings.band.tune(part, on: face, to: .init(x: tune.x, y: tune.y, size: Int($0))) }), in: 60...160, step: 5) { Text("Cỡ") }
                    minimumValueLabel: { Image(systemName: "textformat.size.smaller").accessibilityHidden(true) }
                    maximumValueLabel: { Image(systemName: "textformat.size.larger").accessibilityHidden(true) }
                HStack(spacing: 10) {
                    nudge("arrow.left", "Sang trái", part, -4, 0)
                    nudge("arrow.right", "Sang phải", part, 4, 0)
                    nudge("arrow.up", "Lên", part, 0, -4)
                    nudge("arrow.down", "Xuống", part, 0, 4)
                    Spacer(minLength: 0)
                    Button("Về chỗ cũ") { settings.band.tune(part, on: face, to: BandLook.Tune()) }.disabled(tune == BandLook.Tune()).frame(minHeight: 44)
                }
            }
            .card()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Kéo từng phần trên hình để dời chỗ. Chạm vào một phần để đổi cỡ.")
                Text(only).foregroundStyle(.secondary)
                chooser
            }
            .font(.callout).card()
        }
    }
    private var only: String {
        switch face {
        case .text: return "Chỉnh ở đây chỉ đổi mặt chữ."
        case .map: return "Chỉnh ở đây chỉ đổi mặt bản đồ."
        case .hud: return "Chỉnh ở đây chỉ đổi mặt HUD."
        }
    }
    /// For small pieces, and for those who cannot see the picture.
    private var chooser: some View {
        let there = BandLayout(BandSample.words(look, on: face), look, on: face).parts
        return Menu {
            Picker("Phần", selection: $part) {
                ForEach(BandLayout.Part.allCases.filter { there[$0] != nil }, id: \.self) { Text($0.title).tag(BandLayout.Part?.some($0)) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(part?.title ?? "Chọn từ danh sách").multilineTextAlignment(.leading)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            }
            .font(.headline).frame(minHeight: 44)
        }
    }
    /// How far the chosen piece is from its usual place, in pixels of the Band.
    private var place: String {
        guard let part else { return "" }
        let tune = look.tune(part, on: face)
        return "\(part.title), ngang \(tune.x), dọc \(tune.y)"
    }
    private func nudge(_ symbol: String, _ label: String, _ part: BandLayout.Part, _ x: Int, _ y: Int) -> some View {
        Button {
            let tune = look.tune(part, on: face)
            keep(part, .init(x: tune.x + x, y: tune.y + y, size: tune.size))
        } label: {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 44, height: 44).background(Color(.tertiarySystemFill), in: Circle())
        }
        .buttonStyle(Pressable()).foregroundStyle(.primary).accessibilityLabel(label)
    }
    /// A new place. What was pushed over the edge does not count.
    private func keep(_ part: BandLayout.Part, _ tune: BandLook.Tune) {
        var look = settings.band, tune = tune
        look.tune(part, on: face, to: tune)
        if let real = BandLayout(BandSample.words(look, on: face), look, on: face).moved[part] {
            (tune.x, tune.y) = (Int(real.x.rounded()), Int(real.y.rounded()))
            look.tune(part, on: face, to: tune)
        }
        settings.band = look
    }

    private func drag(_ start: SIMD2<Double>, _ way: SIMD2<Double>, _ isOver: Bool) {
        if held == nil {
            guard let found = BandLayout(BandSample.words(look, on: face), look, on: face).part(at: start) else {
                if isOver { part = nil }
                return
            }
            held = (found, settings.band.tune(found, on: face))
            part = found
        }
        guard let held else { return }
        // A tap only chooses.
        if draft != nil || abs(way.x) + abs(way.y) > 8 {
            var tune = held.tune
            tune.x += Int(way.x.rounded())
            tune.y += Int(way.y.rounded())
            if isOver { keep(held.part, tune) } else {
                var look = settings.band
                look.tune(held.part, on: face, to: tune)
                draft = look
            }
        }
        guard isOver else { return }
        draft = nil
        self.held = nil
    }
}

extension BandLook {
    /// How many facts a face shows besides the turn itself and the speed.
    func facts(on face: Face) -> Int { face.items.filter { $0 != .speed && $0 != .limit && shows($0, on: face) }.count }
    func speedWords(on face: Face) -> String {
        switch (shows(.speed, on: face), shows(.limit, on: face)) {
        case (true, true): return "Kèm giới hạn"
        case (true, false): return "Đang hiện"
        case (false, true): return "Chỉ giới hạn"
        case (false, false): return "Ẩn"
        }
    }
    var buzzes: Bool { buzz || speeding || cameras || signs }
    var savingWords: String {
        switch (map && nearTurns, saving) {
        case (false, .none): return "Tắt"
        case (true, .none): return "Bản đồ gần chỗ rẽ"
        case (_, .dim): return "Giảm sáng"
        case (_, .rest): return "Tắt màn hình"
        }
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
        case .bans: return "Biển cấm rẽ, quay đầu"
        case .hazards: return "Đường sắt, gờ giảm tốc"
        }
    }
}
extension BandLook.HudStyle {
    var title: String { switch self { case .sign: return "Biển giới hạn"; case .speed: return "Tốc độ" } }
}
extension BandLayout.Part {
    var title: String {
        switch self {
        case .arrow: return "Mũi tên"
        case .distance: return "Khoảng cách"
        case .action: return "Cách rẽ"
        case .street: return "Tên đường"
        case .speed: return "Tốc độ"
        case .limit: return "Giới hạn tốc độ"
        case .camera: return "Camera"
        case .clock: return "Đồng hồ"
        case .trip: return "Quãng đường, giờ đến"
        case .bar: return "Thanh tiến độ"
        case .then: return "Chỗ rẽ sau đó"
        case .ahead: return "Biển báo phía trước"
        }
    }
}
extension BandLook.Wrist {
    var title: String { switch self { case .upright: return "Thường"; case .left: return "Tay trái"; case .right: return "Tay phải" } }
    var about: String { switch self { case .upright: return "Thường, như đồng hồ"; case .left: return "Nằm ngang, đeo tay trái"; case .right: return "Nằm ngang, đeo tay phải" } }
}
extension BandLook.Paper {
    var title: String { switch self { case .dark: return "Tối"; case .light: return "Sáng"; case .plain: return "Tối giản" } }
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
