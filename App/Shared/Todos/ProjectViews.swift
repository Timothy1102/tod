import NotebookCore
import NotebookData
import SwiftData
import SwiftUI

/// Over a project's todos: its deadline if that has passed, and the start of its notes. The title and how far it is
/// are in the title bar, everything else in Project Details.
struct ProjectSummary: View {
    let today: LocalDate
    @Query private var items: [ProjectItem]
    @State private var showsAll = false

    init(projectID: String, today: LocalDate) {
        self.today = today
        _items = Query(filter: #Predicate<ProjectItem> { $0.recordID == projectID })
    }

    var body: some View {
        if let project = items.first {
            let notes = project.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !notes.isEmpty || project.isOverdue(today: today) || !project.isOpen {
                Section {
                    if !project.isOpen { ClosedProjectRow(project: project) }
                    if project.isOverdue(today: today), let deadline = project.deadlineDate {
                        Label("Was due \(deadline.displayText)", systemImage: "flag.fill").foregroundStyle(.red)
                    }
                    if !notes.isEmpty {
                        Text(notes)
                            .foregroundStyle(.secondary)
                            .lineLimit(showsAll ? nil : 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(.snappy(duration: 0.2)) { showsAll.toggle() } }
                            .help(showsAll ? "Show less" : "Show all of the notes")
                    }
                }
                .font(.callout)
            }
        }
    }
}

/// "Completed 20 Dec · Reopen".
private struct ClosedProjectRow: View {
    let project: ProjectItem
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        HStack {
            Label(project.closedText, systemImage: project.status == .done ? "checkmark.circle.fill" : "archivebox.fill")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Reopen") { model.reopenProject(project.recordID, undoManager: undoManager) }
                .buttonStyle(.borderless)
        }
    }
}

extension ProjectItem {
    /// "Completed 20 Dec", "Archived 20 Dec".
    var closedText: String {
        let date = PlanDate(LocalDate(completedAt ?? updated)).displayText
        return status == .done ? String(localized: "Completed \(date)") : String(localized: "Archived \(date)")
    }

    var displayTitle: String { title.orUntitled(String(localized: "Untitled Project")) }
}

extension AppModel {
    func reopenProject(_ id: String, undoManager: UndoManager?) {
        let status = (try? store.record(Project.self, id: id))?.status ?? .done
        perform { try store.reopenProject(id: id) }
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.closeProject(id, as: status, undoManager: undoManager) }
        }
        undoManager?.setActionName(String(localized: "Reopen Project"))
    }

    /// Completes (`.done`) or archives (`.cancelled`) a project, and its open todos with it.
    func closeProject(_ id: String, as status: TodoStatus, undoManager: UndoManager?) {
        guard let project = try? store.record(Project.self, id: id) else { return }
        let title = project.title.orUntitled(String(localized: "Untitled Project"))
        perform {
            try store.closeProject(id: id, as: status)
            show(Toast(symbol: status == .done ? "checkmark.circle.fill" : "archivebox",
                       text: status == .done ? String(localized: "Completed “\(title)”") : String(localized: "Archived “\(title)”")) { [weak self] _ in
                self?.perform { try self?.store.reopenProject(id: id) }
            })
        }
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.toast = nil
                model.reopenProject(id, undoManager: undoManager)
            }
        }
        undoManager?.setActionName(status == .done ? String(localized: "Complete Project") : String(localized: "Archive Project"))
    }
}

extension PromptState {
    /// Asks first when todos are still open: they are closed along with the project.
    func closeProject(_ id: String, title: String, as status: TodoStatus, _ model: AppModel, _ shell: ShellState, _ undoManager: UndoManager?) {
        let open = (try? model.store.todoCount(inProject: id, open: true)) ?? 0
        let close = {
            if shell.selection == .project(id) { shell.selection = .smart(.anytime) }
            model.closeProject(id, as: status, undoManager: undoManager)
        }
        guard open > 0 else { return close() }
        let isDone = status == .done
        confirm = ConfirmPrompt(
            title: isDone ? String(localized: "Complete “\(title)”?") : String(localized: "Archive “\(title)”?"),
            message: isDone
                ? String(localized: "\(open) open todos are marked as done too. You can reopen the project from the Logbook.")
                : String(localized: "\(open) open todos are cancelled too. You can reopen the project from the Logbook."),
            confirm: isDone ? "Complete Project" : "Archive Project", isDestructive: false, action: close)
    }

