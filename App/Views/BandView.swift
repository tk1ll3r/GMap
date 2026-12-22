import SwiftUI
import UniformTypeIdentifiers

struct BandView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var band: BandManager
    @EnvironmentObject var settings: Settings
    @State private var key = ""
    @State private var picking = false
    @State private var reading = false
    @State private var problem: String?
    @State private var confirmForget = false

    var body: some View {
        Form {
            if band.isSetUp { status } else { steps }
            if band.state == .ready, band.packageURL != nil { app }
            Section {
                Button { model.trySample() } label: { Label("Chạy thử 30 km/h", systemImage: "play.circle") }.disabled(model.isRiding)
            } footer: { Text("Không cần di chuyển: vòng nhận chỉ dẫn và bản đồ của một tuyến mẫu ở Quận 3 như khi đi thật.") }
            Section { NavigationLink { BandLookView() } label: { Label("Mặt vòng và rung", systemImage: "slider.horizontal.3") } }
            fallback
            if band.isSetUp {
                Section {
                    Button("Chọn lại thư mục Mi Fitness") { picking = true }.disabled(reading)
                    Button("Quên vòng này", role: .destructive) { confirmForget = true }
                } footer: { Text("Ghép lại vòng trong Mi Fitness sẽ sinh khoá mới. Khi đó hãy chọn lại thư mục.") }
            }
        }
        .navigationTitle("Vòng tay").navigationBarTitleDisplayMode(.inline)
        .onAppear { band.hold(.screen) }
        .onDisappear { band.release(.screen) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            guard case .success(let folder) = result else { return }
            reading = true
            problem = nil
            band.link(folder) { found in
                reading = false
                if !found { problem = "Thư mục này không có khoá. Hãy chọn đúng thư mục Mi Fitness trong mục Trên iPhone." }
            }
        }
        .confirmationDialog("Quên vòng này?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Quên vòng", role: .destructive) { band.forget() }
        } message: { Text("Muốn dùng lại thì phải chọn thư mục Mi Fitness lần nữa.") }
        .alert("Vòng tay", isPresented: Binding(get: { band.notice != nil }, set: { if !$0 { band.notice = nil } })) {
            Button("OK") {}
        } message: { Text(band.notice ?? "") }
    }

    private var steps: some View {
        Group {
            Section {
                step(1, "Ghép vòng với Mi Fitness trên iPhone này, đợi đồng bộ xong.")
                step(2, "Bấm nút dưới, chọn Trên iPhone, rồi chọn thư mục Mi Fitness.")
                step(3, "Vuốt đóng hẳn Mi Fitness để vòng nối với GNavi.")
                Button { picking = true } label: {
                    HStack { Text("Chọn thư mục Mi Fitness"); if reading { Spacer(); ProgressView() } }
                }.disabled(reading)
                if let problem { Text(problem).foregroundStyle(.red) }
            } header: { Text("Nối Xiaomi Smart Band") } footer: {
                Text("GNavi chỉ đọc khoá ghép đôi trong thư mục đó. Khoá ở lại trên iPhone này.")
            }
            Section {
                SecureField("Dán khoá 32 ký tự", text: $key)
                if !key.isEmpty {
                    Button("Lưu khoá") {
                        if band.save(key: key) { key = ""; problem = nil } else { problem = "Khoá phải gồm đúng 32 ký tự 0-9 và a-f." }
                    }
                }
            } header: { Text("Đã có sẵn khoá") }
        }
    }
    private func step(_ number: Int, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label { Text(text) } icon: { Image(systemName: "\(number).circle.fill").foregroundStyle(.green) }
            StepPicture(number: number)
        }
    }

    private var status: some View {
        Section {
            HStack {
                Text(line)
                Spacer()
                if band.state == .searching || band.state == .connecting { ProgressView() }
            }
            if case .failed = band.state { Button("Thử lại") { band.retryNow() } }
            if let model = band.model { LabeledContent("Kiểu máy", value: model) }
            if let battery = band.battery { LabeledContent("Pin", value: "\(battery)%") }
            if band.state == .ready { Button("Gửi thử một chỉ dẫn") { band.test() } }
            if let problem { Text(problem).foregroundStyle(.red) }
        } footer: { Text("GNavi chỉ giữ kết nối khi đang mở trang này hoặc đang dẫn đường. Lúc khác vòng thuộc về Mi Fitness.") }
    }
    private var line: String {
        switch band.state {
        case .off: return "Chưa kết nối"
        case .searching: return "Đang tìm vòng…"
        case .connecting: return "Đang kết nối…"
        case .ready: return "Đã kết nối"
        case .failed(let trouble): return trouble.text
        }
    }

    private var app: some View {
        Section {
            if let p = band.installing {
                ProgressView(value: p) { Text("Đang cài lên vòng… \(Int(p * 100))%") }
            } else if band.needsInstall {
                Button(band.installedVersion == nil ? "Cài app GNavi lên vòng" : "Cập nhật app trên vòng") { band.install() }
            } else { Label("Đã cài trên vòng", systemImage: "checkmark.circle.fill") }
        } header: { Text("Màn hình dẫn đường") } footer: {
            Text("Khi bắt đầu đi, vòng tự mở app này và hiện chỗ rẽ, tốc độ, giờ đến. Khi chưa cài, vòng nhận từng lần báo rẽ như thông báo.")
        }
    }

    private var fallback: some View {
        Section {
            Toggle("Báo rẽ bằng thông báo iPhone", isOn: Binding(get: { settings.phoneNotices }, set: { on in
                guard on else { settings.phoneNotices = false; return }
                Task { if await PhoneNotices.allow() { settings.phoneNotices = true } else { problem = "Hãy cho phép thông báo trong Cài đặt." } }
            }))
        } header: { Text("Khi không nối trực tiếp được") } footer: { Text("Cần bật GNavi trong mục thông báo của Mi Fitness.") }
    }
}

