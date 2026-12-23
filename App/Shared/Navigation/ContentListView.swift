import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// The middle column (Mac) or a pushed list (iPhone) for whatever the sidebar selected.
struct ContentListView: View {
    let selection: ListSelection

    var body: some View {
        switch selection {
        case .smart, .project, .area, .filter: TodoScreen(selection: selection)
        case .allNotes, .folder, .archive, .templates: NoteListContent(selection: selection)
        case .tag(let tag): TagContent(tag: tag)
        case .trash: TrashContent()
        }
    }
}

/// Everything with one tag: its todos, then its notes.
struct TagContent: View {
    let tag: String
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID == nil }, sort: \TodoItem.order) private var todos: [TodoItem]
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID != nil }) private var subtasks: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @Query private var notes: [NoteItem]

    init(tag: String) {
        self.tag = tag
        let key = NoteItem.tagKey(tag)
        _notes = Query(filter: #Predicate { $0.deletedAt == nil && $0.tagText.contains(key) }, sort: \NoteItem.updated, order: .reverse)
    }

    var body: some View {
        let key = tag.lowercased()
        let taggedTodos = todos.filter { $0.isOpen && $0.tagNames.contains { $0.lowercased() == key } }
        let taggedNotes = notes.filter { !$0.archived && !$0.isTemplate && $0.tagNames.contains { $0.lowercased() == key } }
        let today = LocalDate.today()
        let progress = SubtaskProgress(subtasks)
        let titles = Dictionary(projects.map { ($0.recordID, $0.title) }, uniquingKeysWith: { a, _ in a })
        ItemList(order: taggedTodos.map { .todo($0.recordID) } + taggedNotes.map { .note($0.recordID) }) {
            Section {
                NewTodoField(context: .tag(tag))
            }
            if !taggedTodos.isEmpty {
                Section("Todos") {
                    ForEach(taggedTodos) { todo in
                        TodoLinkRow(todo: todo, projectTitle: todo.projectID.flatMap { titles[$0] }, today: today,
                                    subtasks: progress[todo.recordID], implied: .init(tag: tag))
                    }
                }
            }
            if !taggedNotes.isEmpty {
                Section("Notes") {
                    ForEach(taggedNotes) { NoteLinkRow(note: $0, hiddenTag: tag) }
                }
            }
        }
        #if os(macOS)
        .modifier(OpensANote(list: .tag(tag), order: taggedNotes.map { .note($0.recordID) }))
        #endif
        .overlay {
            if taggedTodos.isEmpty && taggedNotes.isEmpty {
                ContentUnavailableView("Nothing tagged #\(tag)", systemImage: "tag",
                                       description: Text("Open todos and notes with this tag appear here. Completed and archived ones are in Search."))
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle("#\(tag)")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Note", systemImage: "square.and.pencil") {
                    if let id = model.createNote(in: .tag(tag)) { shell.open(.note(id)) }
                }
            }
        }
    }
}

/// Matching projects, todos and notes for a search, with the matched words highlighted.
///
/// Words must all occur (in any order); "quoted phrases" stay together; `#tag` narrows to a tag.
/// Archived notes are included and labelled; trashed records are not.
struct SearchResults: View {
    let query: SearchQuery
    @Query private var titleNotes: [NoteItem]
    @Query private var notes: [NoteItem]
    @Query private var todos: [TodoItem]
    @Query private var projects: [ProjectItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var allProjects: [ProjectItem]
    @Environment(ShellState.self) private var shell
    @FocusState private var hasKeyboard: Bool

    init(text: String) {
        let query = SearchQuery(text)
        self.query = query
        _titleNotes = Query(query.noteTitleFetch)
        _notes = Query(query.noteFetch)
        _todos = Query(filter: query.todoPredicate, sort: \TodoItem.updated, order: .reverse)
        _projects = Query(filter: query.projectPredicate, sort: \ProjectItem.updated, order: .reverse)
    }

    var body: some View {
        let m = SearchMatches(query: query, titleNotes: titleNotes, notes: notes, todos: todos, projects: projects)
        let today = LocalDate.today()
        let order: [DetailItem] = m.todos.map { .todo($0.recordID) } + m.notes.map { .note($0.recordID) }
        ItemList(order: order) {
            if !m.projects.isEmpty {
                Section("Projects") {
                    ForEach(m.projects) { ProjectSearchRow(project: $0, query: query) }
                }
            }
            if !m.todos.isEmpty {
                Section("Todos") {
                    ForEach(m.todos) { todo in
                        TodoLinkRow(todo: todo, projectTitle: projectTitle(todo), today: today, highlight: query)
                    }
                }
            }
            if !m.notes.isEmpty {
                Section {
                    ForEach(m.notes) { NoteLinkRow(note: $0, highlight: query) }
                } header: {
                    Text("Notes")
                } footer: {
                    if m.hasMoreNotes { ListFooter("These are the newest matches. Add a word to find older ones.") }
                }
            }
        }
        #if os(macOS)
        // ↓ and Return in the search field.
        .onChange(of: order, initial: true) { shell.searchResults = order }
        .onChange(of: m.projects.first?.recordID, initial: true) { shell.foundProject = m.projects.first?.recordID }
        .onDisappear { shell.searchResults = [] }
        .focused($hasKeyboard)
        .onChange(of: shell.focusResults) {
            shell.listSelection = Set(order.prefix(1))
            hasKeyboard = true
        }
        #endif
        .overlay {
            if m.isEmpty {
                ContentUnavailableView {
                    Label("No Results", systemImage: "magnifyingglass")
                } description: {
                    Text(noResultsText)
                }
            }
        }
    }

    private func projectTitle(_ todo: TodoItem) -> String? {
        todo.projectID.flatMap { id in allProjects.first { $0.recordID == id }?.title }
    }

    private var noResultsText: String {
        let words = query.terms.map { "“\($0)”" } + query.tags.map { "#\($0)" }
        return String(localized: "Nothing matches \(words.joined(separator: " ")). Every word has to appear; try fewer words.")
    }
}

/// A project found by search: opens the project.
private struct ProjectSearchRow: View {
    let project: ProjectItem
    let query: SearchQuery
    @Environment(ShellState.self) private var shell

    var body: some View {
        #if os(macOS)
        Button {
            shell.searchText = ""
            shell.selection = .project(project.recordID)
        } label: {
            label.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #else
        NavigationLink(value: Route.list(.project(project.recordID))) { label }
        #endif
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                HighlightedText(project.title.orUntitled(String(localized: "Untitled Project")), query: query).font(.headline)
            } icon: {
                Image(systemName: "folder")
            }
            if !query.hasMatch(in: project.title), let snippet = query.snippet(in: project.notes) {
                HighlightedText(segments: snippet).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }
}

/// Text with the search words highlighted.
struct HighlightedText: View {
    let segments: [SearchSegment]

    init(segments: [SearchSegment]) {
        self.segments = segments
    }

    /// Highlights `query`'s words in `text` (plain text when there is no query).
    init(_ text: String, query: SearchQuery?) {
        segments = query?.segments(of: text) ?? [SearchSegment(text: text, isMatch: false)]
    }

    var body: some View {
        Text(Self.attributed(segments))
    }

    static func attributed(_ segments: [SearchSegment]) -> AttributedString {
        var out = AttributedString()
        for s in segments {
            var piece = AttributedString(s.text)
            if s.isMatch {
                piece.backgroundColor = Color.yellow.opacity(0.35)
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            out += piece
        }
        return out
    }
}
