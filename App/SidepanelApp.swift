import SwiftUI

@main
struct SidepanelApp: App {
    @StateObject private var viewer = ViewerModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ViewerScreen(viewer: viewer)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        viewer.disconnect()
                    }
                }
        }
    }
}
