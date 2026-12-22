import AppKit
import NotebookCore
import NotebookData
import Observation
import SwiftUI

/// What the quick-capture panel files.
enum CaptureKind: Hashable {
    case todo, note

    mutating func toggle() { self = self == .todo ? .note : .todo }
}

/// The panel's state, shared between the AppKit controller (keys, showing and hiding) and the SwiftUI view.
@MainActor
@Observable
final class QuickCaptureState {
    var kind: CaptureKind = .todo
    var text = ""
    /// The todo's description.
    var notes = ""
    /// Which field has the cursor, for the keys read by the controller.
    var inDescription = false
    /// Bumped to move the cursor to the description.
    var focusDescription = 0
    /// Quick-add words the user un-chipped (kept in the title).
    var ignoring: Set<String> = []
    /// Bumped every time the panel is shown, so the field takes focus.
    var shown = 0
}

/// The floating Spotlight-style panel behind the global hotkey: type, Return, gone.
///
/// - Return files the todo (or note) and hides the panel; ⌘Return also opens it in the main window.
/// - Tab switches between todo and note.
/// - ⇧Return goes to the todo's description, and starts a new line in it.
/// - Escape clears the text, then hides. Clicking elsewhere hides it and keeps the text.
///
/// The panel is built once and reused, so the hotkey shows it without delay.
@MainActor
final class QuickCaptureController {
    let state = QuickCaptureState()
    private let model: AppModel
    private let panel: QuickCapturePanel
    private var keyMonitor: Any?
    private var hiddenAt: Date?
    /// Text left in the panel is kept this long after it is dismissed.
    private static let keepText: TimeInterval = 120

    init(model: AppModel) {
        self.model = model
        panel = QuickCapturePanel()
        let root = QuickCaptureView(state: state, submit: { [weak self] open in self?.submit(openAfter: open) })
            .modelContainer(model.store.container)
            .modifier(AppTint())
            .environment(model)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        panel.onResignKey = { [weak self] in self?.hide() }
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        guard !panel.isVisible else { return }
        position()
        // Opening it again soon after it was dismissed keeps what was typed; otherwise start fresh.
        if let hiddenAt, Date.now.timeIntervalSince(hiddenAt) > Self.keepText {
            state.text = ""
            state.notes = ""
            state.ignoring = []
            state.kind = .todo
        }
        state.shown += 1
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
    }

    func hide() {
        guard panel.isVisible else { return }
        removeKeyMonitor()
        panel.orderOut(nil)
        hiddenAt = .now
    }

    /// Centred horizontally on the screen with the mouse, in the upper third like Spotlight.
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let x = frame.midX - size.width / 2
        let top = frame.maxY - frame.height * 0.22
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: (top - size.height).rounded()))
    }

    // MARK: Keys

    /// Return, ⌘Return, Tab and Escape, read before the text field sees them. Keys that are composing
    /// text in an input method (Telex, Japanese, …) are left alone.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Local monitors run on the main thread.
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        switch event.keyCode {
        case 36, 76: // Return, Enter
            if state.kind == .todo, !mods.isDisjoint(with: [.shift, .option]), !mods.contains(.command) {
                if state.inDescription {
                    (panel.firstResponder as? NSTextView)?.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    state.focusDescription += 1
                }
                return true
            }
            submit(openAfter: mods.contains(.command))
            return true
        case 48 where mods.subtracting(.shift).isEmpty: // Tab, Shift-Tab
            withAnimation(.snappy(duration: 0.15)) { state.kind.toggle() }
            return true
        case 53: // Escape
            if state.text.isEmpty && state.notes.isEmpty {
                hide()
            } else {
                state.text = ""
                state.notes = ""
                state.ignoring = []
            }
            return true
        default:
            return false
        }
    }

    // MARK: Filing

    private func submit(openAfter: Bool) {
        let text = state.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if openAfter { hide(); MacIntegration.shared.showMainWindow() }
            return
        }
        let item: DetailItem
        switch state.kind {
        case .todo:
            let parse = model.quickAddParser(ignoring: state.ignoring).parse(text)
            guard let id = model.createTodo(title: text, in: nil, parse: parse, notes: state.notes) else { return }
            item = .todo(id)
        case .note:
            guard let id = model.createNote(in: nil, title: text) else { return }
            item = .note(id)
        }
        state.text = ""
        state.notes = ""
        state.ignoring = []
        hide()
        // The app is usually in the background here: write the file now rather than after the idle delay.
        Task { await model.syncNow(automatic: true) }
        if openAfter { MacIntegration.shared.showMainWindow(opening: item) }
    }
}

