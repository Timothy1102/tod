import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// A list of todos: a smart list or a project. Has a "New todo" field at the top.
struct TodoListContent: View {
    let selection: ListSelection
    /// The iPhone Today screen also shows pinned notes.
    var showsPinnedNotes = false

    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID == nil }, sort: \TodoItem.order)
    private var todos: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @Query(filter: #Predicate<NoteItem> { $0.deletedAt == nil && $0.pinned }, sort: \NoteItem.updated, order: .reverse)
    private var pinnedNotes: [NoteItem]
    @State private var showCompleted = false

    var body: some View {
        let today = LocalDate.today()
        let (open, completed) = rows(today: today)
        ItemList {
            if case .project(let id) = selection {
                ProjectHeader(projectID: id)
            }
            if selection != .smart(.logbook) {
                Section {
                    NewTodoField(context: selection)
                }
            }
            Section {
                ForEach(open) { todo in
                    TodoLinkRow(todo: todo, projectTitle: projectTitle(todo), today: today)
                }
            }
            if !completed.isEmpty {
                Section {
                    if showCompleted {
                        ForEach(completed) { todo in
                            TodoLinkRow(todo: todo, projectTitle: nil, today: today)
                        }
                    }
                } header: {
                    Button {
                        withAnimation { showCompleted.toggle() }
                    } label: {
                        Label(showCompleted ? "Hide Completed" : "Show \(completed.count) Completed",
                              systemImage: showCompleted ? "chevron.down" : "chevron.right")
                    }
                    .buttonStyle(.borderless)
                }
            }
            if showsPinnedNotes && !pinnedNotes.isEmpty {
                Section("Pinned Notes") {
                    ForEach(pinnedNotes) { note in
                        ItemLink(item: .note(note.recordID)) { NoteRow(note: note) }
                    }
                }
            }
        }
        .overlay {
            if open.isEmpty && completed.isEmpty && !(showsPinnedNotes && !pinnedNotes.isEmpty) && !isProject {
                emptyState.allowsHitTesting(false)
            }
        }
        .navigationTitle(title)
        #if os(iOS)
        // The project header already shows the name in large type.
        .navigationBarTitleDisplayMode(isProject ? .inline : .automatic)
        #endif
        .animation(.snappy(duration: 0.25), value: open.map(\.recordID))
    }

    /// Open todos in the list's order, and (for projects) the completed ones separately.
    private func rows(today: LocalDate) -> ([TodoItem], [TodoItem]) {
        switch selection {
        case .smart(let list):
            return (list.filter(todos, today: today), [])
        case .project(let id):
            let mine = todos.filter { $0.projectID == id }
            return (mine.filter(\.isOpen), mine.filter { !$0.isOpen }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) })
        default:
            return ([], [])
        }
    }

    private var isProject: Bool {
        if case .project = selection { true } else { false }
    }

    private func projectTitle(_ todo: TodoItem) -> String? {
        guard case .smart = selection, let id = todo.projectID else { return nil }
        return projects.first { $0.recordID == id }?.title
    }

    private var title: String {
        switch selection {
        case .smart(let list): list.titleText
        case .project(let id): projects.first { $0.recordID == id }?.title.orUntitled(String(localized: "Untitled Project")) ?? ""
        default: ""
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch selection {
        case .smart(.today): ContentUnavailableView("Nothing for today", systemImage: "star", description: Text("Todos with today’s date or an earlier deadline appear here."))
        case .smart(.logbook): ContentUnavailableView("No completed todos", systemImage: "checkmark.circle")
        case .smart(.inbox): ContentUnavailableView("Inbox is empty", systemImage: "tray", description: Text("New todos without a date or project land here."))
        case .smart(let list): ContentUnavailableView(list.titleText, systemImage: list.systemImage, description: Text("No todos here."))
        default: ContentUnavailableView("No todos yet", systemImage: "checklist", description: Text("Add one above."))
        }
    }
}

/// The "New todo" field. Return adds the todo and keeps the field focused for the next one.
struct NewTodoField: View {
    let context: ListSelection
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @State private var title = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Image(systemName: "plus.circle.fill").foregroundStyle(.tint).imageScale(.large)
            TextField("New todo", text: $title)
                .focused($focused)
                .onSubmit {
                    // Keep the keyboard up for the next todo; Return on an empty field lets it go.
                    if model.createTodo(title: title, in: context) != nil {
                        title = ""
                        focused = true
                    }
                }
                .submitLabel(.done)
        }
        .onChange(of: shell.focusNewTodo) { focused = true }
        // Opening a todo pushes a screen without making this list disappear, and the field
        // would take focus back (keyboard up) on return. Let go of focus on any navigation.
        .onChange(of: shell.paths) { focused = false }
        .onChange(of: shell.detail) { focused = false }
        .onDisappear { focused = false }
    }
}

