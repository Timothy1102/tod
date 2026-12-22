import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// What the list, the board and the calendar show: the same todos, arranged once.
struct TodoScreenData {
    let selection: ListSelection
    let options: TodoViewOptions
    let todos: TodoArrangement
    /// Live projects in sidebar order.
    let projects: [ProjectItem]
    let projectTitles: [String: String]
    let subtasks: SubtaskProgress
    let usualSort: FilterSort
    /// The saved filter shows completed todos too.
    let filterIncludesCompleted: Bool
    let today: LocalDate

    var grouping: TodoViewOptions.Grouping { options.grouping(in: selection) }

    /// In the order you give it by dragging.
    var isManual: Bool { (options.sort ?? usualSort) == .manual }

    var projectID: String? {
        if case .project(let id) = selection { id } else { nil }
    }

    /// Projects of the area being shown.
    var areaProjects: [ProjectItem] {
        guard case .area(let id) = selection else { return [] }
        return projects.filter { $0.areaID == id && $0.isOpen }
    }

    /// The todo's project, where that is not already clear from the list.
    func projectTitle(_ todo: TodoItem) -> String? {
        projectID == nil ? todo.projectID.flatMap { projectTitles[$0] } : nil
    }

    /// Lets a todo added here pass the quick filters, so it doesn't vanish at once.
    func fitQuickFilters(_ todo: inout Todo) {
        if options.isFiltering { options.filter.prefill(&todo, today: today) }
    }
}

