import AppKit
import KeyboardShortcuts
import ServiceManagement
import SwiftUI

extension KeyboardShortcuts.Name {
    /// The global hotkey for the quick-capture panel. The Dev build gets its own default so the
    /// two apps can run side by side without fighting over one shortcut.
    #if DEBUG
    static let quickCapture = Self("quickCapture", initial: .init(.n, modifiers: [.control, .option, .shift]))
    #else
    static let quickCapture = Self("quickCapture", initial: .init(.n, modifiers: [.control, .option]))
    #endif
}

/// Mac-only app behaviour around the main window: the global hotkey and quick-capture panel,
/// the Dock icon, launch at login, and opening the main window from the menu bar.
@MainActor
final class MacIntegration {
    static let shared = MacIntegration()

    /// UserDefaults key: keep the Dock icon while no window is open.
    static let showsDockIconKey = "showsDockIcon"
    /// The `WindowGroup` id of the main window.
    static let mainWindowID = "main"

    private(set) lazy var capture: QuickCaptureController? = model.map { QuickCaptureController(model: $0) }
    /// Captured from a SwiftUI scene, so AppKit code (the panel) can open the main window
    /// even when none is open.
    var openWindow: OpenWindowAction?
    private(set) var model: AppModel?

    private init() {}

    var showsDockIcon: Bool {
        get { UserDefaults.standard.object(forKey: Self.showsDockIconKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.showsDockIconKey)
            updateActivationPolicy()
        }
    }

    /// Called once, from the app's init.
    func start(model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        // Living in the menu bar with no window open must not let the system quit the app.
        ProcessInfo.processInfo.disableAutomaticTermination("Lives in the menu bar and keeps the folder in sync")
        // The main window may never open (Dock icon hidden), so start syncing without it.
        model.becameActive()

        // Built once the launch is over, so that the main window comes first and the panel is ready for the hotkey.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            _ = self.capture
            KeyboardShortcuts.onKeyDown(for: .quickCapture) { [weak self] in self?.capture?.toggle() }
        }

        // SwiftUI brings a menu's enabled items up to date only when the menu opens, so a shortcut whose
        // item started out disabled (no window yet, no todo selected) would do nothing until then.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.contains(.command) {
                MainActor.assumeIsolated {
                    for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] { menu.delegate?.menuNeedsUpdate?(menu) }
                }
            }
            return event
        }

        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                // A closing window is still listed until the notification returns.
                Task { @MainActor in MacIntegration.shared.updateActivationPolicy() }
            }
        }
    }

    // MARK: Main window

    static func isMainWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.hasPrefix(mainWindowID) == true
    }

    /// Brings the main window to the front, opening one if none is open, and optionally shows a record in it.
    func showMainWindow(opening item: DetailItem? = nil) {
        if let item { model?.pendingOpen = item }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NSApp.activate()
        let windows = NSApp.windows.filter(Self.isMainWindow)
        if let window = windows.first(where: \.isVisible) ?? windows.first(where: \.isMiniaturized) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow?(id: Self.mainWindowID)
        }
    }

    // MARK: Dock icon

    /// With "Show in Dock" off, the Dock icon appears only while a main window is open.
    func updateActivationPolicy() {
        let hasWindow = NSApp.windows.contains { Self.isMainWindow($0) && $0.isVisible && !$0.isMiniaturized }
        let policy: NSApplication.ActivationPolicy = showsDockIcon || hasWindow ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
    }

    // MARK: Launch at login

    var launchesAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    var launchAtLoginNeedsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    func setLaunchesAtLogin(_ on: Bool) throws {
        if on {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Hands the scene's `openWindow` action to `MacIntegration`.
struct CapturesOpenWindow: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear { MacIntegration.shared.openWindow = openWindow }
    }
}

extension NSApplication {
    /// The keys belong to a text field or a note. A list or board around the field hears them first,
    /// so its own shortcuts have to stand back.
    var isTyping: Bool { (currentEvent?.window ?? keyWindow)?.firstResponder is NSText }
}