/// What each step looks like, drawn small.
private struct StepPicture: View {
    let number: Int

    var body: some View {
        Group {
            switch number {
            case 1: pairing
            case 2: folder
            default: closing
            }
        }
        .frame(maxWidth: .infinity).frame(height: 92)
        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
    }

    private var pairing: some View {
        HStack(spacing: 20) {
            Image(systemName: "iphone").font(.system(size: 56, weight: .light))
            Image(systemName: "arrow.left.arrow.right").font(.title3).foregroundStyle(.green)
            ZStack {
                RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.35)).frame(width: 20, height: 82)
                Capsule().fill(.black).frame(width: 27, height: 58)
                Capsule().strokeBorder(Color.secondary, lineWidth: 1.5).frame(width: 27, height: 58)
                Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.green)
            }
        }
    }
    /// The way through the folder picker of iOS.
    private var folder: some View {
        HStack(spacing: 10) {
            place("iphone", "Trên iPhone")
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            place("folder.fill", "Mi Fitness").overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.green, lineWidth: 2))
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            Text("Mở").font(.footnote.bold()).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 7).background(.green, in: Capsule())
        }
    }
    private func place(_ symbol: String, _ name: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.title2).foregroundStyle(symbol == "folder.fill" ? Color.blue : .primary).frame(height: 28)
            Text(name).font(.caption2)
        }
        .frame(width: 74).padding(.vertical, 8)
    }
    /// The app switcher with the middle card on its way out.
    private var closing: some View {
        HStack(spacing: 8) {
            card.opacity(0.4)
            card.overlay { Text("Mi Fitness").font(.system(size: 9, weight: .semibold)).multilineTextAlignment(.center) }
                .offset(y: -12)
                .overlay(alignment: .bottom) { Image(systemName: "arrow.up").font(.caption.bold()).foregroundStyle(.green).offset(y: 6) }
            card.opacity(0.4)
        }
        .clipped()
    }
    private var card: some View {
        RoundedRectangle(cornerRadius: 7).fill(Color(.systemBackground)).frame(width: 46, height: 66)
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1))
    }
}