/// A smart list, project, area or saved filter, as a list, a board or a calendar.
struct TodoScreen: View {
    let selection: ListSelection
    /// The iPhone Today screen also shows pinned notes.
    var showsPinnedNotes = false

    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(PromptState.self) private var prompts
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID == nil })
    private var todos: [TodoItem]
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil && $0.parentID != nil })
    private var subtasks: [TodoItem]
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]
    @Query private var filterItems: [FilterItem]
    @Query private var areas: [AreaItem]
    @State private var showsProjectDetails = false

    init(selection: ListSelection, showsPinnedNotes: Bool = false) {
        self.selection = selection
        self.showsPinnedNotes = showsPinnedNotes
        let filterID = if case .filter(let id) = selection { id } else { "" }
        let areaID = if case .area(let id) = selection { id } else { "" }
        _filterItems = Query(filter: #Predicate<FilterItem> { $0.recordID == filterID && $0.deletedAt == nil })
        _areas = Query(filter: #Predicate<AreaItem> { $0.recordID == areaID })
    }

    var body: some View {
        let data = arrange()
        ZStack {
            switch data.options.layout {
            case .list:
                TodoListContent(data: data, allTodos: todos, showsPinnedNotes: showsPinnedNotes).transition(.opacity)
            case .board:
                BoardView(data: data).transition(.opacity)
            case .calendar:
                TodoCalendarView(data: data).transition(.opacity)
            }
        }
        // A list brings its own background; boards and calendars lie on the canvas.
        .background(data.options.layout == .list ? .clear : model.appearance.surfaces.canvas, ignoresSafeAreaEdges: .all)
        .safeAreaBar(edge: .top, spacing: 0) {
            if data.options.isFiltering {
                ActiveFilterBar(options: model.views.binding(selection))
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: data.options.layout)
        .animation(.snappy(duration: 0.2), value: data.options.isFiltering)
        .navigationTitle(title)
        .navigationSubtitle(subtitle(data))
        .toolbar { toolbar(data) }
        #if os(iOS)
        // Its subtitle says how far a project is; boards and calendars need the room.
        .navigationBarTitleDisplayMode(isProject || data.options.layout != .list ? .inline : .automatic)
        #endif
    }

    @ToolbarContentBuilder
    private func toolbar(_ data: TodoScreenData) -> some ToolbarContent {
        if case .project(let id) = selection {
            ToolbarItem(placement: .primaryAction) {
                Button("Project Details", systemImage: "info.circle") { showsProjectDetails = true }
                    .help("Name, notes, deadline and area")
                    .popover(isPresented: $showsProjectDetails, arrowEdge: .bottom) { ProjectDetails(projectID: id) }
            }
        }
        if case .area(let id) = selection {
            ToolbarItem(placement: .primaryAction) {
                Button("New Project", systemImage: "plus") { prompts.newProject(model, shell, area: id) }
            }
        }
        if let filter = filterItems.first?.saved {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit Filter", systemImage: "slider.horizontal.3") { prompts.editFilter(filter) }
                    .help("Change what this filter shows")
            }
        }
        if selection.layouts.count > 1 {
            ToolbarItem(placement: .primaryAction) {
                ViewOptionsButton(selection: selection, usualSort: data.usualSort)
            }
        }
    }

    private func arrange() -> TodoScreenData {
        let options = model.views[selection]
        let filter = filterItems.first?.saved
        let today = LocalDate.today()
        let scope: TodoScope? = switch selection {
        case .smart(let list): .smart(list)
        case .project(let id): .project(id)
        case .area(let id): .area(id)
        case .filter: filter.map { .filter($0) }
        default: nil
        }
        return TodoScreenData(
            selection: selection, options: options,
            todos: TodoArrangement(scope == nil ? [] : todos, scope: scope ?? .smart(.inbox), options: options, projects: projects,
                                   today: today, lingering: model.lingering),
            projects: projects.sortedByOrder(),
            projectTitles: Dictionary(projects.map { ($0.recordID, $0.title) }, uniquingKeysWith: { a, _ in a }),
            subtasks: SubtaskProgress(subtasks), usualSort: selection.usualSort(filter: filter),
            filterIncludesCompleted: filter?.filter.includesCompleted ?? false, today: today)
    }

    private var isProject: Bool {
        if case .project = selection { true } else { false }
    }

    private var title: String {
        switch selection {
        case .smart(let list): list.titleText
        case .project(let id): projects.first { $0.recordID == id }?.title.orUntitled(String(localized: "Untitled Project")) ?? ""
        case .filter: filterItems.first?.name.orUntitled(String(localized: "Untitled Filter")) ?? ""
        case .area: areas.first?.name.orUntitled(String(localized: "Untitled Area")) ?? ""
        default: ""
        }
    }

    /// Today says which day it is, a project how far it is and when it is due.
    private func subtitle(_ data: TodoScreenData) -> String {
        if selection == .smart(.today) { return data.today.startOfDay().formatted(.dateTime.weekday(.wide).day().month(.wide)) }
        guard case .project(let id) = selection, let project = projects.first(where: { $0.recordID == id }) else { return "" }
        let mine = todos.filter { $0.projectID == id }
        var parts: [String] = []
        if !mine.isEmpty { parts.append(String(localized: "\(mine.count { !$0.isOpen }) of \(mine.count) done")) }
        // Over the list there is a red line for a deadline that has passed.
        let isOverdue = project.isOverdue(today: data.today)
        if let deadline = project.deadlineDate, project.isOpen, !isOverdue || data.options.layout != .list {
            parts.append(isOverdue ? String(localized: "Was due \(deadline.displayText)") : String(localized: "Due \(deadline.displayText)"))
        }
        return parts.joined(separator: " · ")
    }
}

/// The project's fields in a popover, and the ways to finish it.
private struct ProjectDetails: View {
    let projectID: String
    @Environment(\.dismiss) private var dismiss
    @Query private var items: [ProjectItem]

    init(projectID: String) {
        self.projectID = projectID
        _items = Query(filter: #Predicate<ProjectItem> { $0.recordID == projectID })
    }

    var body: some View {
        #if os(macOS)
        form
            .formStyle(.grouped)
            .frame(width: 360)
            .frame(minHeight: 200, maxHeight: 480)
            .fixedSize(horizontal: false, vertical: true)
        #else
        SheetFrame(title: "Project Details") { form }
        #endif
    }

    private var form: some View {
        CardForm {
            ProjectFields(projectID: projectID)
            if let project = items.first {
                Section {
                    // The question it may ask is the window's, so this closes first.
                    CloseProjectItems(project: project, willClose: { dismiss() })
                }
                #if os(macOS)
                .buttonStyle(.borderless)
                #endif
            }
        }
    }
}

#if os(iOS)
/// A half-height sheet with a title and Done.
struct SheetFrame<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationCompactAdaptation(.sheet)
    }
}
#endif
