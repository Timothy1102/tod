import SwiftUI

@main
struct NotebookApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    #endif
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .modelContainer(model.store.container)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.becameActive()
            case .inactive, .background: model.willResignActive()
            @unknown default: break
            }
        }
        .commands { NotebookCommands(model: model) }
        #if os(macOS)
        .defaultSize(width: 1100, height: 700)
        #endif
    }
}
