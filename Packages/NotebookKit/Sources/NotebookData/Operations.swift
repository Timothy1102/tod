import Foundation
import NotebookCore
import SwiftData

// Edits the UI makes that touch more than one field or more than one record.
// Everything goes through `save`, so each change is marked dirty and synced like any other edit.

/// A tag and how many live notes and todos use it.
public struct TagUsage: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var notes: Int
    public var todos: Int
    public var id: String { name.lowercased() }

    public init(name: String, notes: Int, todos: Int) {
        self.name = name
        self.notes = notes
        self.todos = todos
    }
}

extension IndexStore {
    /// Reads the current record, applies `mutate`, and saves only if something changed.
    ///
    /// Use this rather than saving a copy held by a view: it changes only the fields the closure
    /// touches, so a field another device changed in the meantime is not overwritten.
    @discardableResult
    public func update<R: NotebookRecord>(_ type: R.Type, id: String, now: Date = .now, _ mutate: (inout R) -> Void) throws -> R? {
        guard let current = try record(type, id: id) else { return nil }
        var r = current
        mutate(&r)
        guard r != current else { return current }
        try save(r, now: now)
        return r
    }

    // MARK: Board sections

    /// Adds a section below the others, above "Other".
    @discardableResult
    public func addSection(named name: String, now: Date = .now) throws -> BoardSection? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let section = BoardSection(name: name, order: try orderAfterLast(BoardSectionItem.self, key: \.order), now: now)
        try save(section, now: now)
        return section
    }

    /// Moves a section one place up (-1) or down (1), rewriting as few `order` keys as possible.
    public func moveSection(id: String, by step: Int, now: Date = .now) throws {
        let ids = try context.fetch(FetchDescriptor<BoardSectionItem>(predicate: #Predicate { $0.deletedAt == nil }))
            .sortedByOrder().map(\.recordID)
        guard let from = ids.firstIndex(of: id), ids.indices.contains(from + step) else { return }
        let (new, moved) = FractionalIndex.move(ids, fromOffsets: [from], toOffset: step > 0 ? from + step + 1 : from + step)
        var keys: [String] = []
        for i in new { keys.append(try record(BoardSection.self, id: i)?.order ?? FractionalIndex.first) }
        for (i, key) in FractionalIndex.rekey(keys, moved: moved) {
            try update(BoardSection.self, id: new[i], now: now) { $0.order = key }
        }
    }

    // MARK: Trash

    /// The record is in Recently Deleted.
    public func isTrashed(_ path: RecordPath) throws -> Bool {
        try entry(path)?.deletedAt != nil
    }

    /// Everything in Recently Deleted.
    public func trashedPaths() throws -> [RecordPath] {
        try context.fetch(FetchDescriptor<RecordEntry>(predicate: #Predicate { $0.deletedAt != nil })).map(\.path)
    }

    /// Restores several records, each with what it needs to be found again (a note's folders, a todo's project).
    /// - Returns: everything that came back, with the time it had been deleted, for `trashAgain`.
    @discardableResult
    public func restore(_ paths: [RecordPath], now: Date = .now) throws -> [RecordPath: Date] {
        let trashed = try context.fetch(FetchDescriptor<RecordEntry>(predicate: #Predicate { $0.deletedAt != nil }))
        let before = Dictionary(trashed.compactMap { e in e.deletedAt.map { (e.path, $0) } }, uniquingKeysWith: { a, _ in a })
        // One may have come back with another one before it.
        for path in paths where try isTrashed(path) {
            switch path.kind {
            case .note: try restoreNote(id: path.id, now: now)
            case .todo: try restoreTodo(id: path.id, now: now)
            default: try setDeleted(nil, path, now: now)
            }
        }
        return try before.filter { try !isTrashed($0.key) }
    }

    /// Undoes `restore`: the records are deleted again as of when they had been, so their 30 days don't start over.
    public func trashAgain(_ records: [RecordPath: Date], now: Date = .now) throws {
        for (path, date) in records { try setDeleted(date, path, now: now) }
    }

    private func setDeleted(_ date: Date?, _ path: RecordPath, now: Date) throws {
        func set<R: NotebookRecord>(_ type: R.Type) throws { try update(type, id: path.id, now: now) { $0.deleted = date } }
        switch path.kind {
        case .note: try set(Note.self)
        case .todo: try set(Todo.self)
        case .project: try set(Project.self)
        case .folder: try set(Folder.self)
        case .area: try set(Area.self)
        case .filter: try set(SavedFilter.self)
        case .section: try set(BoardSection.self)
        // Never deleted.
        case .settings, .key: break
        }
    }

    // MARK: Folders

    /// The folder and every folder nested in it.
    public func folderTree(_ id: String) throws -> Set<String> {
        let folders = try context.fetch(FetchDescriptor<FolderItem>(predicate: #Predicate { $0.deletedAt == nil }))
        var children: [String: [String]] = [:]
        for f in folders { if let p = f.parentID { children[p, default: []].append(f.recordID) } }
        var out: Set<String> = [id]
        var stack = [id]
        while let next = stack.popLast() {
            for c in children[next] ?? [] where out.insert(c).inserted { stack.append(c) }
        }
        return out
    }

    /// Live notes in the folder or any folder nested in it.
    public func noteIDs(inFolderTree id: String) throws -> [String] {
        let tree = try folderTree(id)
        return try context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.deletedAt == nil }))
            .filter { $0.folderID.map(tree.contains) ?? false }
            .map(\.recordID)
    }

    /// Moves the folder, its subfolders and their notes to the trash.
    public func trashFolder(id: String, now: Date = .now) throws {
        let notes = try noteIDs(inFolderTree: id)
        for noteID in notes { try trash(Note.self, id: noteID, now: now) }
        for folderID in try folderTree(id) { try trash(Folder.self, id: folderID, now: now) }
    }

    /// Restores a note, and the folders it sits in if they were trashed with it.
    public func restoreNote(id: String, now: Date = .now) throws {
        guard let note = try record(Note.self, id: id) else { return }
        var folderID = note.folder
        var seen = Set<String>()
        while let f = folderID, seen.insert(f).inserted, let folder = try record(Folder.self, id: f) {
            if folder.isDeleted { try restore(Folder.self, id: f, now: now) }
            folderID = folder.parent
        }
        try restore(Note.self, id: id, now: now)
    }

    /// Moves a folder under a new parent (nil = top level). Refuses to move a folder into itself.
    public func moveFolder(id: String, toParent parent: String?, now: Date = .now) throws {
        if let parent, try folderTree(id).contains(parent) { return }
        try update(Folder.self, id: id, now: now) { $0.parent = parent }
    }

    // MARK: Projects

    /// The project's todos that are not deleted; with `open`, only those still to do.
    public func todoCount(inProject id: String, open: Bool = false) throws -> Int {
        try context.fetchCount(FetchDescriptor<TodoItem>(predicate: #Predicate {
            $0.projectID == id && $0.deletedAt == nil && $0.parentID == nil && ($0.isOpen || !open)
        }))
    }

    /// Moves the project and its todos to the trash.
    public func trashProject(id: String, now: Date = .now) throws {
        let todos = try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.projectID == id && $0.deletedAt == nil }))
        for t in todos.map(\.recordID) { try trash(Todo.self, id: t, now: now) }
        try trash(Project.self, id: id, now: now)
    }

    /// Completes (`.done`) or archives (`.cancelled`) a project. Its open todos are closed the same way and at the
    /// same moment, which is how `reopenProject` knows them again. Repeating ones don't come back.
    public func closeProject(id: String, as status: TodoStatus, now: Date = .now) throws {
        guard !status.isOpen, let project = try record(Project.self, id: id), project.status.isOpen else { return }
        isClosingProject = true
        defer { isClosingProject = false }
        let todos = try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.projectID == id && $0.deletedAt == nil && $0.isOpen }))
        for t in todos.map(\.recordID) { try update(Todo.self, id: t, now: now) { $0.setStatus(status, now: now) } }
        try update(Project.self, id: id, now: now) { $0.setStatus(status, now: now) }
    }

    /// Opens a completed or archived project again, with the todos that were closed along with it.
    public func reopenProject(id: String, now: Date = .now) throws {
        guard let project = try record(Project.self, id: id), !project.status.isOpen else { return }
        isClosingProject = true
        defer { isClosingProject = false }
        if let closed = project.completed {
            let todos = try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.projectID == id && $0.deletedAt == nil && !$0.isOpen }))
            for t in todos where t.status == project.status && t.completedAt == closed {
                try update(Todo.self, id: t.recordID, now: now) { $0.setStatus(.todo) }
            }
        }
        try update(Project.self, id: id, now: now) { $0.setStatus(.todo) }
    }

    /// Restores a todo, its parent if it is a subtask of a trashed todo, and its project if that is in the trash.
    /// Restoring a todo also restores the subtasks that were trashed with it.
    public func restoreTodo(id: String, now: Date = .now) throws {
        guard let todo = try record(Todo.self, id: id) else { return }
        if let parent = todo.parent, let p = try record(Todo.self, id: parent), p.isDeleted {
            try restoreTodo(id: parent, now: now)
            // Not among those that came back with it, if it was deleted on its own before.
            if try isTrashed(todo.path) { try restore(Todo.self, id: id, now: now) }
            return
        }
        if let p = todo.project, let project = try record(Project.self, id: p), project.isDeleted {
            try restore(Project.self, id: p, now: now)
        }
        let trashedAt = todo.deleted
        try restore(Todo.self, id: id, now: now)
        for child in try subtaskIDs(of: id, includingDeleted: true) {
            if let c = try record(Todo.self, id: child), let d = c.deleted, let trashedAt, abs(d.timeIntervalSince(trashedAt)) < 2 {
                try restore(Todo.self, id: child, now: now)
            }
        }
    }

    // MARK: Todos and subtasks

    /// A todo's subtasks, in manual order.
    public func subtaskIDs(of id: String, includingDeleted: Bool = false) throws -> [String] {
        let d = FetchDescriptor<TodoItem>(predicate: #Predicate { $0.parentID == id })
        return try context.fetch(d).filter { includingDeleted || $0.deletedAt == nil }.sortedByOrder().map(\.recordID)
    }

    /// Moves a todo and its subtasks to the trash.
    public func trashTodo(id: String, now: Date = .now) throws {
        for child in try subtaskIDs(of: id) { try trash(Todo.self, id: child, now: now) }
        try trash(Todo.self, id: id, now: now)
    }

    /// A new open todo like this one, right after it, with its subtasks unchecked. Comments and the link to a note stay behind.
    @discardableResult
    public func duplicateTodo(id: String, now: Date = .now) throws -> Todo? {
        guard let original = try record(Todo.self, id: id) else { return nil }
        let ids = try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.deletedAt == nil && $0.parentID == nil })).sortedByOrder()
        // Two todos made on different devices can share a key; then there is no room between them.
        let next = ids.first { $0.order > original.order }?.order
        func copy(_ t: Todo, parent: String?, order: String) -> Todo {
            var c = Todo(title: t.title, parent: parent, order: order, now: now)
            c.body = t.body
            c.project = t.project
            c.priority = t.priority
            c.start = t.start
            c.deadline = t.deadline
            c.someday = t.someday
            c.tags = t.tags
            c.reminders = t.reminders
            c.recurrence = t.recurrence
            c.section = t.section
            return c
        }
        let new = copy(original, parent: original.parent, order: FractionalIndex.between(original.order, next))
        try save(new, now: now)
        for sub in try subtaskIDs(of: id) {
            if let s = try record(Todo.self, id: sub) { try save(copy(s, parent: new.id, order: s.order), now: now) }
        }
        return new
    }

    /// Adds a subtask at the end of the todo's checklist.
    @discardableResult
    public func addSubtask(to parent: String, title: String, now: Date = .now) throws -> Todo? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let p = try record(Todo.self, id: parent) else { return nil }
        let last = try subtaskIDs(of: parent).last.flatMap { try record(Todo.self, id: $0)?.order }
        var sub = Todo(title: title, parent: parent, order: last.map(FractionalIndex.after) ?? FractionalIndex.first, now: now)
        sub.project = p.project
        try save(sub, now: now)
        return sub
    }

    /// Rearranges a displayed list of todos (`List.onMove`), rewriting as few `order` keys as possible.
    public func moveTodos(_ displayed: [String], fromOffsets offsets: IndexSet, toOffset destination: Int, now: Date = .now) throws {
        let (ids, moved) = FractionalIndex.move(displayed, fromOffsets: offsets, toOffset: destination)
        var keys: [String] = []
        for id in ids { keys.append(try record(Todo.self, id: id)?.order ?? FractionalIndex.first) }
        for (i, key) in FractionalIndex.rekey(keys, moved: moved) {
            try update(Todo.self, id: ids[i], now: now) { $0.order = key }
        }
    }

    /// Open, live todos that have reminders (the input for the notification scheduler).
    public func todosWithReminders() throws -> [Todo] {
        let d = FetchDescriptor<TodoItem>(predicate: #Predicate { $0.hasReminders && $0.isOpen && $0.deletedAt == nil })
        return try context.fetch(d).compactMap { try record(Todo.self, id: $0.recordID) }
    }

    // MARK: Ordering

    /// An `order` key that puts a new item after every existing one in the list.
    public func orderAfterLast<T: PersistentModel>(_ type: T.Type, key: KeyPath<T, String>) throws -> String {
        let last = try context.fetch(FetchDescriptor<T>()).map { $0[keyPath: key] }.max()
        return last.map(FractionalIndex.after) ?? FractionalIndex.first
    }

    // MARK: Tags

    /// Every tag on a live note or todo, case-insensitively merged, sorted by name.
    public func tagUsage() throws -> [TagUsage] {
        var usage: [String: TagUsage] = [:]
        func add(_ tags: [String], note: Bool) {
            for t in tags {
                var u = usage[t.lowercased()] ?? TagUsage(name: t, notes: 0, todos: 0)
                if note { u.notes += 1 } else { u.todos += 1 }
                usage[t.lowercased()] = u
            }
        }
        let notes = FetchDescriptor<NoteItem>(predicate: #Predicate { $0.deletedAt == nil && $0.tagText != "" })
        for n in try context.fetch(notes) { add(n.tags, note: true) }
        for t in try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.deletedAt == nil })) { add(t.tags, note: false) }
        return usage.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Renames a tag on every note, todo and project (merging with an existing tag of the new name).
    @discardableResult
    public func renameTag(_ old: String, to new: String, now: Date = .now) throws -> Int {
        let name = new.trimmingCharacters(in: .whitespaces).trimmingPrefix("#").trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return 0 }
        return try rewriteTag(old, now: now) { tags, i in tags[i] = String(name) }
    }

    /// Removes a tag from every note, todo and project.
    @discardableResult
    public func removeTag(_ name: String, now: Date = .now) throws -> Int {
        try rewriteTag(name, now: now) { tags, i in tags.remove(at: i) }
    }

    private func rewriteTag(_ name: String, now: Date, _ change: (inout [String], Int) -> Void) throws -> Int {
        let key = name.lowercased()
        func edit(_ tags: inout [String]) -> Bool {
            guard let i = tags.firstIndex(where: { $0.lowercased() == key }) else { return false }
            change(&tags, i)
            tags = TagList.normalized(tags)
            return true
        }
        var count = 0
        let notes = try context.fetch(FetchDescriptor<NoteItem>()).filter { $0.tags.contains { $0.lowercased() == key } }.map(\.recordID)
        for id in notes { try update(Note.self, id: id, now: now) { if edit(&$0.tags) { count += 1 } } }
        let todos = try context.fetch(FetchDescriptor<TodoItem>()).filter { $0.tags.contains { $0.lowercased() == key } }.map(\.recordID)
        for id in todos { try update(Todo.self, id: id, now: now) { if edit(&$0.tags) { count += 1 } } }
        let projects = try context.fetch(FetchDescriptor<ProjectItem>()).filter { $0.tags.contains { $0.lowercased() == key } }.map(\.recordID)
        for id in projects { try update(Project.self, id: id, now: now) { if edit(&$0.tags) { count += 1 } } }
        return count
    }
}
