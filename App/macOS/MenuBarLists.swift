import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// Every todo in the popup: a field to add one, the open ones in sections, the completed ones folded away.
struct MenuBarTodoList: View {
    let state: MenuBarState
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID == nil }) private var todos: [TodoItem]
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID != nil }) private var subtasks: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @AppStorage(MenuBarListOptions.groupingKey) private var grouping = TodoViewOptions.Grouping.date
    @AppStorage("menuBar.showsCompleted") private var showsCompleted = false

    private struct TodoSection: Identifiable {
        let id: String
        let title: String
        var isOverdue = false
        let todos: [TodoItem]
    }

    var body: some View {
        // Read here, so the list is up to date when the popup opens on a new day.
        let _ = state.opened
        let today = LocalDate.today()
        let arrangement = arrange(today)
        let titles = Dictionary(projects.map { ($0.recordID, $0.title) }, uniquingKeysWith: { a, _ in a })
        let progress = SubtaskProgress(subtasks)
        let row = { (todo: TodoItem) in
            TodoLinkRow(todo: todo, projectTitle: state.project == nil && grouping != .project ? todo.projectID.flatMap { titles[$0] } : nil,
                        today: today, subtasks: progress[todo.recordID])
        }
        ItemList {
            Section {
                NewTodoField(context: state.project.map { .project($0) } ?? .smart(.inbox))
                    .textFieldStyle(.plain)
            }
            ForEach(sections(arrangement, titles: titles, today: today)) { section in
                Section {
                    ForEach(section.todos) { row($0) }
                } header: {
                    HStack {
                        Text(section.title).foregroundStyle(section.isOverdue ? Color.red : Color.secondary)
                        Spacer()
                        Text(section.todos.count { $0.isOpen }, format: .number).foregroundStyle(.tertiary).monospacedDigit()
                    }
                }
            }
            if !arrangement.completed.isEmpty {
                Section {
                    if showsCompleted { ForEach(arrangement.completed) { row($0) } }
                } header: {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { showsCompleted.toggle() }
                    } label: {
                        HStack {
                            Label("Completed", systemImage: showsCompleted ? "chevron.down" : "chevron.right")
                                .labelStyle(CompactLabelStyle())
                            Spacer()
                            Text(arrangement.completed.count, format: .number).foregroundStyle(.tertiary).monospacedDigit()
                        }
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .overlay {
            if arrangement.open.isEmpty && (arrangement.completed.isEmpty || !showsCompleted) {
                ContentUnavailableView("Nothing to do", systemImage: "checkmark.circle", description: Text("Add a todo above."))
                    .allowsHitTesting(false)
            }
        }
        .animation(.snappy(duration: 0.25), value: arrangement.open.map(\.recordID))
    }

    private func arrange(_ today: LocalDate) -> TodoArrangement {
        var options = TodoViewOptions()
        if grouping == .date { options.sort = .date }
        return TodoArrangement(todos, scope: state.project.map { .project($0) } ?? .all, options: options, projects: projects,
                               today: today, lingering: model.lingering)
    }

    private func sections(_ arrangement: TodoArrangement, titles: [String: String], today: LocalDate) -> [TodoSection] {
        arrangement.groups(by: grouping, projects: projects, today: today, statusBefore: model.statusBefore).flatMap { key, todos in
            // What was put off to Someday is not simply waiting for a date.
            if key == .range(.none) {
                return [
                    TodoSection(id: "none", title: key.title(projects: titles), todos: todos.filter { !$0.someday }),
                    TodoSection(id: "someday", title: SmartList.someday.titleText, todos: todos.filter(\.someday)),
                ].filter { !$0.todos.isEmpty }
            }
            let title = key == .all ? String(localized: "Open") : key.title(projects: titles)
            return [TodoSection(id: "\(key)", title: title, isOverdue: key == .range(.overdue), todos: todos)]
        }
    }
}

/// How the list on screen is arranged: todos by date, project, … or one project; notes by date or title, or one folder.
struct MenuBarListOptions: View {
    static let groupingKey = "menuBar.grouping"

    @Bindable var state: MenuBarState
    @AppStorage(groupingKey) private var grouping = TodoViewOptions.Grouping.date
    @AppStorage("noteSort") private var sort = NoteSort.edited
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt == nil }) private var folders: [FolderItem]

    var body: some View {
        Menu("List Options", systemImage: "line.3.horizontal.decrease") {
            switch state.tab {
            case .todos:
                Picker("Group By", selection: $grouping) {
                    ForEach([TodoViewOptions.Grouping.date, .project, .priority, .status, .none], id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                if !projects.isEmpty {
                    Picker("Project", selection: $state.project) {
                        Text("All Projects").tag(String?.none)
                        ForEach(projects.sortedByOrder()) { Text($0.title.orUntitled(String(localized: "Untitled Project"))).tag(Optional($0.recordID)) }
                    }
                    .pickerStyle(.menu)
                }
            case .notes:
                Picker("Sort By", selection: $sort) {
                    ForEach(NoteSort.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                if !folders.isEmpty {
                    Picker("Folder", selection: $state.folder) {
                        Text("All Notes").tag(String?.none)
                        ForEach(folders.sortedByOrder()) { Text($0.name.orUntitled(String(localized: "Untitled Folder"))).tag(Optional($0.recordID)) }
                    }
                    .pickerStyle(.menu)
                }
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(state.tab == .todos ? "Group todos, or show one project" : "Sort notes, or show one folder")
    }
}

/// "Work ✕" over a list narrowed to one project or folder.
struct MenuBarScopeBar: View {
    @Bindable var state: MenuBarState
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt == nil }) private var folders: [FolderItem]

    var body: some View {
        let id = state.tab == .todos ? state.project : state.folder
        // Zero height keeps the view in place, to notice a project or folder being deleted.
        VStack(spacing: 0) {
            if id != nil {
                HStack(spacing: 6) {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(title).fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Show All", systemImage: "xmark.circle.fill") { clear() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Show everything")
                }
                .font(.callout)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.tint.opacity(0.1))
            }
        }
        .onChange(of: projects.map(\.recordID)) { _, ids in if let id = state.project, !ids.contains(id) { state.project = nil } }
        .onChange(of: folders.map(\.recordID)) { _, ids in if let id = state.folder, !ids.contains(id) { state.folder = nil } }
    }

    private var title: String {
        switch state.tab {
        case .todos: (projects.first { $0.recordID == state.project }?.title ?? "").orUntitled(String(localized: "Untitled Project"))
        case .notes: (folders.first { $0.recordID == state.folder }?.name ?? "").orUntitled(String(localized: "Untitled Folder"))
        }
    }

    private func clear() {
        switch state.tab {
        case .todos: state.project = nil
        case .notes: state.folder = nil
        }
    }
}
