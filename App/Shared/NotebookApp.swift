import AppIntents
import SwiftUI

@main
struct NotebookApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    #endif
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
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
                .modifier(CapturesOpenWindow())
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
        .commands { NotebookCommands(model: model) }
        #if os(macOS)
        .defaultSize(width: 1100, height: 700)
        // With the Dock icon hidden, Notebook starts in the menu bar only (once a folder is chosen).
        .defaultLaunchBehavior(model.hasFolder && !MacIntegration.shared.showsDockIcon ? .suppressed : .automatic)
        #endif

        #if os(macOS)
        MenuBarExtra {
            MenuBarContent()
                .modifier(AppTint())
                .environment(model)
                .modelContainer(model.store.container)
        } label: {
            #if DEBUG
            Image(systemName: "checklist.unchecked")
            #else
            Image(systemName: "checklist")
            #endif
        }
        .menuBarExtraStyle(.window)

        Settings {
            MacSettingsView()
                .modifier(AppTint())
                .environment(model)
        }
        #endif
    }
}