/// A todo row that opens the todo, with swipe actions, a context menu and drag to projects.
struct TodoLinkRow: View {
    let todo: TodoItem
    let projectTitle: String?
    let today: LocalDate
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }, sort: \ProjectItem.order) private var projects: [ProjectItem]

    var body: some View {
        ItemLink(item: .todo(todo.recordID)) {
            TodoRow(todo: todo, projectTitle: projectTitle, today: today)
        }
        .draggable(DragPayload.todo(todo.recordID))
        .swipeActions(edge: .leading) {
            Button(todo.isOpen ? "Complete" : "Reopen", systemImage: todo.isOpen ? "checkmark" : "arrow.uturn.backward") {
                model.setTodoDone(todo.recordID, todo.isOpen)
            }
            .tint(.green)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            Button("Today", systemImage: "star") {
                model.update(Todo.self, id: todo.recordID) { $0.start = PlanDate(.today()); $0.someday = false }
            }
            .tint(.yellow)
        }
        .contextMenu {
            Button(todo.isOpen ? "Complete" : "Reopen", systemImage: todo.isOpen ? "checkmark.circle" : "circle") {
                model.setTodoDone(todo.recordID, todo.isOpen)
            }
            Button("Start Today", systemImage: "star") {
                model.update(Todo.self, id: todo.recordID) { $0.start = PlanDate(.today()); $0.someday = false }
            }
            Menu("Move to Project", systemImage: "folder") {
                Button("No Project") { model.update(Todo.self, id: todo.recordID) { $0.project = nil } }
                ForEach(projects) { p in
                    Button(p.title.orUntitled(String(localized: "Untitled Project"))) {
                        model.update(Todo.self, id: todo.recordID) { $0.project = p.recordID }
                    }
                }
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
    }

    private func delete() {
        if shell.detail == .todo(todo.recordID) { shell.detail = nil }
        model.perform { try model.store.trash(Todo.self, id: todo.recordID) }
    }
}

/// One todo: checkbox, title, and a line of details (project, dates, priority, tags).
struct TodoRow: View {
    let todo: TodoItem
    var projectTitle: String?
    var today = LocalDate.today()
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button {
                model.setTodoDone(todo.recordID, todo.isOpen)
            } label: {
                Image(systemName: todo.isOpen ? "circle" : "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(todo.isOpen ? (todo.priority == .none ? Color.secondary : todo.priority.color) : Color.accentColor)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(todo.isOpen ? Text("Mark as done") : Text("Mark as not done"))
            .sensoryFeedback(.success, trigger: todo.isOpen) { old, new in old && !new }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if todo.priority != .none {
                        Text(todo.priority.marks).foregroundStyle(todo.priority.color).fontWeight(.bold)
                    }
                    Text(todo.title.orUntitled())
                        .strikethrough(!todo.isOpen)
                        .foregroundStyle(todo.isOpen ? .primary : .secondary)
                }
                if !details.isEmpty {
                    HStack(spacing: 10) { ForEach(details.indices, id: \.self) { details[$0] } }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if !todo.notes.isEmpty {
                Image(systemName: "note.text").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .animation(.snappy(duration: 0.25), value: todo.isOpen)
    }

    private var details: [AnyView] {
        var out: [AnyView] = []
        if let projectTitle {
            out.append(AnyView(Label(projectTitle.orUntitled(String(localized: "Untitled Project")), systemImage: "folder")))
        }
        if let start = todo.startDate, start.day > today {
            out.append(AnyView(Label(start.displayText, systemImage: "calendar")))
        }
        if let deadline = todo.deadlineDate {
            out.append(AnyView(
                Label(deadline.displayText, systemImage: "flag")
                    .foregroundStyle(todo.isOverdue(today: today) ? Color.red : Color.secondary)
            ))
        }
        if todo.someday && todo.isOpen {
            out.append(AnyView(Label("Someday", systemImage: "archivebox")))
        }
        if !todo.tags.isEmpty {
            out.append(AnyView(Text(todo.tags.map { "#\($0)" }.joined(separator: " "))))
        }
        return out
    }
}

/// Project title, notes and deadline above its todos.
struct ProjectHeader: View {
    let projectID: String
    @Environment(AppModel.self) private var model
    @Query private var items: [ProjectItem]

    init(projectID: String) {
        self.projectID = projectID
        _items = Query(filter: #Predicate<ProjectItem> { $0.recordID == projectID })
    }

    var body: some View {
        if let project = items.first {
            Section {
                DraftText(value: project.title, prompt: "Project name") { new in
                    model.update(Project.self, id: projectID) { $0.title = new }
                }
                .font(.title2.bold())
                DraftText(value: project.notes, prompt: "Notes", style: .multiline) { new in
                    model.update(Project.self, id: projectID) { $0.body = new }
                }
                .foregroundStyle(.secondary)
                PlanDateField(label: "Deadline", systemImage: "flag", value: project.deadline.flatMap(PlanDate.init)) { new in
                    model.update(Project.self, id: projectID) { $0.deadline = new }
                }
            }
            .id(projectID)
        }
    }
}
