import AppKit

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    /// Closing the main window does not quit: the app lives on in the menu bar and keeps syncing.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            MacIntegration.shared.updateActivationPolicy()
        }
    }
}
