import Foundation
import NotebookCore
import NotebookData
import SwiftUI

// Changing todos from menus, by dragging or several at once. Every change can be undone with ⌘Z.

extension AppModel {
    /// Runs an edit of one todo so that Undo puts back what it changed.
    private func undoable(_ id: String, _ name: String, _ undoManager: UndoManager?, _ edit: () throws -> Void) {
        let before = try? store.record(Todo.self, id: id)
        perform(edit)
        guard let before, let after = try? store.record(Todo.self, id: id), after != before else { return }
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.toast = nil
                // Undoing registers the way forward again.
                model.undoable(id, name, undoManager) {
                    try model.store.update(Todo.self, id: id) { t in
                        t.status = before.status
                        t.completed = before.completed
                        t.priority = before.priority
                        t.project = before.project
                        t.start = before.start
                        t.someday = before.someday
                        t.deadline = before.deadline
                        t.order = before.order
                        t.tags = before.tags
                        t.section = before.section
                    }
                }
            }
        }
        undoManager?.setActionName(name)
    }

    /// Changes todos so that one Undo puts them all back.
    func edit(_ ids: [String], _ name: String, _ undoManager: UndoManager?, _ change: (inout Todo) -> Void) {
        for id in ids {
            undoable(id, name, undoManager) { try store.update(Todo.self, id: id, change) }
        }
    }

    /// Several at once; completing them shows one message.
    func setStatus(_ ids: [String], _ status: TodoStatus, undoManager: UndoManager?) {
        guard ids.count > 1, status == .done else { return ids.forEach { setStatus($0, status, undoManager: undoManager) } }
        complete(ids.filter { (try? store.record(Todo.self, id: $0))?.status != .done }, undoManager: undoManager)
    }

    /// Sets "when": a day (keeping the time of day it had), Someday, or nothing.
    func schedule(_ ids: [String], _ when: ScheduleChoice, undoManager: UndoManager? = nil) {
        edit(ids, String(localized: "Change Date"), undoManager) { t in
            switch when {
            case .day(let day):
                t.start = PlanDate(day, time: t.start?.time)
                t.someday = false
            case .someday:
                t.start = nil
                t.someday = true
            case .clear:
                t.start = nil
                t.someday = false
            }
        }
    }

    /// "Move All to Today": what is overdue is due today, and planned for today if it was planned before.
    func moveToToday(_ ids: [String], undoManager: UndoManager?) {
        let today = LocalDate.today()
        let before = ids.compactMap { try? store.record(Todo.self, id: $0) }
        edit(ids, String(localized: "Move to Today"), undoManager) { t in
            if let d = t.deadline, d.day < today { t.deadline = PlanDate(today, time: d.time) }
            if let s = t.start, s.day < today { t.start = PlanDate(today, time: s.time) }
        }
        show(Toast(symbol: "star.fill", text: String(localized: "Moved \(before.count) todos to today")) { [weak self] _ in
            for old in before { self?.update(Todo.self, id: old.id) { $0.start = old.start; $0.deadline = old.deadline } }
        })
    }

    /// Adds the tag to all of them, or takes it away if they all have it.
    func toggleTag(_ tag: String, on ids: [String], undoManager: UndoManager?) {
        let key = tag.lowercased()
        let all = ids.allSatisfy { id in (try? store.record(Todo.self, id: id))?.tags.contains { $0.lowercased() == key } == true }
        edit(ids, String(localized: "Change Tags"), undoManager) { t in
            t.tags = all ? t.tags.filter { $0.lowercased() != key } : TagList.normalized(t.tags + [tag])
        }
    }

    /// Completing goes the same way as the checkbox: the message with Undo, repeats, linked checklist lines.
    func setStatus(_ id: String, _ status: TodoStatus, undoManager: UndoManager?) {
        guard let todo = try? store.record(Todo.self, id: id), todo.status != status else { return }
        if status == .done {
            complete([id], undoManager: undoManager)
            return
        }
        undoable(id, String(localized: "Change Status"), undoManager) {
            try store.update(Todo.self, id: id) { $0.setStatus(status) }
        }
        stopLingering(id)
    }

    /// Puts a card into a column of a board.
    ///
    /// - Parameter index: its place among `others`, the column's other open cards; nil leaves the order alone.
    /// - Parameter also: what else the place asks for (the board's section).
    func moveCard(_ id: String, to group: TodoGroupKey, at index: Int?, among others: [String], undoManager: UndoManager?,
                  also: (inout Todo) -> Void = { _ in }) {
        guard let todo = try? store.record(Todo.self, id: id) else { return }
        if group == .status(.done) {
            guard todo.status.isOpen else { return edit([id], String(localized: "Move Todo"), undoManager, also) }
            // One Undo, from the message or ⌘Z, both reopens it and takes it back to its section.
            let section = todo.section
            update(Todo.self, id: id, also)
            complete([id], lingers: false, undoManager: undoManager) { model in
                model.update(Todo.self, id: id) { $0.section = section }
            }
            return
        }
        undoable(id, String(localized: "Move Todo"), undoManager) {
            try store.place(id, at: index, among: others) {
                group.apply(to: &$0)
                also(&$0)
            }
        }
        if case .status = group { stopLingering(id) }
    }

    /// Puts todos into a board section; nil is "Other".
    func move(_ ids: [String], toSection section: String?, undoManager: UndoManager?) {
        edit(ids, String(localized: "Move to Section"), undoManager) { $0.section = section }
    }

    /// Moves a section to Recently Deleted. Its todos show under "Other", and go back if it is restored.
    func deleteSection(_ id: String, undoManager: UndoManager?) {
        guard let section = try? store.record(BoardSection.self, id: id) else { return }
        perform { try store.trash(BoardSection.self, id: id) }
        let restore: @MainActor (AppModel) -> Void = { model in
            model.perform { try model.store.restore(BoardSection.self, id: id) }
        }
        show(Toast(symbol: "trash", text: String(localized: "Deleted section “\(section.name)”")) { [weak self] _ in
            if let self { restore(self) }
        })
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.toast = nil
                restore(model)
            }
        }
        undoManager?.setActionName(String(localized: "Delete Section"))
    }

    /// Moves the start date to a day, keeping the time of day; nil clears it.
    func moveStart(_ id: String, to day: LocalDate?, undoManager: UndoManager?) {
        undoable(id, String(localized: "Change Date"), undoManager) {
            try store.update(Todo.self, id: id) { t in
                t.start = day.map { PlanDate($0, time: t.start?.time) }
                t.someday = false
            }
        }
    }

    func moveDeadline(_ ids: [String], to day: LocalDate?, undoManager: UndoManager?) {
        for id in ids { moveDeadline(id, to: day, undoManager: undoManager) }
    }

    /// A second todo like this one, highlighted, or open if the first is.
    func duplicateTodo(_ id: String, shell: ShellState, undoManager: UndoManager?) {
        perform {
            guard let copy = try store.duplicateTodo(id: id) else { return }
            #if os(macOS)
            if shell.openItem == .todo(id) { shell.open(.todo(copy.id)) } else { shell.listSelection = [.todo(copy.id)] }
            #endif
            show(Toast(symbol: "plus.square.on.square", text: String(localized: "Duplicated “\(copy.title.orUntitled())”")) { [weak self] shell in
                shell.close([.todo(copy.id)])
                self?.perform { try self?.store.trashTodo(id: copy.id) }
            })
            undoManager?.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated { model.trashTodo(copy.id, undoManager: undoManager) }
            }
            undoManager?.setActionName(String(localized: "Duplicate Todo"))
        }
    }

    /// Moves the deadline to a day, keeping the time of day; nil removes it.
    func moveDeadline(_ id: String, to day: LocalDate?, undoManager: UndoManager?) {
        undoable(id, String(localized: "Change Deadline"), undoManager) {
            try store.update(Todo.self, id: id) { t in t.deadline = day.map { PlanDate($0, time: t.deadline?.time) } }
        }
    }
}

/// To Do · In Progress · Done · Cancelled.
struct StatusMenuItems: View {
    let current: TodoStatus?
    let choose: (TodoStatus) -> Void

    var body: some View {
        ForEach([TodoStatus.todo, .inProgress, .done, .cancelled], id: \.self) { status in
            Toggle(isOn: Binding(get: { current == status }, set: { _ in choose(status) })) {
                Label(status.label, systemImage: status.symbol)
            }
        }
    }
}
