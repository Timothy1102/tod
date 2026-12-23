import AppKit
import TodCore
import Quartz
import SwiftUI

/// The menu bar icon and the popup under it.
///
/// Not a `MenuBarExtra`: its window can't be resized. This one is a panel that takes the keyboard without
/// activating the app, keeps the size it is given, and stays loaded, so it opens again as it was left.
///
/// - A click on the icon opens and closes it; so does Escape, and clicking anywhere else closes it.
/// - It stays open while something that belongs to it has the keyboard: a sheet, a popover, Quick Look.
@MainActor
final class MenuBarController: NSObject, NSWindowDelegate {
    let state = MenuBarState()
    private let model: AppModel
    private let statusItem: NSStatusItem
    private var panel: MenuBarPanel?
    private var keyObserver: (any NSObjectProtocol)?
    private var monitors: [Any] = []
    /// Where the icon is that was clicked: with several displays there is one on each.
    private var icon = NSRect.zero

    private static let sizeKey = "menuBar.size"
    private static let defaultSize = NSSize(width: 860, height: 600)
    static let minSize = NSSize(width: 380, height: 340)
    /// Space between the popup and the menu bar and the edges of the screen.
    private static let gap: CGFloat = 6

    init(model: AppModel) {
        self.model = model
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        guard let button = statusItem.button else { return }
        // The app icon in its own colours, not a template. Its artwork has a margin, so 22 points draws about 18.
        let image = NSApp.applicationIconImage.copy() as! NSImage
        image.size = NSSize(width: 22, height: 22)
        image.accessibilityDescription = String(localized: "Tod")
        button.image = image
        button.target = self
        button.action = #selector(iconClicked)
        // Opens on the press, like the system's own menu bar items.
        button.sendAction(on: [.leftMouseDown, .leftMouseUp, .rightMouseDown])
    }

