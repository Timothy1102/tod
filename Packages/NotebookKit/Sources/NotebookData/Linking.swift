import Foundation
import NotebookCore
import SwiftData

// Phase 9: links between notes, checklist lines linked to todos, daily notes and templates.

extension IndexStore {
    // MARK: Backlinks

    /// Live notes that link to the note (by its ID, or by its title in a `[[Title]]` link), newest first.
    public func backlinks(to noteID: String) throws -> [NoteItem] {
        guard let note = try record(Note.self, id: noteID) else { return [] }
        let keys = NoteLinks.keys(pointingTo: noteID, title: note.title)
        return try context.fetch(FetchDescriptor<NoteItem>(predicate: NoteItem.mayLink(to: noteID), sortBy: [SortDescriptor(\.updated, order: .reverse)]))
            .filter { $0.recordID != noteID && !$0.linkKeys.isEmpty && $0.linkKeys.contains(where: keys.contains) }
    }

    /// The live note a `[[Title]]` link means: an exact (case-insensitive) title match, the most recently edited
    /// if several notes share the title. Templates are not link targets.
    public func note(titled title: String) throws -> NoteItem? {
        let key = title.trimmingCharacters(in: .whitespaces).lowercased()
        guard !key.isEmpty else { return nil }
        return try context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.deletedAt == nil }, sortBy: [SortDescriptor(\.updated, order: .reverse)]))
            .first { $0.templateRaw == nil && $0.title.trimmingCharacters(in: .whitespaces).lowercased() == key }
    }

    // MARK: Checklist lines ↔ todos

    /// Makes a todo from a line of a note. The line must already carry `anchor` (the editor adds it).
    /// The todo lands in the Inbox, completed if the line is checked.
    @discardableResult
    public func makeTodo(fromLine anchor: String, inNote noteID: String, title: String, checked: Bool, now: Date = .now) throws -> Todo {
        if let existing = try linkedTodo(noteID: noteID, anchor: anchor), let todo = try record(Todo.self, id: existing.recordID) {
            return todo
        }
        var todo = Todo(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                        order: try orderAfterLast(TodoItem.self, key: \.order), now: now)
        todo.source = TodoSource(note: noteID, block: anchor)
        if checked { todo.setStatus(.done, now: now) }
        try save(todo, now: now)
        return todo
    }

    /// The live todo made from a line of a note.
    public func linkedTodo(noteID: String, anchor: String) throws -> TodoItem? {
        var d = FetchDescriptor<TodoItem>(predicate: #Predicate { $0.sourceNoteID == noteID && $0.sourceAnchor == anchor && $0.deletedAt == nil })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Anchors of the lines in a note that have a live todo.
    public func linkedAnchors(inNote noteID: String) throws -> Set<String> {
        let todos = try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.sourceNoteID == noteID && $0.deletedAt == nil }))
        return Set(todos.compactMap(\.sourceAnchor))
    }

    /// After a local edit: a todo's status and title reach its line, and a line's checkbox and text reach its todo.
    /// Only the side that differs is written, so the echo of this update changes nothing.
    func keepLinkedLinesInStep<R: NotebookRecord>(after record: R, now: Date) throws {
        guard !isUpdatingLinkedLines else { return }
        isUpdatingLinkedLines = true
        defer { isUpdatingLinkedLines = false }

        if let todo = record as? Todo {
            try updateLine(of: todo, now: now)
        } else if let note = record as? Note, !note.isDeleted, let text = readableText(of: note) {
            let lines = LineTodoLink.lines(inNoteBody: text)
            guard !lines.isEmpty else { return }
            let noteID = note.id
            let todos = try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.sourceNoteID == noteID && $0.deletedAt == nil }))
            for item in todos {
                guard let anchor = item.sourceAnchor, let line = lines[anchor] else { continue }
                try update(Todo.self, id: item.recordID, now: now) { t in
                    if let checked = line.checked, checked == t.status.isOpen { t.setStatus(checked ? .done : .todo, now: now) }
                    if !line.title.isEmpty, line.title != t.title { t.title = line.title }
                }
            }
        }
    }

    /// Brings the line a todo was made from in step with it. A locked note gets it once the password is entered.
    func updateLine(of todo: Todo, now: Date) throws {
        guard !todo.isDeleted, let source = todo.source, let anchor = source.block,
              let note = try record(Note.self, id: source.note), !note.isDeleted, let text = readableText(of: note),
              let body = LineTodoLink.applying(todo, toNoteBody: text, anchor: anchor) else { return }
        try setText(body, ofNote: note.id, now: now)
    }

    // MARK: Daily notes

    /// The daily note for `day`, made now (from the daily template, if there is one) if it does not exist yet.
    @discardableResult
    public func dailyNote(for day: LocalDate, now: Date = .now) throws -> Note {
        let id = DailyNote.id(for: day)
        if let existing = try record(Note.self, id: id), !existing.isDeleted { return existing }
        let template = try templates().first { $0.template == .daily }.flatMap { try record(Note.self, id: $0.recordID) }
        let note = DailyNote.make(for: day, template: template, now: now)
        try save(note, now: now)
        return note
    }

    /// The days that have a daily note, newest first.
    public func dailyNoteDays() throws -> [LocalDate] {
        try context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.deletedAt == nil && $0.daily != nil }))
            .compactMap(\.dailyDate).sorted(by: >)
    }

    // MARK: Templates

    /// Live templates, by title.
    public func templates() throws -> [NoteItem] {
        try context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.deletedAt == nil && $0.templateRaw != nil }))
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// A new note from a template, in `folder`.
    @discardableResult
    public func createNote(fromTemplate templateID: String, folder: String? = nil, now: Date = .now) throws -> Note? {
        guard let template = try record(Note.self, id: templateID) else { return nil }
        guard !template.isLocked else { throw NoteLockError.isTemplate }
        let note = NoteTemplates.instantiate(template, folder: folder, now: now)
        try save(note, now: now)
        return note
    }

    /// Makes a note a template (`kind`) or an ordinary note again (nil). There is one daily template: choosing
    /// another one makes the previous one an ordinary template. A template is never pinned or archived.
    public func setTemplate(_ noteID: String, _ kind: TemplateKind?, now: Date = .now) throws {
        if kind != nil, try record(Note.self, id: noteID)?.isLocked == true { throw NoteLockError.isTemplate }
        if kind == .daily {
            for other in try templates() where other.template == .daily && other.recordID != noteID {
                try update(Note.self, id: other.recordID, now: now) { $0.template = .note }
            }
        }
        try update(Note.self, id: noteID, now: now) { n in
            n.template = kind
            if kind != nil { n.pinned = false; n.archived = false }
        }
    }

    /// Adds the starter templates (meeting, weekly review, daily note). Returns their IDs.
    @discardableResult
    public func addStarterTemplates(now: Date = .now) throws -> [String] {
        let hasDaily = try templates().contains { $0.template == .daily }
        var ids: [String] = []
        for var t in NoteTemplates.starters(now: now) {
            if t.template == .daily && hasDaily { t.template = .note }
            try save(t, now: now)
            ids.append(t.id)
        }
        return ids
    }
}

/// Backlinks from already-fetched notes (keeps views reactive to `@Query`).
extension NoteItem {
    /// Live notes whose text has the note's ID or any `[[title]]` link, so that `backlinks` doesn't have to
    /// read every note out of the database.
    public static func mayLink(to noteID: String) -> Predicate<NoteItem> {
        #Predicate { $0.deletedAt == nil && ($0.body.contains("[[") || $0.body.localizedStandardContains(noteID)) }
    }

    public static func backlinks(to noteID: String, title: String, in notes: [NoteItem]) -> [NoteItem] {
        let keys = NoteLinks.keys(pointingTo: noteID, title: title)
        return notes.filter { $0.deletedAt == nil && $0.recordID != noteID && !$0.linkKeys.isEmpty && $0.linkKeys.contains(where: keys.contains) }
    }
}
