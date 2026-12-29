import SwiftUI

/// How to bring a place over from Google Maps.
struct GoogleMapsGuide: View {
    @Environment(\.dismiss) private var dismiss
    /// What was looked for here: Google Maps starts with it.
    let words: String

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Google Maps có nhiều quán và số nhà mà GNavi chưa có. Tìm ở đó, chia sẻ sang đây, GNavi mở đúng nơi ấy để bạn bấm Chỉ đường.")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 16) {
                        step(1, Text("Mở địa điểm trong Google Maps."))
                        step(2, Text("Bấm Chia sẻ \(Image(systemName: "square.and.arrow.up"))."))
                        step(3, Text("Chọn GNavi trong hàng ứng dụng. Nếu chưa thấy, kéo hàng đó sang trái, bấm Thêm rồi chọn GNavi."))
                    }
                    .card()
                }
                .padding(16)
            }
            .background(Color.ground)
            .safeAreaInset(edge: .bottom) {
                Button { open() } label: { Label(query.isEmpty ? "Mở Google Maps" : "Tìm trên Google Maps", systemImage: "arrow.up.forward.app.fill") }
                    .buttonStyle(MainButton()).padding(16).background(.bar)
            }
            .navigationTitle("Tìm bằng Google Maps").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } } }
        }
    }
    private var query: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func step(_ number: Int, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(.headline).foregroundStyle(.blue).accessibilityLabel("Bước \(number)")
            text.fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
    /// The app if it is there, else its website, which has the same button for sharing.
    private func open() {
        var app = URLComponents(string: "comgooglemaps://")!, site = URLComponents(string: "https://www.google.com/maps")!
        if !query.isEmpty {
            app.queryItems = [URLQueryItem(name: "q", value: query)]
            site.path = "/maps/search/"
            site.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: query)]
        }
        guard let app = app.url, let site = site.url else { return }
        UIApplication.shared.open(app) { if !$0 { UIApplication.shared.open(site) } }
    }
}
