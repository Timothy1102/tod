import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

extension AppModel {
    @discardableResult
    func createArea(named name: String) -> String? {
        do {
            let a = Area(name: name, order: try store.orderAfterLast(AreaItem.self, key: \.order))
            try store.save(a)
            return a.id
        } catch {
            report(error)
            return nil
        }
    }

    func move(project id: String, toArea area: String?) {
        update(Project.self, id: id) { $0.area = area }
    }
}

extension PromptState {
    func newProject(_ model: AppModel, _ shell: ShellState, area: String? = nil) {
        name = NamePrompt(title: "New Project", confirm: "Create") { name in
            guard let id = model.createProject(named: name, area: area) else { return }
            #if os(macOS)
            shell.show(.project(id))
            #endif
        }
    }

    /// - Parameter project: a project to put in the new area.
    func newArea(_ model: AppModel, containing project: String? = nil) {
        name = NamePrompt(title: "New Area", confirm: "Create") { name in
            guard let id = model.createArea(named: name) else { return }
            if let project { model.move(project: project, toArea: id) }
        }
    }

    func deleteArea(_ area: AreaItem, _ model: AppModel, _ shell: ShellState) {
        let id = area.recordID
        confirm = ConfirmPrompt(
            title: String(localized: "Delete “\(area.name.orUntitled(String(localized: "Untitled Area")))”?"),
            message: String(localized: "Its projects stay and are listed without an area. You can restore the area from Recently Deleted.")
        ) {
            if shell.selection == .area(id) { shell.selection = .smart(.anytime) }
            model.perform { try model.store.trashArea(id: id) }
        }
    }
}

/// "Move to Area": every area, none, or a new one.
struct MoveToAreaMenu: View {
    let project: ProjectItem
    let areas: [AreaItem]
    @Environment(AppModel.self) private var model
    @Environment(PromptState.self) private var prompts

    var body: some View {
        let id = project.recordID
        Menu("Move to Area", systemImage: "square.grid.2x2") {
            ForEach(areas.sortedByOrder()) { area in
                Toggle(area.name.orUntitled(String(localized: "Untitled Area")), isOn: Binding(
                    get: { project.areaID == area.recordID },
                    set: { model.move(project: id, toArea: $0 ? area.recordID : nil) }
                ))
            }
            if project.areaID != nil {
                Button("No Area") { model.move(project: id, toArea: nil) }
            }
            Divider()
            Button("New Area…", systemImage: "plus") { prompts.newArea(model, containing: id) }
        }
    }
}

/// An area: its projects, each with its open todos.
struct AreaContent: View {
    let areaID: String
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(PromptState.self) private var prompts
    @Query private var areas: [AreaItem]
    @Query private var projects: [ProjectItem]
    @Query(filter: #Predicate<TodoItem> { $0.deletedAt == nil }) private var todos: [TodoItem]

    init(areaID: String) {
        self.areaID = areaID
        _areas = Query(filter: #Predicate<AreaItem> { $0.recordID == areaID })
        _projects = Query(filter: #Predicate<ProjectItem> { $0.areaID == areaID && $0.deletedAt == nil })
    }

    var body: some View {
        let today = LocalDate.today()
        let byProject = Dictionary(grouping: todos.filter { $0.parentID == nil }, by: \.projectID)
        let progress = SubtaskProgress(todos)
        ItemList {
            ForEach(projects.sortedByOrder()) { project in
                let mine = byProject[project.recordID] ?? []
                let open = mine.filter { $0.isOpen || model.lingering.contains($0.recordID) }.sortedByOrder()
                Section {
                    ForEach(open) { TodoLinkRow(todo: $0, projectTitle: nil, today: today, subtasks: progress[$0.recordID]) }
                    if open.isEmpty {
                        Text(mine.isEmpty ? "No todos yet" : "Everything is done").foregroundStyle(.secondary)
                    }
                } header: {
                    header(project, done: mine.count { !$0.isOpen }, total: mine.count)
                }
            }
        }
        .overlay {
            if projects.isEmpty {
                ContentUnavailableView("No projects in this area", systemImage: "square.grid.2x2",
                                       description: Text("Add one with +, or move a project here from its menu."))
            }
        }
        .navigationTitle(areas.first?.name.orUntitled(String(localized: "Untitled Area")) ?? "")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Project", systemImage: "plus") { prompts.newProject(model, shell, area: areaID) }
            }
        }
        .animation(.snappy(duration: 0.25), value: todos.filter(\.isOpen).map(\.recordID))
    }

    /// The project's name, which opens it.
    private func header(_ project: ProjectItem, done: Int, total: Int) -> some View {
        let label = HStack(spacing: 6) {
            ProgressRing(done: done, total: total)
            Text(project.title.orUntitled(String(localized: "Untitled Project")))
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        #if os(macOS)
        return Button { shell.show(.project(project.recordID)) } label: { label }.buttonStyle(.plain)
        #else
        return NavigationLink(value: Route.list(.project(project.recordID))) { label }.buttonStyle(.plain)
        #endif
    }
}