/// A borderless panel that takes keyboard focus without activating the app, so the app you were in
/// stays frontmost and gets focus back when the panel goes away.
final class QuickCapturePanel: NSPanel {
    var onResignKey: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: QuickCaptureView.width + 2 * QuickCaptureView.margin, height: 300),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .modalPanel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        // The SwiftUI content draws its own shadow around the visible card; the rest of the panel is transparent.
        hasShadow = false
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
}

/// The capture card: kind toggle, a large text field, quick-add chips for todos, and key hints.
struct QuickCaptureView: View {
    static let width: CGFloat = 640
    /// Room around the card for its shadow.
    static let margin: CGFloat = 24

    @Bindable var state: QuickCaptureState
    let submit: (_ openAfter: Bool) -> Void
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Field?

    private enum Field { case title, notes }

    var body: some View {
        let parse = model.quickAddParser(ignoring: state.ignoring).parse(state.text)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Button {
                        withAnimation(.snappy(duration: 0.15)) { state.kind.toggle() }
                        focused = .title
                    } label: {
                        Image(systemName: state.kind == .todo ? "checkmark.circle" : "note.text")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.tint)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 28)
                    }
                    .buttonStyle(.plain)
                    .help(state.kind == .todo ? "New todo (Tab for a note)" : "New note (Tab for a todo)")
                    .accessibilityLabel(state.kind == .todo ? Text("New todo. Switch to note") : Text("New note. Switch to todo"))

                    TextField(state.kind == .todo ? "New todo" : "New note", text: $state.text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 22))
                        .focused($focused, equals: .title)
                        .onSubmit { submit(false) }
                }
                if state.kind == .todo {
                    TextField("Description", text: $state.notes, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...4)
                        .font(.system(size: 14))
                        .focused($focused, equals: .notes)
                        .padding(.leading, 40)
                }
                if state.kind == .todo && !parse.tokens.isEmpty {
                    QuickAddChips(result: parse) { state.ignoring.formUnion($0.map { $0.lowercased() }) }
                        .padding(.leading, 40)
                        .transition(.opacity)
                }
                HStack(spacing: 14) {
                    hint("⇥", state.kind == .todo ? "Note" : "Todo")
                    hint("↩", "Add")
                    if state.kind == .todo { hint("⇧↩", "Description") }
                    hint("⌘↩", "Add and Open")
                    Spacer()
                    if state.kind == .todo {
                        Text("tomorrow 5pm · every mon · due fri · !high · #tag · @project")
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .font(.caption)
                .padding(.leading, 40)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(width: Self.width)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
            .animation(.snappy(duration: 0.15), value: parse.tokens.isEmpty)
            Spacer(minLength: 0)
        }
        .padding(Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: state.shown, initial: true) { focused = .title }
        .onChange(of: state.focusDescription) { focused = .notes }
        .onChange(of: focused) { state.inDescription = focused == .notes }
        .onChange(of: state.kind) { if state.kind == .note { focused = .title } }
        .onChange(of: state.text) { if state.text.isEmpty { state.ignoring = [] } }
    }

    private func hint(_ key: String, _ label: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Text(key).fontWeight(.semibold)
            Text(label)
        }
        .foregroundStyle(.secondary)
    }
}
