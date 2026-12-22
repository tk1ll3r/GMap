import NavCore
import SwiftUI

/// How the map looks.
struct MapOptionsView: View {
    @EnvironmentObject var settings: Settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 12)], spacing: 14) {
                        choice(nil)
                        ForEach(MapStyle.allCases, id: \.self) { choice($0) }
                    }
                    .padding(.vertical, 6)
                } footer: { Text("Tự động: bản đồ sáng hay tối theo giao diện chọn bên dưới.") }
                Section("Giao diện") {
                    Picker("Giao diện", selection: $settings.appearance) {
                        Text("Theo iPhone").tag(Settings.Appearance.system)
                        Text("Sáng").tag(Settings.Appearance.light)
                        Text("Tối").tag(Settings.Appearance.dark)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Toggle("Nhà 3D", isOn: $settings.buildings)
                    Toggle("Bóng địa hình", isOn: $settings.terrain)
                } footer: { Text("Bóng địa hình cho thấy đồi núi khi bản đồ thu xa. Mục này tải thêm dữ liệu.") }
            }
            .navigationTitle("Kiểu bản đồ").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Xong") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func choice(_ style: MapStyle?) -> some View {
        let on = settings.mapStyle == style
        return Button { settings.mapStyle = style } label: {
            VStack(spacing: 6) {
                ZStack {
                    picture(style ?? .liberty)
                    // Day on one side, night on the other.
                    if style == nil { GeometryReader { box in picture(.dark).mask(alignment: .trailing) { Color.black.frame(width: box.size.width / 2) } } }
                }
                .aspectRatio(1.4, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: on ? 3 : 1))
                Text(style?.title ?? "Tự động").font(.footnote.weight(on ? .semibold : .regular))
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    private func picture(_ style: MapStyle) -> some View {
        Image(uiImage: UIImage(named: "style-\(style.rawValue).jpg") ?? UIImage()).resizable()
    }
}

extension MapStyle {
    var title: String {
        switch self {
        case .liberty: return "Đầy đủ"
        case .bright: return "Rõ đường"
        case .positron: return "Sáng dịu"
        case .dark: return "Tối"
        case .fiord: return "Xanh đêm"
        }
    }
}
