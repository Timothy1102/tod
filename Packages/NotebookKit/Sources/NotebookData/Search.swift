import Foundation
import NotebookCore
import SwiftData

// Global search over the index: notes (title + text), todos (title + notes) and projects.
//
// The database narrows the candidates with the query's longest word (`localizedStandardContains`);
// `SearchQuery.matches` then checks every word and `#tag`. Fine for thousands of records; a SQLite
// FTS index can replace the first step if it ever gets slow (PLAN.md 9.4).

extension SearchQuery {
    public func matches(_ n: NoteItem) -> Bool { matches(fields: [n.title, n.plainText], tags: n.tags) }
    public func matches(_ t: TodoItem) -> Bool { matches(fields: [t.title, t.notes], tags: t.tags) }
    public func matches(_ p: ProjectItem) -> Bool { matches(fields: [p.title, p.notes], tags: p.tags) }

    /// Title matches first, then the most recently edited.
    public func ranked<T>(_ items: [T], title: (T) -> String, updated: (T) -> Date) -> [T] {
        items.map { (item: $0, inTitle: hasMatch(in: title($0)), date: updated($0)) }
            .sorted { a, b in a.inTitle != b.inTitle ? a.inTitle : a.date > b.date }
            .map(\.item)
    }

    /// Live notes (archived included) that may match: filter with `matches` afterwards.
    public var notePredicate: Predicate<NoteItem> {
        if let term = prefilterTerm {
            return #Predicate { $0.deletedAt == nil && ($0.title.localizedStandardContains(term) || $0.plainText.localizedStandardContains(term)) }
        }
        return #Predicate { $0.deletedAt == nil }
    }

    /// Live todos and subtasks that may match.
    public var todoPredicate: Predicate<TodoItem> {
        if let term = prefilterTerm {
            return #Predicate { $0.deletedAt == nil && ($0.title.localizedStandardContains(term) || $0.notes.localizedStandardContains(term)) }
        }
        return #Predicate { $0.deletedAt == nil }
    }

    /// Live projects that may match.
    public var projectPredicate: Predicate<ProjectItem> {
        if let term = prefilterTerm {
            return #Predicate { $0.deletedAt == nil && ($0.title.localizedStandardContains(term) || $0.notes.localizedStandardContains(term)) }
        }
        return #Predicate { $0.deletedAt == nil }
    }
}

/// Everything that matched one search, ranked.
public struct SearchMatches {
    public var notes: [NoteItem] = []
    public var todos: [TodoItem] = []
    public var projects: [ProjectItem] = []

    public var isEmpty: Bool { notes.isEmpty && todos.isEmpty && projects.isEmpty }

    /// Ranks and filters already-fetched candidates (the views fetch them with `@Query`).
    public init(query: SearchQuery, notes: [NoteItem], todos: [TodoItem], projects: [ProjectItem]) {
        guard !query.isEmpty else { return }
        self.notes = query.ranked(notes.filter(query.matches), title: \.title, updated: \.updated)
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
            notes: try context.fetch(FetchDescriptor(predicate: q.notePredicate)),
            todos: try context.fetch(FetchDescriptor(predicate: q.todoPredicate)),
            projects: try context.fetch(FetchDescriptor(predicate: q.projectPredicate))
        )
    }
}
