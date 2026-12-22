import SwiftUI

@main
struct DuongDiApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    init() { MapProtocol.install() }

    var body: some Scene {
        WindowGroup {
            Dressed()
                .environmentObject(model)
                .environmentObject(model.band)
                .environmentObject(model.settings)
                .environmentObject(model.offline)
                .environmentObject(model.roads)
                // The rider may have copied roads by cable in the meantime.
                .onChange(of: phase) { if $0 == .active { Task { await model.roads.scan() } } }
                .tint(.green)
                .onOpenURL { url in
                    // duongdi://share?text=… comes from the share button; geo: links are read as they are.
                    let shared = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "text" }?.value
                    model.open(text: url.scheme == "duongdi" ? shared ?? "" : url.absoluteString)
                }
        }
    }
}

/// Light or dark, as chosen in the app or on the phone.
private struct Dressed: View {
    @EnvironmentObject var settings: Settings
    var body: some View {
        RootView().preferredColorScheme(settings.appearance == .system ? nil : settings.appearance == .dark ? .dark : .light)
    }
}
