import TodCore
import TodData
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
        var implied = TodoFacts.Implied()
    }

    var body: some View {
        // Read here, so the list is up to date when the popup opens on a new day.
        let _ = state.opened
        let today = LocalDate.today()
        let arrangement = arrange(today)
        let titles = Dictionary(projects.map { ($0.recordID, $0.title) }, uniquingKeysWith: { a, _ in a })
        let progress = SubtaskProgress(subtasks)
        let row = { (todo: TodoItem, section: TodoSection?) in
            TodoLinkRow(todo: todo, projectTitle: state.project == nil && grouping != .project ? todo.projectID.flatMap { titles[$0] } : nil,
                        today: today, subtasks: progress[todo.recordID], implied: section?.implied ?? .init())
                .equatable()
        }
        let sections = sections(arrangement, titles: titles, today: today)
        ItemList(order: (sections.flatMap(\.todos) + (showsCompleted ? arrangement.completed : [])).map { .todo($0.recordID) }) {
            Section {
                NewTodoField(context: state.project.map { .project($0) } ?? .smart(.inbox))
                    .textFieldStyle(.plain)
            }
            ForEach(sections) { section in
                Section {
                    ForEach(section.todos) { row($0, section) }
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
                    if showsCompleted { ForEach(arrangement.completed) { row($0, nil) } }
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
                    TodoSection(id: "someday", title: SmartList.someday.titleText, todos: todos.filter(\.someday), implied: .init(someday: true)),
                ].filter { !$0.todos.isEmpty }
            }
            let title = key == .all ? String(localized: "Open") : key.title(projects: titles)
            let day: LocalDate? = switch key {
            case .range(.today): today
            case .range(.tomorrow): today.adding(days: 1)
            default: nil
            }
            return [TodoSection(id: "\(key)", title: title, isOverdue: key == .range(.overdue), todos: todos, implied: .init(day: day))]
        }
    }
}

/// Every todo in the popup as a board, the same one as in the main window.
struct MenuBarBoard: View {
    let state: MenuBarState
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID == nil }) private var todos: [TodoItem]
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID != nil }) private var subtasks: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @AppStorage(MenuBarListOptions.columnsKey) private var columns = TodoViewOptions.Grouping.status

    var body: some View {
        // Read here, so the board is up to date when the popup opens on a new day.
        let _ = state.opened
        BoardView(data: data)
            // Another project is another board: it starts at its first column.
            .id(state.project)
    }

    private var data: TodoScreenData {
        let today = LocalDate.today()
        var options = TodoViewOptions(layout: .board)
        options.boardGrouping = columns
        // Todos added to a board of everything go where the list's "New todo" field puts them.
        let selection = state.project.map { ListSelection.project($0) } ?? .smart(.inbox)
        return TodoScreenData(
            selection: selection, options: options,
            todos: TodoArrangement(todos, scope: state.project.map { .project($0) } ?? .all, options: options, projects: projects,
                                   today: today, lingering: model.lingering),
            projects: projects.sortedByOrder(),
            projectTitles: Dictionary(projects.map { ($0.recordID, $0.title) }, uniquingKeysWith: { a, _ in a }),
            subtasks: SubtaskProgress(subtasks), usualSort: .manual, filterIncludesCompleted: false, today: today)
    }
}

/// How the list on screen is arranged: todos by date, project, … or one project; notes by date or title, or one folder.
struct MenuBarListOptions: View {
    static let groupingKey = "menuBar.grouping"
    static let columnsKey = "menuBar.columns"

    @Bindable var state: MenuBarState
    @AppStorage(groupingKey) private var grouping = TodoViewOptions.Grouping.date
    @AppStorage(columnsKey) private var columns = TodoViewOptions.Grouping.status
    @AppStorage("noteSort") private var sort = NoteSort.edited
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @Query(filter: #Predicate<FolderItem> { $0.deletedAt == nil }) private var folders: [FolderItem]

    var body: some View {
        Menu("List Options", systemImage: "line.3.horizontal.decrease") {
            switch state.tab {
            case .todos:
                if state.layout == .board {
                    // One project can't be split by project.
                    let choices: [TodoViewOptions.Grouping] = state.project == nil ? [.status, .priority, .project] : [.status, .priority]
                    Picker("Columns", selection: Binding(get: { choices.contains(columns) ? columns : .status }, set: { columns = $0 })) {
                        ForEach(choices, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                } else {
                    Picker("Group By", selection: $grouping) {
                        ForEach([TodoViewOptions.Grouping.date, .project, .priority, .status, .none], id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
                if !projects.isEmpty {
                    Picker("Project", selection: $state.project) {
                        Text("All Projects").tag(String?.none)
                        ForEach(projects.offered(with: state.project)) { Text($0.displayTitle).tag(Optional($0.recordID)) }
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
