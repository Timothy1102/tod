import Foundation
import NotebookCore
import NotebookData
import SwiftUI

// Moving todos between columns and days, and changing their status. Every change can be undone with ⌘Z.

extension AppModel {
    /// Runs an edit of one todo so that Undo puts back what it changed.
    private func undoable(_ id: String, _ name: String, _ undoManager: UndoManager?, _ edit: () throws -> Void) {
        let before = try? store.record(Todo.self, id: id)
        perform(edit)
        guard let before, let after = try? store.record(Todo.self, id: id), after != before else { return }
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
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
                    }
                }
            }
        }
        undoManager?.setActionName(name)
    }

    /// Completing goes the same way as the checkbox: the message with Undo, repeats, linked checklist lines.
    func setStatus(_ id: String, _ status: TodoStatus, undoManager: UndoManager?) {
        guard let todo = try? store.record(Todo.self, id: id), todo.status != status else { return }
        if status == .done {
            complete(id, title: todo.title, undoManager: undoManager)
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
    func moveCard(_ id: String, to group: TodoGroupKey, at index: Int?, among others: [String], undoManager: UndoManager?) {
        guard let todo = try? store.record(Todo.self, id: id) else { return }
        if group == .status(.done) {
            if todo.status.isOpen { complete(id, title: todo.title, lingers: false, undoManager: undoManager) }
            return
        }
        undoable(id, String(localized: "Move Todo"), undoManager) {
            try store.place(id, at: index, among: others) { group.apply(to: &$0) }
        }
        if case .status = group { stopLingering(id) }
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
