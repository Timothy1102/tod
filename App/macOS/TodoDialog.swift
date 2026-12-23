import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// A todo opened in the main window: every field, in a dialog over the list, board or calendar.
/// Edits are saved as you make them, so there is only a way to close it (Done, ✕, Escape or a click outside).
struct TodoDialog: View {
    let todoID: String
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @State private var showingHistory = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            DetailActionBar { EmptyView() } actions: {
                Button("Close", systemImage: "xmark") { shell.todoSheet = nil }
                    .help("Close (Esc)")
            }
            // One with the form under it.
            .background(model.appearance.surfaces.canvas)
            TodoDetailView(todoID: todoID, history: $showingHistory)
                .overlay(alignment: .bottom) { ToastView() }
            Divider()
            TodoDialogBar(todoID: todoID, showingHistory: $showingHistory)
                // This bar has the keyboard at first. Otherwise the title would, all of it selected, and the next key
                // pressed would replace it. Not the whole dialog: around the fields, it keeps them from taking the focus back.
                .focusable()
                .focusEffectDisabled()
                .focused($isFocused)
                // After the window has given the focus to its first field.
                .onAppear { Task { isFocused = true } }
        }
        .frame(minWidth: 600, minHeight: 400, idealHeight: 640)
        .background(ClosesOnOutsideClick {
            // Clicking away lets go of the card or row as well.
            shell.todoSheet = nil
            shell.focusedTodo = nil
        })
        // The dialog is a window of its own: the Todo menu's commands still act on its todo.
        .focusedSceneValue(\.shell, shell)
    }
}

/// A sheet ignores clicks in the window behind it. This one takes them as "close".
private struct ClosesOnOutsideClick: NSViewRepresentable {
    let close: () -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.close = close }

    final class Watcher: NSView {
        var close: () -> Void = {}
        private var monitor: Any?
        private var popoverObserver: (any NSObjectProtocol)?
        /// A popover closes before the click outside it gets here, so that it closed has to be remembered.
        private var popoverClosed: TimeInterval = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let popoverObserver { NotificationCenter.default.removeObserver(popoverObserver) }
            monitor = nil
            popoverObserver = nil
            guard window != nil else { return }
            popoverObserver = NotificationCenter.default.addObserver(forName: NSPopover.willCloseNotification, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.popoverClosed = ProcessInfo.processInfo.systemUptime }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
            }
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let dialog = window, let parent = dialog.sheetParent, event.window === parent,
                  // Not the title bar and toolbar, by which the window is still moved and minimised.
                  parent.contentLayoutRect.contains(event.locationInWindow),
                  // What lies over the dialog closes first: version history, a date popover.
                  dialog.attachedSheet == nil, dialog.childWindows?.contains(where: \.isVisible) != true,
                  popoverClosed < event.timestamp else { return false }
            close()
            return true
        }
    }
}

/// Delete at one end, Done at the other, and what is rarely needed in between.
private struct TodoDialogBar: View {
    let todoID: String
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.undoManager) private var undoManager
    @Query private var items: [TodoItem]
    @Binding private var showingHistory: Bool

    init(todoID: String, showingHistory: Binding<Bool>) {
        self.todoID = todoID
        _showingHistory = showingHistory
        _items = Query(filter: #Predicate<TodoItem> { $0.recordID == todoID })
    }

    var body: some View {
        HStack(spacing: 12) {
            Button("Delete Todo", systemImage: "trash", role: .destructive) {
                shell.close([.todo(todoID)])
                model.trashTodo(todoID, undoManager: undoManager)
            }
            .labelStyle(.titleAndIcon)
            .foregroundStyle(.red)
            .buttonStyle(.borderless)
            Spacer()
            if let todo = items.first {
                RelativeDateText(date: todo.updated) { String(localized: "Edited \($0)") }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help("Created \(todo.created.formatted(date: .abbreviated, time: .shortened))")
            }
            Menu("More", systemImage: "ellipsis.circle") {
                CopyLinkButton(item: .todo(todoID))
                Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicateTodo(todoID, shell: shell, undoManager: undoManager) }
                Button("Version History…", systemImage: "clock.arrow.circlepath") { showingHistory = true }
            }
            .labelStyle(.iconOnly)
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .fixedSize()
            // Not the default button: Return adds a subtask or comment, and must not close the dialog.
            Button("Done") { shell.todoSheet = nil }
                .keyboardShortcut(.cancelAction)
                .help("Close (Esc)")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}
