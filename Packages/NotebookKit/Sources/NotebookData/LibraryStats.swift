import Foundation
import NotebookCore
import SwiftData

/// The numbers next to folders and tags. Reading thousands of notes out of the database to count them
/// takes a few hundred milliseconds, so views don't: the app reads this in the background after changes.
public struct LibraryStats: Codable, Hashable, Sendable {
    /// Live notes that are neither archived nor templates.
    public var notes = 0
    public var archived = 0
    public var templates = 0
    /// Everything in Recently Deleted. Nil in counts saved by an older version.
    public var deleted: Int?
    /// `notes` per folder ID.
    public var perFolder: [String: Int] = [:]
    /// Every tag on a live note or todo, by name.
    public var tags: [TagUsage] = []

    public init() {}

    /// Counts what is saved in the index. Call it off the main actor.
    public static func read(from container: ModelContainer) throws -> LibraryStats {
        let context = ModelContext(container)
        var out = LibraryStats()
        var usage: [String: TagUsage] = [:]
        for n in try context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.deletedAt == nil })) {
            for t in n.tags { usage[t.lowercased(), default: TagUsage(name: t, notes: 0, todos: 0)].notes += 1 }
            if n.isTemplate {
                out.templates += 1
            } else if n.archived {
                out.archived += 1
            } else {
                out.notes += 1
                if let folder = n.folderID { out.perFolder[folder, default: 0] += 1 }
            }
        }
        for item in try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.deletedAt == nil })) {
            for t in item.tags { usage[t.lowercased(), default: TagUsage(name: t, notes: 0, todos: 0)].todos += 1 }
        }
        out.deleted = try context.fetchCount(FetchDescriptor<RecordEntry>(predicate: #Predicate { $0.deletedAt != nil }))
        out.tags = usage.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return out
    }
}

/// The title of a note or todo, for choosing one from a list (the command palette).
public struct TitleEntry: Hashable, Sendable {
    public var id: String
    public var title: String
    public var isArchived = false
    public var isTemplate = false
    public var isLocked = false

    /// Live notes, latest first; only the first `limit` if given. Reads what is saved; fine off the main actor.
    public static func notes(from container: ModelContainer, limit: Int? = nil) throws -> [TitleEntry] {
        var fetch = FetchDescriptor<NoteItem>(predicate: #Predicate { $0.deletedAt == nil }, sortBy: [SortDescriptor(\.updated, order: .reverse)])
        fetch.fetchLimit = limit
        return try ModelContext(container).fetch(fetch).map {
            TitleEntry(id: $0.recordID, title: $0.title, isArchived: $0.archived, isTemplate: $0.isTemplate, isLocked: $0.isLocked)
        }
    }

    /// Open todos (not subtasks), latest first.
    public static func openTodos(from container: ModelContainer) throws -> [TitleEntry] {
        let fetch = FetchDescriptor<TodoItem>(predicate: #Predicate { $0.deletedAt == nil && $0.isOpen && $0.parentID == nil },
                                              sortBy: [SortDescriptor(\.updated, order: .reverse)])
        return try ModelContext(container).fetch(fetch).map { TitleEntry(id: $0.recordID, title: $0.title) }
    }
}
