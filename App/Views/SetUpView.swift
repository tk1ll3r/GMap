import SwiftUI
import UniformTypeIdentifiers

/// From a Band that only knows Mi Fitness to one that shows the way. The user pairs and chooses a folder; the rest goes by itself.
struct SetUpView: View {
    enum Step: Int, CaseIterable, Identifiable { case pair, folder, close, check; var id: Int { rawValue } }

    @EnvironmentObject var model: AppModel
    @EnvironmentObject var band: BandManager
    @Environment(\.dismiss) private var dismiss
    @State var step: Step
    @State private var picking = false
    @State private var reading = false
    @State private var typing = false
    @State private var key = ""
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(Step.allCases) { Capsule().fill($0.rawValue <= step.rawValue ? Color.blue : Color(.tertiarySystemFill)).frame(height: 5) }
                CloseButton { dismiss() }
            }
            .accessibilityElement(children: .contain)
            .padding(.leading, 20).padding(.trailing, 8).padding(.top, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch step {
                    case .pair: page("Ghép vòng với Mi Fitness", "Mở Mi Fitness trên iPhone này, ghép vòng và đợi đồng bộ xong. Nếu vòng đã chạy với Mi Fitness thì đi tiếp.")
                    case .folder:
                        page("Chọn thư mục Mi Fitness", "Bấm nút dưới, vào Trên iPhone, chọn thư mục Mi Fitness rồi bấm Mở. GNavi chỉ đọc khoá ghép đôi trong đó, và khoá ở lại trên iPhone này.")
                        if let problem { Text(problem).foregroundStyle(.orange) }
                        byHand
                    case .close: page("Đóng hẳn Mi Fitness", "Vuốt lên từ mép dưới rồi giữ, xong vuốt thẻ Mi Fitness lên trên. Vòng chỉ nói chuyện với một app mỗi lúc.")
                    case .check: checks
                    }
                }
                .padding(20)
            }
            buttons.padding(.horizontal, 20).padding(.bottom, 12)
        }
        .background(Color.ground)
        .interactiveDismissDisabled(reading || band.installing != nil)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            guard case .success(let folder) = result else { return }
            reading = true
            problem = nil
            band.link(folder) { found in
                reading = false
                if found { go(.close) } else { problem = "Thư mục này không có khoá. Hãy chọn đúng thư mục Mi Fitness trong mục Trên iPhone." }
            }
        }
        .onAppear { if step == .check { advance() } }
        .onChange(of: band.isListed) { _ in advance() }
        .onChange(of: band.installing == nil) { _ in advance() }
    }

    private func go(_ next: Step) {
        withAnimation { step = next }
        guard next == .check else { return }
        band.hold(.screen)
        advance()
    }
    /// The next thing that needs nobody: install, then see whether the page answers.
    private func advance() {
        guard step == .check, band.state == .ready, band.isListed, band.installing == nil, band.installTrouble == nil else { return }
        if band.needsInstall { band.install() } else if band.check == .never { band.checkPage() }
    }

    private func page(_ title: String, _ words: String) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            StepPicture(step: step)
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(words).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var byHand: some View {
        if typing {
            VStack(alignment: .leading, spacing: 12) {
                Text("Khoá ghép đôi, 32 ký tự").font(.subheadline)
                SecureField("Dán khoá vào đây", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(12).background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                Button("Lưu khoá") {
                    if band.save(key: key) { key = ""; problem = nil; go(.close) } else { problem = "Khoá phải gồm đúng 32 ký tự 0-9 và a-f." }
                }
                .buttonStyle(QuietButton()).disabled(key.isEmpty)
            }
            .card()
        } else { Button("Tôi đã có sẵn khoá") { withAnimation { typing = true } }.frame(minHeight: 44) }
    }

    // MARK: What goes by itself

    private var checks: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(isDone ? "Vòng đã sẵn sàng" : "Đang nối vòng").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 18) {
                line("Đọc khoá ghép đôi", band.isSetUp ? .done : .bad("Chưa có khoá."))
                line("Nối với vòng", linked)
                line("Cài app GNavi lên vòng", installed)
                line("Mở app trên vòng", opened)
            }
            .card(padding: 20)
            if isDone { Text("Khi bạn bắt đầu đi, vòng tự mở GNavi và hiện đường.").foregroundStyle(.secondary) }
        }
    }
    private enum Mark: Equatable { case waiting, busy(String), done, bad(String) }
    private var linked: Mark {
        switch band.state {
        case .off: return .waiting
        case .searching: return .busy("Đang tìm vòng, để vòng gần iPhone")
        case .connecting: return .busy("Đang đăng nhập")
        case .ready: return .done
        case .failed(let trouble): return .bad(trouble.text)
        }
    }
    private var installed: Mark {
        if let p = band.installing { return .busy("Đã gửi \(Int(p * 100))%") }
        if let trouble = band.installTrouble { return .bad(trouble) }
        guard band.state == .ready, band.isListed else { return .waiting }
        return band.needsInstall ? .waiting : .done
    }
    private var opened: Mark {
        guard band.state == .ready, installed == .done else { return .waiting }
        switch band.check {
        case .never: return .waiting
        case .asking: return .busy("Lần đầu có thể mất nửa phút")
        case .works: return .done
        case .silent: return .bad("App chưa trả lời. Mở GNavi trong danh sách app của vòng, rồi thử lại.")
        }
    }
    private var isDone: Bool { linked == .done && opened == .done }
    private func line(_ title: String, _ mark: Mark) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Group {
                switch mark {
                case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary).accessibilityLabel("Chưa tới")
                case .busy: ProgressView()
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Xong")
                case .bad: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).accessibilityLabel("Dừng lại")
                }
            }
            .font(.title3).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(mark == .waiting ? .secondary : .primary)
                switch mark {
                case .busy(let words): Text(words).font(.subheadline).foregroundStyle(.secondary)
                case .bad(let words): Text(words).font(.subheadline).foregroundStyle(.orange)
                default: EmptyView()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        switch step {
        case .pair: Button("Vòng đã ghép xong") { go(.folder) }.buttonStyle(MainButton())
        case .folder:
            Button { picking = true } label: { HStack(spacing: 10) { if reading { ProgressView().tint(.white) }; Text(reading ? "Đang đọc…" : "Chọn thư mục") } }
                .buttonStyle(MainButton()).disabled(reading)
        case .close: Button("Đã đóng, nối vòng") { go(.check) }.buttonStyle(MainButton())
        case .check:
            if isDone {
                Button("Chạy thử 30 km/h") { dismiss(); model.trySample() }.buttonStyle(MainButton())
                Button("Xong") { dismiss() }.buttonStyle(QuietButton())
            } else if case .failed(let trouble) = band.state {
                if trouble == .radio(.bluetoothDenied) { Button("Mở Cài đặt") { PhoneSettings.open() }.buttonStyle(MainButton()) } else {
                    Button("Thử lại") { band.hold(.screen); band.retryNow() }.buttonStyle(MainButton())
                }
                if trouble == .keyRejected { Button("Chọn lại thư mục") { go(.folder) }.buttonStyle(QuietButton()) }
            } else if band.installTrouble != nil {
                Button("Cài lại") { band.install() }.buttonStyle(MainButton())
            } else if band.check == .silent {
                Button("Thử lại") { band.checkPage() }.buttonStyle(MainButton())
                Button("Để sau") { dismiss() }.buttonStyle(QuietButton())
            }
        }
    }
}