    func deleteProject(_ project: ProjectItem, _ model: AppModel, _ shell: ShellState) {
        let id = project.recordID, total = (try? model.store.todoCount(inProject: id)) ?? 0
        confirm = ConfirmPrompt(
            title: String(localized: "Delete “\(project.displayTitle)”?"),
            message: total == 0 ? String(localized: "The project moves to Recently Deleted.")
                : String(localized: "The project and its \(total) todos move to Recently Deleted.")
        ) {
            if shell.selection == .project(id) { shell.selection = .smart(.anytime) }
            model.perform { try model.store.trashProject(id: id) }
        }
    }
}

/// Complete, Archive or Reopen a project, for its menus.
struct CloseProjectItems: View {
    let project: ProjectItem
    var willClose: () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(PromptState.self) private var prompts
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        if project.isOpen {
            Button("Complete Project", systemImage: "checkmark.circle") { close(.done) }
            Button("Archive Project", systemImage: "archivebox") { close(.cancelled) }
        } else {
            Button("Reopen Project", systemImage: "arrow.uturn.backward") { willClose(); model.reopenProject(project.recordID, undoManager: undoManager) }
        }
    }

    private func close(_ status: TodoStatus) {
        let id = project.recordID, title = project.displayTitle
        willClose()
        // A popover has to be gone before the window can ask.
        Task { prompts.closeProject(id, title: title, as: status, model, shell, undoManager) }
    }
}

/// The completed and archived projects in the Logbook.
struct ClosedProjectsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(ShellState.self) private var shell
    @Environment(PromptState.self) private var prompts
    @Environment(\.undoManager) private var undoManager
    @Query(filter: #Predicate<ProjectItem> { $0.deletedAt == nil }) private var projects: [ProjectItem]

    var body: some View {
        let closed = projects.filter { !$0.isOpen }.sorted { ($0.completedAt ?? $0.updated) > ($1.completedAt ?? $1.updated) }
        if !closed.isEmpty {
            Section("Projects") {
                ForEach(closed) { project in
                    HStack {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.displayTitle)
                                Text(project.closedText).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: project.status == .done ? "checkmark.circle.fill" : "archivebox")
                                .foregroundStyle(project.status == .done ? model.appearance.accentColor : .secondary)
                        }
                        Spacer(minLength: 8)
                        Button("Reopen") { model.reopenProject(project.recordID, undoManager: undoManager) }
                            .buttonStyle(.borderless)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { shell.show(.project(project.recordID)) }
                    .accessibilityAction { shell.show(.project(project.recordID)) }
                    .contextMenu {
                        Button("Open", systemImage: "folder") { shell.show(.project(project.recordID)) }
                        CloseProjectItems(project: project)
                        Divider()
                        Button("Delete Project…", systemImage: "trash", role: .destructive) { prompts.deleteProject(project, model, shell) }
                    }
                    #if os(macOS)
                    .selectionDisabled()
                    #endif
                }
            }
        }
    }
}

/// The name, notes, deadline and area of a project.
struct ProjectFields: View {
    let projectID: String
    @Environment(AppModel.self) private var model
    @Query private var items: [ProjectItem]
    @Query(filter: #Predicate<AreaItem> { $0.deletedAt == nil }) private var areas: [AreaItem]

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
                if !areas.isEmpty {
                    Picker(selection: Binding(
                        // An area that was deleted counts as none.
                        get: { areas.contains { $0.recordID == project.areaID } ? project.areaID : nil },
                        set: { model.move(project: projectID, toArea: $0) }
                    )) {
                        Text("None").tag(String?.none)
                        ForEach(areas.sortedByOrder()) { Text($0.name.orUntitled(String(localized: "Untitled Area"))).tag(Optional($0.recordID)) }
                    } label: {
                        Label("Area", systemImage: "square.grid.2x2")
                    }
                }
            }
            .id(projectID)
        }
    }
}
