import NotebookCore
import NotebookData
import NotebookEditor
import SwiftUI

/// The Mac window: sidebar · list · note. Todos open in a dialog over it.
struct MacShell: View {
    @State private var shell = ShellState(opensTodosInDialog: true)
    @State private var prompts = PromptState()
    @FocusState private var searchFocused: Bool
    @FocusedValue(\.editor) private var editor
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView {
            List(selection: sidebarSelection) {
                LibrarySections()
                    .listItemTint(model.appearance.accentColor)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    SyncStatusView()
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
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
                if case .note(let id)? = shell.detail {
                    NoteEditorView(noteID: id).id(id)
                } else {
                    ContentUnavailableView("No Selection", systemImage: "square.dashed", description: Text("Select a note."))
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
        .searchable(text: $shell.searchText, placement: .toolbar, prompt: "Search notes and todos")
        .searchFocused($searchFocused)
        .onChange(of: shell.focusSearch) { searchFocused = true }
        .sheet(isPresented: Binding(get: { shell.todoSheet != nil }, set: { if !$0 { shell.todoSheet = nil } })) {
            if let id = shell.todoSheet { TodoDialog(todoID: id).id(id) }
        }
        .overlay(alignment: .bottom) { CompletionToastView() }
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
        .prompts(prompts)
        // Outside `prompts`: its filter editor uses the shell too.
        .environment(shell)
        .focusedSceneValue(\.shell, shell)
    }

    /// Todos take the whole window until a note is opened. Lists with notes in them, search results included,
    /// keep the note's column.
    private var columns: ColumnArranger.Mode {
        guard let list = shell.selection, list.showsTodos, SearchQuery(shell.searchText).isEmpty else { return .list }
        let isList = model.views[list].layout == .list
        return shell.detail == nil ? .full(isList: isList) : .beside(isList: isList)
    }

    /// Choosing a list in the sidebar clears the detail and the search.
    private var sidebarSelection: Binding<ListSelection?> {
        Binding(
            get: { shell.selection },
            set: { new in
                guard new != shell.selection else { return }
                shell.selection = new
                shell.detail = nil
                shell.searchText = ""
            }
        )
    }
}
