import NotebookCore
import NotebookData
import NotebookEditor
import SwiftUI

/// The Mac window: sidebar · list · detail.
struct MacShell: View {
    @State private var shell = ShellState()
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
            Group {
                if !SearchQuery(shell.searchText).isEmpty {
                    SearchResults(text: shell.searchText)
                        .navigationTitle("Search")
                } else if let selection = shell.selection {
                    ContentListView(selection: selection).id(selection)
                } else {
                    ContentUnavailableView("Nothing selected", systemImage: "sidebar.left")
                }
            }
            .navigationSplitViewColumnWidth(min: 260, ideal: 340)
        } detail: {
            switch shell.detail {
            case .note(let id): NoteEditorView(noteID: id).id(id)
            case .todo(let id): TodoDetailView(todoID: id).id(id)
            case nil: ContentUnavailableView("No Selection", systemImage: "square.dashed", description: Text("Select a note or todo."))
            }
        }
        .searchable(text: $shell.searchText, placement: .toolbar, prompt: "Search notes and todos")
        .searchFocused($searchFocused)
        .onChange(of: shell.focusSearch) { searchFocused = true }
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
