import SwiftUI

@main
struct SidepanelApp: App {
    @StateObject private var viewer = ViewerModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ViewerScreen(viewer: viewer)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { viewer.enterForeground() }
                    if phase == .background { viewer.enterBackground() }
                }
        }
    }
}
