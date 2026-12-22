import Foundation
import NotebookCore
import SwiftData

// Repeating todos, areas, saved filters and settings (Phase 10).

extension IndexStore {
    // MARK: Repeating todos

    /// After a local edit: completing (or cancelling) a repeating todo makes the next occurrence, and
    /// reopening it takes that one away again, unless it has been worked on.
    ///
    /// The completed todo stays as it is, in the Logbook. Every way of completing a todo ends up in `save`,
    /// so this covers lists, notifications, widgets, Shortcuts, checklist lines and Apple Reminders.
    /// Changes arriving by sync don't: the device that completed the todo also wrote the next one.
    func continueSeries(before: Todo, after todo: Todo, now: Date) throws {
        guard !isClosingProject, todo.parent == nil, !todo.isDeleted, before.status.isOpen != todo.status.isOpen else { return }
        if !todo.status.isOpen {
            guard let next = todo.nextOccurrence(completedOn: .today(now: now), now: now) else { return }
            // Already made, by this device or another one.
            if let existing = try record(Todo.self, id: next.id), !existing.isDeleted { return }
            try save(next, now: now)
            let subtasks = try subtaskIDs(of: todo.id).compactMap { try record(Todo.self, id: $0) }
            for sub in Todo.nextSubtasks(subtasks, parent: next.id, now: now) { try save(sub, now: now) }
        } else if let next = try nextOccurrence(after: todo.id), next.status.isOpen, next.updated == next.created {
            try trashTodo(id: next.id, now: now)
        }
    }

    /// The live todo that followed a completed occurrence.
    public func nextOccurrence(after id: String) throws -> Todo? {
        guard let next = try record(Todo.self, id: Todo.nextOccurrenceID(after: id)), !next.isDeleted else { return nil }
        return next
    }

    // MARK: Areas

    /// Moves an area to the trash. Its projects stay and are listed without an area; restoring the area
    /// brings them back under it.
    public func trashArea(id: String, now: Date = .now) throws {
        try trash(Area.self, id: id, now: now)
    }

    // MARK: Settings

    /// The settings that follow you to every device.
    public func settings() throws -> NotebookSettings? {
        try record(NotebookSettings.self, id: NotebookSettings.recordID)
    }

    public func updateSettings(now: Date = .now, _ mutate: (inout NotebookSettings) -> Void) throws {
        let current = try settings()
        var new = current ?? NotebookSettings(now: now)
        mutate(&new)
        guard new != current else { return }
        try save(new, now: now)
    }
}

extension TodoFilter {
    public func matches(_ t: TodoItem, areaOfProject: [String: String], today: LocalDate, lingering: Set<String> = []) -> Bool {
        matches(isOpen: t.isOpen || lingering.contains(t.recordID), tags: t.tagNames, priority: t.priority, project: t.projectID,
                area: t.projectID.flatMap { areaOfProject[$0] }, start: t.startDate, deadline: t.deadlineDate, today: today)
    }
}

extension SavedFilter {
    /// The filter's top-level todos in its order: open ones first, then completed ones, newest first.
    public func apply(to todos: [TodoItem], projects: [ProjectItem], today: LocalDate, lingering: Set<String> = []) -> [TodoItem] {
        let areas = Dictionary(projects.compactMap { p in p.areaID.map { (p.recordID, $0) } }, uniquingKeysWith: { a, _ in a })
        let mine = todos.filter {
            $0.deletedAt == nil && $0.parentID == nil && filter.matches($0, areaOfProject: areas, today: today, lingering: lingering)
        }
        let open = mine.filter { $0.isOpen || lingering.contains($0.recordID) }.sortedByOrder()
        let done = mine.filter { !$0.isOpen && !lingering.contains($0.recordID) }
            .sorted { ($0.completedAt ?? $0.updated) > ($1.completedAt ?? $1.updated) }
        return open.sorted(by: sort) + done
    }
}

extension Array where Element == TodoItem {
    /// In the given order. Ties keep the order they come in, and undated todos come last either way round.
    public func sorted(by sort: FilterSort, reversed: Bool = false) -> [TodoItem] {
        func stable<K>(_ key: (TodoItem) -> K, _ before: (K, K) -> Bool) -> [TodoItem] {
            let ordered = reversed ? { (a: K, b: K) in before(b, a) } : before
            return enumerated().map { (offset: $0.offset, key: key($0.element), todo: $0.element) }
                .sorted { ordered($0.key, $1.key) || (!ordered($1.key, $0.key) && $0.offset < $1.offset) }
                .map(\.todo)
        }
        switch sort {
        case .manual: return self
        case .date:
            let none = PlanDate(LocalDate(year: reversed ? 0 : 9999, month: 12, day: 31))
            return stable({ [$0.startDate, $0.deadlineDate].compactMap { $0 }.min() ?? none }, <)
        case .priority: return stable(\.priorityRank, >)
        case .title: return stable(\.title) { $0.localizedStandardCompare($1) == .orderedAscending }
        case .created: return stable(\.created, >)
        }
    }
}
