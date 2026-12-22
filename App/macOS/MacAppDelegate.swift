import AppKit
import CoreSpotlight

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    /// Closing the main window does not quit: the app lives on in the menu bar and keeps syncing.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            MacIntegration.shared.updateActivationPolicy()
            MacIntegration.shared.showMenuBarIcon()
            MacIntegration.shared.model?.appearance.applyScheme()
        }
    }

    /// `notebook://` links.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls { MacIntegration.shared.model?.open(url: url) }
        }
    }

    /// A Notebook result chosen in Spotlight.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType else { return false }
        MainActor.assumeIsolated { MacIntegration.shared.model?.open(userActivity: userActivity) }
        return true
    }
}
