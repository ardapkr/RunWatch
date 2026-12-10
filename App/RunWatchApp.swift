import RunCore
import SwiftUI

@main
struct RunWatchApp: App {
    @State private var app = AppModel.shared

    init() {
        if !AppModel.isTesting { AppModel.shared.launch() }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .preferredColorScheme(.dark)
                .tint(.green)
        }
    }
}
