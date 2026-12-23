import NotebookCore
import NotebookData
import NotebookEditor
import SwiftUI

/// The Mac window: sidebar · list · note. Todos open in a dialog over it.
struct MacShell: View {
    @State private var shell = ShellState(opensTodosInDialog: true)
    @State private var prompts = PromptState()
    @State private var visibility = NavigationSplitViewVisibility.all
    /// The window became too narrow for three columns, and the sidebar made way. It comes back with the room.
    @State private var hidSidebar = false
    @FocusState private var searchFocused: Bool
    @FocusedValue(\.editor) private var editor
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            List(selection: sidebarSelection) {
                LibrarySections()
                    .labelStyle(SidebarLabelStyle())
                    .listItemTint(model.appearance.accentColor)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    HStack {
                        SyncStatusView()
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                // The rows scroll behind it.
                .background(.bar)
            }
        } content: {
            // A container that stays: the column arranger in its background must not come and go with the content.
            ZStack {
                if !SearchQuery(shell.searchText).isEmpty {
                    SearchResults(text: shell.searchText)
                        .navigationTitle("Search")
                } else if let selection = shell.selection {
                    ContentListView(selection: selection).id(selection)
                } else {
                    ContentUnavailableView("Nothing selected", systemImage: "sidebar.left")
                }
            }
            // No least width: a calendar that is just leaving would keep the list's column from getting narrow.
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .background(ColumnArranger(mode: columns))
            // The same for every layout: a larger minimum for the board would widen the window as it opens.
            .navigationSplitViewColumnWidth(min: 260, ideal: 340)
        } detail: {
            ZStack {
                if !shell.chosen.isEmpty {
                    ContentUnavailableView("\(shell.chosen.count) selected", systemImage: "checkmark.circle",
                                           description: Text("Use the bar under the list, or the menu of one of them."))
                } else if isReadingDeleted {
                    deletedDetail
                } else if case .note(let id)? = shell.detail {
                    NoteEditorView(noteID: id).id(id)
                } else {
                    ContentUnavailableView("No Note Selected", systemImage: "note.text", description: Text("Choose a note to read or edit it."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(model.appearance.surfaces.page, ignoresSafeAreaEdges: .all)
            // The page goes on behind the toolbar, instead of a grey strip.
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .toolbar {
                if case .beside = columns {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Close", systemImage: "xmark") { shell.detail = nil }
                            .help("Close the note (Esc)")
                    }
                }
            }
            .onExitCommand { if columns != .list { shell.detail = nil } }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 900 } action: { isNarrow in
            // Only as the width changes: the sidebar can be shown again, and stays then.
            if isNarrow, columns == .list, visibility != .doubleColumn {
                hidSidebar = true
                visibility = .doubleColumn
            } else if !isNarrow, hidSidebar {
                hidSidebar = false
                visibility = .all
            }
        }
        .searchable(text: $shell.searchText, placement: .toolbar, prompt: "Search notes and todos")
        .searchFocused($searchFocused)
        .onChange(of: shell.focusSearch) { searchFocused = true }
        .onSubmit(of: .search) { shell.openFirstResult() }
        .modifier(ArrowLeavesSearch(isFocused: searchFocused) { shell.focusResults += 1 })
        .modifier(PreviewsFirstResult())
        .sheet(isPresented: Binding(get: { shell.todoSheet != nil }, set: { if !$0 { shell.todoSheet = nil } })) {
            if let id = shell.todoSheet { TodoDialog(todoID: id).id(id) }
        }
        .overlay(alignment: .bottom) {
            // The dialog has its own. Above the bar of a selection.
            if shell.todoSheet == nil { ToastView().padding(.bottom, shell.chosen.isEmpty && shell.deletedSelection.count < 2 ? 0 : 36) }
        }
        .overlay(alignment: .top) {
            if shell.isPaletteShown {
                ZStack(alignment: .top) {
                    // A click outside closes it.
                    Color.black.opacity(0.08)
                        .contentShape(Rectangle())
                        .onTapGesture { shell.isPaletteShown = false }
                        .accessibilityHidden(true)
                    CommandPalette(editor: editor).padding(.top, 60)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .animation(.snappy(duration: 0.12), value: shell.isPaletteShown)
        .modifier(OpensRequestedItems())
        .modifier(AsksForNotePassword(shell: shell))
        .prompts(prompts)
        // Outside `prompts`: its filter editor uses the shell too.
        .environment(shell)
        .focusedSceneValue(\.shell, shell)
    }

    /// Recently Deleted is shown, and no live note was opened beside it (from the command palette, or a link).
    private var isReadingDeleted: Bool {
        shell.selection == .trash && SearchQuery(shell.searchText).isEmpty && shell.detail == nil
    }

    @ViewBuilder private var deletedDetail: some View {
        if shell.deletedSelection.count > 1 {
            ContentUnavailableView("\(shell.deletedSelection.count) selected", systemImage: "checkmark.circle",
                                   description: Text("Restore them or delete them now with the bar under the list."))
        } else if let path = shell.deletedSelection.first {
            DeletedItemView(path: path).id(path)
        } else {
            ContentUnavailableView("Nothing selected", systemImage: "trash", description: Text("Choose a deleted item to read it."))
        }
    }

    /// Todos take the whole window until a note is opened. Lists with notes in them, search results included,
    /// keep the note's column; without any notes it would stay empty.
    private var columns: ColumnArranger.Mode {
        guard SearchQuery(shell.searchText).isEmpty else {
            let hasNotes = shell.searchResults.contains { if case .note = $0 { true } else { false } }
            return hasNotes || shell.detail != nil ? .list : .full(isList: true)
        }
        guard let list = shell.selection else { return .list }
        guard list.showsTodos else {
            return shell.detail == nil && !model.stats.hasNotes(in: list) ? .full(isList: true) : .list
        }
        let isList = model.views[list].layout == .list
        return shell.detail == nil ? .full(isList: isList) : .beside(isList: isList)
    }

    /// Choosing a list in the sidebar clears the detail and the search. During a search, which looks everywhere, none is highlighted.
    private var sidebarSelection: Binding<ListSelection?> {
        Binding(
            get: { SearchQuery(shell.searchText).isEmpty ? shell.selection : nil },
            set: { new in
                guard let new, new != shell.selection || !shell.searchText.isEmpty else { return }
                shell.selection = new
                shell.detail = nil
                shell.searchText = ""
            }
        )
    }
}

/// ↓ in the search field goes to the results. The field is AppKit's, so its keys are read before it sees them.
private struct ArrowLeavesSearch: ViewModifier {
    let isFocused: Bool
    let action: () -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onChange(of: isFocused) { _, focused in
                remove()
                guard focused else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
                    guard event.keyCode == 125, mods.isEmpty else { return event }
                    // Not while an input method shows its choices.
                    if let text = event.window?.firstResponder as? NSTextView, text.hasMarkedText() { return event }
                    MainActor.assumeIsolated { action() }
                    return nil
                }
            }
            .onDisappear(perform: remove)
    }

    private func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// While you search, the note column shows the first note found, until you choose another one.
private struct PreviewsFirstResult: ViewModifier {
    @Environment(ShellState.self) private var shell
    /// The note that was put there by the search.
    @State private var preview: DetailItem?

    func body(content: Content) -> some View {
        content
            .task(id: shell.searchResults) {
                guard shell.detail == nil || shell.detail == preview else { return }
                // Not for every letter typed.
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, !shell.searchText.isEmpty, shell.focusedTodo == nil else { return }
                preview = shell.searchResults.first { if case .note = $0 { true } else { false } }
                if shell.detail != preview { shell.detail = preview }
            }
            .onChange(of: shell.searchText.isEmpty) { _, ended in
                guard ended else { return }
                if let preview, shell.detail == preview, shell.selection?.showsTodos == true { shell.detail = nil }
                preview = nil
            }
    }
}
