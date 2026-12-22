import SwiftUI

@main
struct DuongDiApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.band)
                .environmentObject(model.settings)
                .tint(.green)
                .onOpenURL { url in
                    // duongdi://share?text=… comes from the share button; geo: links are read as they are.
                    let shared = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "text" }?.value
                    model.open(text: url.scheme == "duongdi" ? shared ?? "" : url.absoluteString)
                }
        }
    }
}
