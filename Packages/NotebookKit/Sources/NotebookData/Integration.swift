import Foundation
import NotebookCore
import NotebookShared
import SwiftData

// What the index hands to system integrations: the widget snapshot, Spotlight, Apple Reminders,
// App Intents. Read-only queries; edits still go through `save` / `update`.

extension IndexStore {
    /// The summary the widgets show (PLAN.md 3.3). Open top-level todos (dated ones first, so a cut never
    /// drops what is due), open projects, the Inbox count, and pinned notes.
    public func widgetSnapshot(hasFolder: Bool, today: LocalDate = .today(),
                               maxTodos: Int = 1000, maxNotes: Int = 12) throws -> WidgetSnapshot {
        let open = try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.isOpen && $0.deletedAt == nil && $0.parentID == nil }))
        let projects = try context.fetch(FetchDescriptor<ProjectItem>(predicate: #Predicate { $0.deletedAt == nil }))
        let projectTitles = Dictionary(projects.map { ($0.recordID, $0.title) }, uniquingKeysWith: { a, _ in a })
        let openProjects = projects.filter(\.isOpen).sortedByOrder()
        let openProjectIDs = Set(openProjects.map(\.recordID))

        let undated = PlanDate(LocalDate(year: 9999, month: 12, day: 31))
        let dated = open.map { t in ([t.startDate, t.deadlineDate].compactMap { $0 }.min() ?? undated, t) }
        let todos = dated.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.order < $1.1.order }
            .prefix(maxTodos)
            .map { _, t in
                let time = (t.startDate?.time != nil ? t.startDate : t.deadlineDate?.time != nil ? t.deadlineDate : nil)
                    .map { $0.instant().formatted(date: .omitted, time: .shortened) }
                return WidgetSnapshot.Todo(
                    id: t.recordID, title: t.title, start: t.startDate?.day.description, deadline: t.deadlineDate?.day.description,
                    time: time, priority: t.priorityRank, project: t.projectID.flatMap { projectTitles[$0] }.flatMap { $0.isEmpty ? nil : $0 },
                    projectID: t.projectID.flatMap { openProjectIDs.contains($0) ? $0 : nil },
                    someday: t.someday ? true : nil, order: t.order
                )
            }

        var notes = FetchDescriptor<NoteItem>(predicate: #Predicate { $0.pinned && !$0.archived && $0.deletedAt == nil },
                                              sortBy: [SortDescriptor(\.updated, order: .reverse)])
        notes.fetchLimit = maxNotes
        let pinned = try context.fetch(notes).map {
            WidgetSnapshot.Note(id: $0.recordID, title: $0.title, preview: $0.isLocked ? String(localized: "Locked") : String($0.preview.prefix(300)), updated: $0.updated)
        }

        return WidgetSnapshot(
            hasFolder: hasFolder,
            todos: Array(todos),
            projects: openProjects.map { WidgetSnapshot.Project(id: $0.recordID, title: $0.title) },
            inboxCount: SmartList.inbox.filter(open, today: today).count,
            pinnedNotes: pinned
        )
    }

    /// Live todos that have reminders, open or not (the Apple Reminders mirror also needs completed ones,
    /// to mark their reminder completed).
    public func todosForReminderMirror() throws -> [Todo] {
        let d = FetchDescriptor<TodoItem>(predicate: #Predicate { $0.hasReminders && $0.deletedAt == nil })
        return try context.fetch(d).compactMap { try record(Todo.self, id: $0.recordID) }
    }

    /// Whether the index holds any record at all (false right after it was erased, before the folder is read).
    public var isEmpty: Bool {
        ((try? context.fetchCount(FetchDescriptor<RecordEntry>())) ?? 0) == 0
    }

    /// Adds `text` at the end of a note's body, as a new paragraph. Returns false if the note does not exist;
    /// throws if it is locked.
    @discardableResult
    public func append(_ text: String, toNote id: String, now: Date = .now) throws -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let note = try record(Note.self, id: id) else { return false }
        guard !text.isEmpty else { return true }
        guard var body = readableText(of: note) else { throw NoteLockError.locked }
        while body.hasSuffix("\n") { body.removeLast() }
        try setText(body.isEmpty ? text + "\n" : body + "\n\n" + text + "\n", ofNote: id, now: now)
        return true
    }
}
