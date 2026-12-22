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
