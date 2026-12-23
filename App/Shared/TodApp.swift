import AppIntents
import SwiftUI
import TodData

@main
struct TodApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    #endif
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if os(macOS)
        // Before the model, which reads the settings and opens the index.
        if let id = Bundle.main.bundleIdentifier {
            try? FormerAppData.takeOver(support: .applicationSupportDirectory, bundleID: id)
        }
        #endif
        let model = AppModel()
        _model = State(initialValue: model)
        // App Intents (Shortcuts, Siri, widgets' configuration) reach the index through the model.
        AppDependencyManager.shared.add(dependency: model)
        #if os(macOS)
        // Hotkey, quick-capture panel, Dock icon: set up before any window exists.
        MacIntegration.shared.start(model: model)
        #endif
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            RootView()
                .modifier(AppTint())
                .environment(model)
                .modelContainer(model.store.container)
                #if os(macOS)
                .modifier(CapturesWindowActions())
                #endif
        }
        #if os(macOS)
        // Links and Spotlight results go to the app delegate, which shows them in an existing window,
        // instead of SwiftUI opening a new window for each.
        .handlesExternalEvents(matching: [])
        #endif
        #if os(iOS)
        // iOS wakes the app now and then to sync and refresh the widgets (PLAN.md 7.1).
        .backgroundTask(.appRefresh(AppConfig.refreshTaskID)) {
            await model.backgroundRefresh()
        }
        #endif
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.becameActive()
            case .inactive, .background: model.willResignActive()
            @unknown default: break
            }
        }
        .commands { TodCommands(model: model) }
        #if os(macOS)
        .defaultSize(width: 1100, height: 700)
        // With the Dock icon hidden, Tod starts in the menu bar only (once a folder is chosen).
        .defaultLaunchBehavior(model.hasFolder && !MacIntegration.shared.showsDockIcon ? .suppressed : .automatic)
        #endif

        #if os(macOS)
        // The menu bar icon and its popup are not a scene: see MenuBarController.
        Window("Keyboard Shortcuts and Quick Add", id: HelpWindow.id) {
            HelpWindow().modifier(AppTint()).environment(model)
        }
        .windowResizability(.contentSize)
        // Only when asked for, not again at the next launch.
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Settings {
            MacSettingsView()
                .modifier(AppTint())
                .environment(model)
        }
        #endif
    }
}
