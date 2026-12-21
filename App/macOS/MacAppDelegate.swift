import AppKit

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    /// Closing the main window does not quit: the app keeps syncing (and, from Phase 5, lives in the menu bar).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
