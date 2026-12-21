import NotebookData
import SwiftUI

/// The iPhone app: Today · Notes · Todos · Search, with a floating + for quick add.
struct PhoneShell: View {
    @State private var shell = ShellState()
    @State private var prompts = PromptState()

    var body: some View {
        TabView(selection: $shell.tab) {
            Tab("Today", systemImage: "star", value: PhoneTab.today) {
                NavigationStack(path: shell.path(.today)) {
                    TodoListContent(selection: .smart(.today), showsPinnedNotes: true)
                        .homeScreenChrome()
                        .modifier(RouteDestinations())
                }
            }
            Tab("Notes", systemImage: "note.text", value: PhoneTab.notes) {
                NavigationStack(path: shell.path(.notes)) {
                    NotesHome()
                        .homeScreenChrome()
                        .modifier(RouteDestinations())
                }
            }
            Tab("Todos", systemImage: "checklist", value: PhoneTab.todos) {
                NavigationStack(path: shell.path(.todos)) {
                    TodosHome()
                        .homeScreenChrome()
                        .modifier(RouteDestinations())
                }
            }
            Tab(value: PhoneTab.search, role: .search) {
                NavigationStack(path: shell.path(.search)) {
                    SearchScreen()
                        .modifier(RouteDestinations())
                }
            }
        }
        .sheet(isPresented: $shell.isQuickAddPresented) {
            QuickAddSheet()
        }
        .environment(shell)
        .prompts(prompts)
        .focusedSceneValue(\.shell, shell)
    }
}

private struct HomeScreenChrome: ViewModifier {
    @Environment(ShellState.self) private var shell

    func body(content: Content) -> some View {
        content
            // Room under the last row so the floating + never covers it.
            .contentMargins(.bottom, 88, for: .scrollContent)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SyncStatusView(compact: true)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Button {
                    shell.isQuickAddPresented = true
                } label: {
                    Image(systemName: "plus")
                        .font(.title2.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .padding(20)
                .accessibilityLabel(Text("Add"))
            }
    }
}

extension View {
    /// Sync indicator and the floating + on each tab's first screen.
    func homeScreenChrome() -> some View { modifier(HomeScreenChrome()) }
}

struct NotesHome: View {
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell

    var body: some View {
        List {
            LibrarySections(parts: [.notes, .tags, .trash])
        }
        .navigationTitle("Notes")
    }
}

struct TodosHome: View {
    var body: some View {
        List {
            LibrarySections(parts: [.smartLists, .projects, .tags])
        }
        .navigationTitle("Todos")
    }
}

struct SearchScreen: View {
    @State private var text = ""

    var body: some View {
        Group {
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView("Search", systemImage: "magnifyingglass", description: Text("Find notes and todos by title or text."))
            } else {
                SearchResults(text: text.trimmingCharacters(in: .whitespaces))
            }
        }
        .navigationTitle("Search")
        .searchable(text: $text, prompt: "Notes and todos")
    }
}

/// Half-height sheet with the keyboard up: type, Return, done.
struct QuickAddSheet: View {
    enum Kind: Hashable { case todo, note }

    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Kind = .todo
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Kind", selection: $kind) {
                    Text("Todo").tag(Kind.todo)
                    Text("Note").tag(Kind.note)
                }
                .pickerStyle(.segmented)

                TextField(kind == .todo ? "What do you need to do?" : "Note title", text: $text)
                    .font(.title3)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(add)

                Text(hint).font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add).disabled(kind == .todo && text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.height(230)])
        .onAppear { focused = true }
    }

    private var context: ListSelection {
        if shell.tab == .today { return .smart(.today) }
        if case .list(let selection)? = shell.paths[shell.tab]?.last { return selection }
        return .smart(.inbox)
    }

    private var hint: String {
        switch kind {
        case .todo:
            switch context {
            case .smart(.today): String(localized: "Adds to Today.")
            case .project: String(localized: "Adds to this project.")
            case .smart(.someday): String(localized: "Adds to Someday.")
            case .tag(let t): String(localized: "Adds with #\(t).")
            default: String(localized: "Adds to the Inbox.")
            }
        case .note:
            String(localized: "Opens the new note so you can keep writing.")
        }
    }

    private func add() {
        switch kind {
        case .todo:
            guard model.createTodo(title: text, in: context) != nil else { return }
            dismiss()
        case .note:
            let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let id = model.createNote(in: context, title: title) else { return }
            dismiss()
            shell.open(.note(id))
        }
    }
}