    /// Builds the popup ahead of the first click, which would otherwise have to wait for it.
    func prepare() {
        guard panel == nil else { return }
        let panel = makePanel()
        self.panel = panel
        panel.setContentSize(savedSize)
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    var isVisible: Bool { panel?.isVisible == true }

    @objc private func iconClicked() {
        if NSApp.currentEvent?.type != .leftMouseUp { isVisible ? hide() : show() }
        // The button drops its highlight when the mouse goes up; it stays while the popup is open.
        Task { statusItem.button?.highlight(isVisible) }
    }

    // MARK: Showing and hiding

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        guard !panel.isVisible else { return }
        state.willShow()
        icon = findIcon()
        panel.setFrame(frame(for: savedSize), display: false)
        panel.makeKeyAndOrderFront(nil)
        statusItem.button?.highlight(true)
        startMonitors()
        model.keepSyncing()
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        stopMonitors()
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
        // The app is usually in the background here: write the last edits now rather than after the idle delay.
        // Text fields save 0.4 s after the last key.
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            await model.writePendingChanges()
        }
    }

    private func makePanel() -> MenuBarPanel {
        let panel = MenuBarPanel(size: Self.defaultSize)
        panel.contentMinSize = Self.minSize
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.escape() }
        let root = MenuBarContent(state: state, openMainWindow: { [weak self] in self?.openMainWindow() }, openSettings: { [weak self] in self?.openSettings() })
            .modifier(AppTint())
            .environment(model)
            .modelContainer(model.store.container)
            .modifier(CapturesWindowActions())
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.safeAreaRegions = []
        // Inside a plain view: as the content view itself it would give the window the height of its content.
        let container = NSView(frame: NSRect(origin: .zero, size: Self.defaultSize))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
        return panel
    }

    // MARK: Size and place

    private var savedSize: NSSize {
        guard let text = UserDefaults.standard.string(forKey: Self.sizeKey) else { return Self.defaultSize }
        let size = NSSizeFromString(text)
        return size.width > 0 && size.height > 0 ? size : Self.defaultSize
    }

    private func findIcon() -> NSRect {
        guard let button = statusItem.button, let window = button.window else { return .zero }
        let own = window.convertToScreen(button.convert(button.bounds, to: nil))
        let mouse = NSEvent.mouseLocation
        // AppKit only tells where the icon on the main display is; on another one it is where the mouse is.
        guard [.leftMouseDown, .rightMouseDown].contains(NSApp.currentEvent?.type), !own.contains(mouse),
              let screen = Self.screen(at: mouse), mouse.y >= screen.visibleFrame.maxY else { return own }
        return NSRect(x: mouse.x - own.width / 2, y: screen.visibleFrame.maxY, width: own.width, height: screen.frame.maxY - screen.visibleFrame.maxY)
    }

    private static func screen(at point: NSPoint) -> NSScreen? {
        // The topmost row of pixels counts as part of the screen.
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    }

    /// Centred under the icon, moved and shrunk as needed to stay on the icon's screen.
    private func frame(for size: NSSize) -> NSRect {
        guard let screen = Self.screen(at: NSPoint(x: icon.midX, y: icon.minY)) ?? NSScreen.main else {
            return NSRect(origin: .zero, size: size)
        }
        let area = screen.visibleFrame.insetBy(dx: Self.gap, dy: Self.gap)
        // A menu bar that hides itself still covers the top of the visible area while it shows.
        let top = min(area.maxY, icon.minY - Self.gap)
        let width = min(max(size.width, Self.minSize.width), area.width)
        let height = min(max(size.height, Self.minSize.height), top - area.minY)
        let x = min(max(icon.midX - width / 2, area.minX), area.maxX - width)
        return NSRect(x: x.rounded(), y: (top - height).rounded(), width: width.rounded(), height: height.rounded())
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let panel else { return }
        UserDefaults.standard.set(NSStringFromSize(panel.frame.size), forKey: Self.sizeKey)
        // Resized by its top edge, it goes back under the menu bar.
        var frame = panel.frame
        frame.origin.y = self.frame(for: frame.size).maxY - frame.height
        if frame != panel.frame { panel.setFrame(frame, display: true, animate: true) }
    }

    // MARK: Closing when the user goes elsewhere

    private func startMonitors() {
        guard monitors.isEmpty else { return }
        // The popup or something it opened lost the keyboard: what has it now is known a moment later.
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(50))
                self?.hideUnlessInUse()
            }
        }
        // Clicks on other menu bar items leave the keyboard where it is.
        if let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated {
                let mouse = NSEvent.mouseLocation
                guard let self, let screen = Self.screen(at: mouse) else { return }
                if mouse.y >= screen.visibleFrame.maxY, !self.icon.contains(mouse) { self.hide() }
            }
        }) { monitors.append(clicks) }
        // Read before the text fields see them.
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
        }) { monitors.append(keys) }
    }

    private func stopMonitors() {
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        keyObserver = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private func hideUnlessInUse() {
        guard isVisible, !isInUse else { return }
        // Pressing the icon: its action closes the popup. Closing it here would make that open it again.
        if NSEvent.pressedMouseButtons != 0, icon.contains(NSEvent.mouseLocation) { return }
        hide()
    }

    /// The popup, or a window that belongs to it, has the keyboard.
    private var isInUse: Bool {
        if panel?.attachedSheet != nil || NSApp.modalWindow != nil { return true }
        var window = NSApp.windows.first(where: \.isKeyWindow)
        while let current = window {
            if current === panel || current is QLPreviewPanel { return true }
            window = current.sheetParent ?? current.parent
        }
        return false
    }

    // MARK: Keys

    /// The popup's own shortcuts, the same as the main window's where it has them.
    private func handle(_ event: NSEvent) -> Bool {
        guard let panel, event.window === panel else { return false }
        let text = panel.firstResponder as? NSTextView
        // Composing text in an input method (Telex, Japanese, …).
        if text?.hasMarkedText() == true { return false }
        // The text of a note has a Find bar, and uses Escape to close suggestions.
        let isInNote = text?.usesFindBar == true
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])

        if event.keyCode == 53, mods.isEmpty { // Escape
            if isInNote || text?.delegate is NSSearchField || state.shell.isComposing { return false }
            escape()
            return true
        }
        switch (mods, event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "1"): state.show(.todos)
        case (.command, "2"): state.show(.notes)
        case ([.command, .control], "1"): state.show(.list)
        case ([.command, .control], "2"): state.show(.board)
        case (.command, "n"): state.newNote(model)
        case ([.command, .shift], "n"): state.newTodo()
        case (.command, "f") where !isInNote, ([.command, .option], "f"): state.focusSearch += 1
        case (.command, "\r"):
            let ids = state.shell.targetTodos
            guard !ids.isEmpty else { return false }
            model.toggleDone(ids, undoManager: panel.undoManager)
        case (.command, "o"): openMainWindow()
        case (.command, ","): openSettings()
        case (.command, "w"): hide()
        default: return false
        }
        return true
    }

    private func escape() {
        if !state.goBack() { hide() }
    }

    /// Continues in the main window, with what the popup shows.
    func openMainWindow() {
        hide()
        MacIntegration.shared.showMainWindow(opening: state.shell.detail)
    }

    func openSettings() {
        hide()
        MacIntegration.shared.showSettings()
    }
}

/// A resizable panel without a title bar that takes the keyboard while the app you were in stays in front.
final class MenuBarPanel: NSPanel {
    var onEscape: (() -> Void)?

    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.titled, .resizable, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(button)?.isHidden = true }
        title = String(localized: "Tod")
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // It hangs from its icon.
        isMovable = false
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Escape in a note, once nothing in the note wants it.
    override func cancelOperation(_ sender: Any?) { onEscape?() }

    /// The menu commands that work on whatever has the keyboard. The others act on the main window, which may be
    /// hidden: ⌘T here would change the date of a todo selected there.
    private static let sharedCommands: Set<String> = ["x", "c", "v", "a", "z", "Z", "f", "g", "G", "h", "q", "+", "=", "-"]

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.modifierFlags.contains(.command) else { return false }
        return !Self.sharedCommands.contains(event.charactersIgnoringModifiers ?? "")
    }
}
