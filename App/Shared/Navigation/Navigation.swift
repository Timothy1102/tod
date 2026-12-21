import NotebookCore
import NotebookData
import NotebookEditor
import SwiftUI

/// What the sidebar (Mac) or a home screen (iPhone) points at.
enum ListSelection: Hashable {
    case smart(SmartList)
    case allNotes
    case folder(String)
    case project(String)
    case tag(String)
    case trash

    /// New todos created while this list is shown land in it.
    var showsTodos: Bool {
        switch self {
        case .smart, .project: true
        default: false
        }
    }

    var showsNotes: Bool {
        switch self {
        case .allNotes, .folder: true
        default: false
        }
    }
}

/// The record shown in the detail column (Mac) or pushed screen (iPhone).
enum DetailItem: Hashable {
    case note(String)
    case todo(String)
}

/// iPhone navigation stack entries.
enum Route: Hashable {
    case list(ListSelection)
    case item(DetailItem)
}

enum PhoneTab: Hashable {
    case today, notes, todos, search
}

/// Navigation state for one window.
@MainActor
@Observable
final class ShellState {
    // Mac
    var selection: ListSelection? = .smart(.today)
    var detail: DetailItem?
    var searchText = ""

    // iPhone
    var tab: PhoneTab = .today
    var paths: [PhoneTab: [Route]] = [:]
    var isQuickAddPresented = false

    /// Bumped to move keyboard focus to the "New todo" field of the visible todo list.
    var focusNewTodo = 0

    func path(_ tab: PhoneTab) -> Binding<[Route]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }

    /// Opens a record: in the detail column on the Mac, pushed onto the current tab on iPhone.
    func open(_ item: DetailItem) {
        #if os(macOS)
        detail = item
        #else
        paths[tab, default: []].append(.item(item))
        #endif
    }
}

extension FocusedValues {
    @Entry var shell: ShellState?
    @Entry var appModel: AppModel?
    /// The note editor in the focused window, for the Format menu.
    @Entry var editor: EditorController?
}

// MARK: - Creating records in context

extension AppModel {
    /// A new empty note in the folder (or with the tag) being shown. Returns its ID.
    @discardableResult
    func createNote(in context: ListSelection?, title: String = "") -> String? {
        var note = Note(title: title)
        switch context {
        case .folder(let id): note.folder = id
        case .tag(let tag): note.tags = [tag]
        default: break
        }
        do {
            try store.save(note)
            return note.id
        } catch {
            report(error)
            return nil
        }
    }

    /// A new todo placed in the list being shown (Today gets today's date, a project gets the project, …).
    @discardableResult
    func createTodo(title: String, in context: ListSelection?) -> String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        do {
            var todo = Todo(title: title, order: try store.orderAfterLast(TodoItem.self, key: \.order))
            switch context {
            case .smart(.today): todo.start = PlanDate(.today())
            case .smart(.someday): todo.someday = true
            case .project(let id): todo.project = id
            case .tag(let tag): todo.tags = [tag]
            default: break
            }
            try store.save(todo)
            return todo.id
        } catch {
            report(error)
            return nil
        }
    }

    func createFolder(named name: String, parent: String?) {
        perform { try store.save(Folder(name: name, parent: parent, order: try store.orderAfterLast(FolderItem.self, key: \.order))) }
    }

    @discardableResult
    func createProject(named name: String) -> String? {
        do {
            let p = Project(title: name, order: try store.orderAfterLast(ProjectItem.self, key: \.order))
            try store.save(p)
            return p.id
        } catch {
            report(error)
            return nil
        }
    }

    /// Runs an index edit, showing a failure instead of throwing it at a view.
    func perform(_ edit: () throws -> Void) {
        do { try edit() } catch { report(error) }
    }

    func update<R: NotebookRecord>(_ type: R.Type, id: String, _ mutate: (inout R) -> Void) {
        perform { try store.update(type, id: id, mutate) }
    }

    func setTodoDone(_ id: String, _ done: Bool) {
        update(Todo.self, id: id) { $0.setStatus(done ? .done : .todo) }
    }
}
