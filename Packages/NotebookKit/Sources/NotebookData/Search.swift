import Foundation
import NotebookCore
import SwiftData

// Global search over the index: notes (title + text), todos (title + notes + comments) and projects.
//
// The database finds the records that contain every word (`localizedStandardContains`) and, for
// notes, every `#tag`; `SearchQuery.matches` then checks the rest. Reading thousands of matching notes out of the
// database is what costs time, not finding them, so a search for a common word reads only the newest
// `noteLimit` title matches and the newest `noteLimit` others. Fine for thousands of records; a SQLite
// FTS index can replace the first step if it ever gets slow (PLAN.md 9.4).

extension SearchQuery {
    public func matches(_ n: NoteItem) -> Bool { matches(fields: [n.title, n.plainText], tags: n.tagNames) }
    public func matches(_ t: TodoItem) -> Bool { matches(fields: [t.title, t.notes, t.commentText], tags: t.tagNames) }
    public func matches(_ p: ProjectItem) -> Bool { matches(fields: [p.title, p.notes], tags: p.tagNames) }

    /// Title matches first, then the most recently edited.
    public func ranked<T>(_ items: [T], title: (T) -> String, updated: (T) -> Date) -> [T] {
        items.map { (item: $0, inTitle: hasMatch(in: title($0)), date: updated($0)) }
            .sorted { a, b in a.inTitle != b.inTitle ? a.inTitle : a.date > b.date }
            .map(\.item)
    }

    /// Most notes read per search from the title matches, and again from all matches.
    public static let noteLimit = 100

    /// Live notes (archived included) with every `#tag`.
    private var taggedNotes: Predicate<NoteItem> {
        tags.map(NoteItem.tagKey).reduce(#Predicate { $0.deletedAt == nil }) { rest, key in
            #Predicate { rest.evaluate($0) && $0.tagText.contains(key) }
        }
    }

    /// Live notes with every word in the title or the text, and every `#tag`.
    public var notePredicate: Predicate<NoteItem> {
        terms.reduce(taggedNotes) { rest, term in
            #Predicate { rest.evaluate($0) && ($0.title.localizedStandardContains(term) || $0.plainText.localizedStandardContains(term)) }
        }
    }

    /// Live notes with every word in the title.
    public var noteTitlePredicate: Predicate<NoteItem> {
        terms.reduce(taggedNotes) { rest, term in
            #Predicate { rest.evaluate($0) && $0.title.localizedStandardContains(term) }
        }
    }

    /// The newest notes that match.
    public var noteFetch: FetchDescriptor<NoteItem> { limited(notePredicate) }

    /// The newest notes that match in the title, so that newer matches in the text can't push them out.
    public var noteTitleFetch: FetchDescriptor<NoteItem> { limited(noteTitlePredicate) }

    private func limited(_ predicate: Predicate<NoteItem>) -> FetchDescriptor<NoteItem> {
        var fetch = FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\.updated, order: .reverse)])
        fetch.fetchLimit = Self.noteLimit
        return fetch
    }

    /// Live todos and subtasks with every word in the title, the notes or the comments.
    public var todoPredicate: Predicate<TodoItem> {
        terms.reduce(#Predicate { $0.deletedAt == nil }) { rest, term in
            #Predicate {
                rest.evaluate($0) && ($0.title.localizedStandardContains(term) || $0.notes.localizedStandardContains(term)
                    || $0.commentText.localizedStandardContains(term))
            }
        }
    }

    /// Live projects with every word in the title or the notes.
    public var projectPredicate: Predicate<ProjectItem> {
        terms.reduce(#Predicate { $0.deletedAt == nil }) { rest, term in
            #Predicate { rest.evaluate($0) && ($0.title.localizedStandardContains(term) || $0.notes.localizedStandardContains(term)) }
        }
    }
}

/// Everything that matched one search, ranked.
public struct SearchMatches {
    public var notes: [NoteItem] = []
    public var todos: [TodoItem] = []
    public var projects: [ProjectItem] = []
    /// There are more matching notes than were read: another word would narrow them down.
    public var hasMoreNotes = false

    public var isEmpty: Bool { notes.isEmpty && todos.isEmpty && projects.isEmpty }

    /// Ranks and filters already-fetched candidates (the views fetch them with `@Query`).
    public init(query: SearchQuery, titleNotes: [NoteItem] = [], notes: [NoteItem], todos: [TodoItem], projects: [ProjectItem]) {
        guard !query.isEmpty else { return }
        var seen = Set<PersistentIdentifier>()
        let candidates = (titleNotes + notes).filter { seen.insert($0.persistentModelID).inserted }
        hasMoreNotes = notes.count >= SearchQuery.noteLimit || titleNotes.count >= SearchQuery.noteLimit
        self.notes = query.ranked(candidates.filter(query.matches), title: \.title, updated: \.updated)
        self.todos = query.ranked(todos.filter(query.matches), title: \.title, updated: \.updated)
        // Open todos before completed ones, keeping the ranking within each group.
        self.todos = self.todos.filter(\.isOpen) + self.todos.filter { !$0.isOpen }
        self.projects = query.ranked(projects.filter(query.matches), title: \.title, updated: \.updated)
    }
}

extension IndexStore {
    /// Runs a search directly against the index (the views do the same through `@Query`).
    public func search(_ text: String) throws -> SearchMatches {
        let q = SearchQuery(text)
        guard !q.isEmpty else { return SearchMatches(query: q, notes: [], todos: [], projects: []) }
        return SearchMatches(
            query: q,
            titleNotes: try context.fetch(q.noteTitleFetch),
            notes: try context.fetch(q.noteFetch),
            todos: try context.fetch(FetchDescriptor(predicate: q.todoPredicate)),
            projects: try context.fetch(FetchDescriptor(predicate: q.projectPredicate))
        )
    }
}
