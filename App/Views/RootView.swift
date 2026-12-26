import SwiftUI

struct RootView: View {
    private enum Tab: Hashable { case watch, map, settings }
    @EnvironmentObject var model: AppModel
    @State private var tab = Tab.map

    var body: some View {
        TabView(selection: $tab) {
            WatchView()
                .tabItem { Label("Đồng hồ", systemImage: "applewatch") }.tag(Tab.watch)
            NavigateView { tab = .watch }
                // Nothing but the road while riding.
                .toolbar(model.isRiding ? .hidden : .visible, for: .tabBar)
                .tabItem { Label("Dẫn đường", systemImage: "location.north.fill") }.tag(Tab.map)
            SettingsView()
                .tabItem { Label("Cài đặt", systemImage: "gearshape.fill") }.tag(Tab.settings)
        }
        // The picture of the Band is ready before its page is opened.
        .task { _ = await BandSample.draw(model.settings.band, priority: .utility) }
        // A trial starts from the page of the Band, a shared link from another app.
        .onChange(of: model.stage) { if $0 != .browse { tab = .map } }
        .onChange(of: model.searchFor) { if $0 != nil { tab = .map } }
        .onChange(of: model.shakeNavigationRequest) { _ in tab = .map }
        .alert("GNavi", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.message ?? "") }
        .alert("Đi tiếp chuyến trước?", isPresented: Binding(get: { model.resumable != nil }, set: { if !$0 { model.resumable = nil } })) {
            Button("Đi tiếp") { model.resume() }
            Button("Thôi", role: .cancel) { model.forgetResume() }
        } message: { Text("Chuyến tới \(model.resumable?.destination.name ?? "") bị ngắt giữa chừng.") }
    }
}
