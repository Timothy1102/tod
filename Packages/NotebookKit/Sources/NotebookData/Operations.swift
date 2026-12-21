import Foundation
import NotebookCore
import SwiftData

// Edits the UI makes that touch more than one field or more than one record.
// Everything goes through `save`, so each change is marked dirty and synced like any other edit.

/// A tag and how many live notes and todos use it.
public struct TagUsage: Hashable, Sendable, Identifiable {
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

    /// Moves the project and its todos to the trash.
    public func trashProject(id: String, now: Date = .now) throws {
        let todos = try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.projectID == id && $0.deletedAt == nil }))
        for t in todos.map(\.recordID) { try trash(Todo.self, id: t, now: now) }
        try trash(Project.self, id: id, now: now)
    }

    /// Restores a todo, and its project if it is in the trash.
    public func restoreTodo(id: String, now: Date = .now) throws {
        guard let todo = try record(Todo.self, id: id) else { return }
        if let p = todo.project, let project = try record(Project.self, id: p), project.isDeleted {
            try restore(Project.self, id: p, now: now)
        }
        try restore(Todo.self, id: id, now: now)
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
        for n in try context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.deletedAt == nil })) { add(n.tags, note: true) }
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
