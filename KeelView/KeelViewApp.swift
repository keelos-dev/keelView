import SwiftUI

@main
struct KeelViewApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            BrowseLayer()
                .environment(app)
                .background(WindowTouchSpy { app.touched() })
                .onChange(of: phase, initial: true) { _, new in
                    app.setActive(new == .active)
                }
        }
    }
}