/// What a step looks like, drawn small.
private struct StepPicture: View {
    let step: SetUpView.Step

    var body: some View {
        Group {
            switch step {
            case .pair: pairing
            case .folder: folder
            default: closing
            }
        }
        .frame(maxWidth: .infinity).frame(height: 170)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityHidden(true)
    }

    private var pairing: some View {
        HStack(spacing: 30) {
            Image(systemName: "iphone").font(.system(size: 96, weight: .light))
            Image(systemName: "arrow.left.arrow.right").font(.system(size: 28, weight: .semibold)).foregroundStyle(.blue)
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.35)).frame(width: 34, height: 140)
                Capsule().fill(.black).frame(width: 46, height: 100)
                Capsule().strokeBorder(Color.secondary, lineWidth: 2).frame(width: 46, height: 100)
                Image(systemName: "checkmark").font(.system(size: 20, weight: .bold)).foregroundStyle(.green)
            }
        }
    }
    /// The way through the folder picker of iOS.
    private var folder: some View {
        HStack(spacing: 12) {
            place("iphone", "Trên iPhone")
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
            place("folder.fill", "Mi Fitness").overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.blue, lineWidth: 2))
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
            Text("Mở").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 9).background(Color.action, in: Capsule())
        }
    }
    private func place(_ symbol: String, _ name: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 32)).foregroundStyle(symbol == "folder.fill" ? Color.blue : .primary).frame(height: 40)
            Text(name).font(.system(size: 12, weight: .medium))
        }
        .frame(width: 88).padding(.vertical, 12)
    }
    /// The app switcher with the middle card on its way out.
    private var closing: some View {
        HStack(spacing: 12) {
            sheet.opacity(0.4)
            sheet.overlay { Text("Mi Fitness").font(.system(size: 11, weight: .semibold)).multilineTextAlignment(.center) }.offset(y: -20)
                .overlay(alignment: .bottom) { Image(systemName: "arrow.up").font(.system(size: 20, weight: .bold)).foregroundStyle(.blue).offset(y: 6) }
            sheet.opacity(0.4)
        }
    }
    private var sheet: some View {
        RoundedRectangle(cornerRadius: 12).fill(Color(.tertiarySystemFill)).frame(width: 66, height: 104)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1))
    }
}
