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
                .onOpenURL { model.open(text: $0.absoluteString) }
        }
    }
}
