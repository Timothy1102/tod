import Foundation
import NotebookCore
import NotebookData
import NotebookEditor
import NotebookServices
import SwiftData

// Phase 9: attachments, links between notes, todos made from lines, daily notes, templates.

extension AppModel {
    // MARK: Attachments

    /// Where a note's `../attachments/<file>` link points in the sync folder.
    var attachmentResolver: @Sendable (String) -> URL? {
        let root = folderURL
        return { source in root.flatMap { AttachmentFiles.url(forSource: source, in: $0) } }
    }

    /// Copies a picked, pasted or dropped image or file into `attachments/` (off the main thread) and
    /// returns the block that shows it. For a locked note it is encrypted.
    func storeAttachment(_ input: AttachmentInput, inNote noteID: String) async -> Block.Kind? {
        do {
            let key = try store.key(ofNote: noteID)
            if key == nil, try store.isLocked(note: noteID) { throw NoteLockError.locked }
            return await storeAttachment(input, in: try store.attachmentDirectory(ofNote: noteID), sealedWith: key)
        } catch {
            report(error)
            return nil
        }
    }

    /// - Parameter subdirectory: where in `attachments/`.
    func storeAttachment(_ input: AttachmentInput, in subdirectory: String, sealedWith key: NoteKeyMaterial? = nil) async -> Block.Kind? {
        guard let root = folderURL else {
            errorMessage = String(localized: "Choose a sync folder first: attachments are kept in it.")
            return nil
        }
        do {
            let stored = try await Task.detached(priority: .userInitiated) {
                switch input {
                case .data(let data, let ext, let name): try AttachmentFiles.store(data: data, fileExtension: ext, name: name, in: root, subdirectory: subdirectory, sealedWith: key)
                case .file(let url): try AttachmentFiles.store(copyOf: url, in: root, subdirectory: subdirectory, sealedWith: key)
                }
            }.value
            scheduleSync(after: AppConfig.writeDebounce)
            return stored.block
        } catch {
            report(error)
            return nil
        }
    }

    // MARK: Links

    /// What clicking a link, `[[Title]]`, image, file or linked-todo badge in a note does.
    /// Returns a file to preview (images and files), if that is what was clicked.
    func open(_ link: EditorLink, from noteID: String, shell: ShellState, openURL: (URL) -> Void) -> URL? {
        switch link {
        case .note(let id):
            if (try? store.record(Note.self, id: id)) == nil {
                errorMessage = String(localized: "The linked note isn’t in this notebook (it may have been deleted for good).")
            } else {
                shell.open(.note(id))
            }
        case .wiki(let title):
            // Like other wiki-link apps: a link to a note that doesn't exist yet makes it.
            if let existing = try? store.note(titled: title) {
                shell.open(.note(existing.recordID))
            } else if let id = createNote(in: nil, title: title) {
                shell.open(.note(id))
            }
        case .url(let url):
            openURL(url)
        case .attachment(let source):
            if let url = attachmentResolver(source) { return url }
            if let url = URL(string: source), url.scheme != nil { openURL(url) }
        case .todo(let anchor):
            if let todo = try? store.linkedTodo(noteID: noteID, anchor: anchor) { shell.open(.todo(todo.recordID)) }
        }
        return nil
    }

    /// Notes to offer after `[[`: titles starting with the text first, then containing it; and "New note"
    /// when no note has exactly that title.
    func linkSuggestions(for query: String, excluding noteID: String) -> [LinkSuggestion] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let notes = (try? store.context.fetch(FetchDescriptor<NoteItem>(
            predicate: #Predicate { $0.deletedAt == nil && $0.templateRaw == nil },
            sortBy: [SortDescriptor(\.updated, order: .reverse)]))) ?? []
        var starts: [NoteItem] = [], contains: [NoteItem] = []
        for n in notes where n.recordID != noteID && !n.title.isEmpty {
            let t = n.title.lowercased()
            if q.isEmpty || t.hasPrefix(q) { starts.append(n) } else if t.contains(q) { contains.append(n) }
        }
        var out = (starts + contains).prefix(8).map { LinkSuggestion(noteID: $0.recordID, title: $0.title) }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, !notes.contains(where: { $0.title.lowercased() == q }) {
            out.append(LinkSuggestion(noteID: nil, title: trimmed))
        }
        return Array(out)
    }

    /// Links the `[[` being typed to the suggestion, making the note first if it is a new one
    /// (in the same folder as the note being written).
    func pick(_ suggestion: LinkSuggestion, in noteID: String, editor: EditorController) {
        if let id = suggestion.noteID {
            editor.completeNoteLink(noteID: id, title: suggestion.title)
            return
        }
        let folder = (try? store.record(Note.self, id: noteID))?.folder
        let note = Note(title: suggestion.title, folder: folder)
        perform { try store.save(note) }
        editor.completeNoteLink(noteID: note.id, title: note.title)
    }

    // MARK: Todos from lines

    func makeTodo(fromLine anchor: String, title: String, checked: Bool, inNote noteID: String, shell: ShellState) {
        do {
            let existed = try store.linkedTodo(noteID: noteID, anchor: anchor) != nil
            let todo = try store.makeTodo(fromLine: anchor, inNote: noteID, title: title, checked: checked)
            if existed { shell.open(.todo(todo.id)) }
        } catch {
            report(error)
        }
    }

    // MARK: Daily notes and templates

    /// The daily note for `day` (made now if needed). Returns its ID.
    @discardableResult
    func dailyNoteID(for day: LocalDate = .today()) -> String? {
        do {
            return try store.dailyNote(for: day).id
        } catch {
            report(error)
            return nil
        }
    }

    func openDailyNote(_ day: LocalDate = .today(), shell: ShellState) {
        guard let id = dailyNoteID(for: day) else { return }
        #if os(macOS)
        shell.searchText = ""
        if shell.selection != .allNotes, !(shell.selection.map { if case .folder = $0 { true } else { false } } ?? false) {
            shell.selection = .allNotes
        }
        shell.detail = .note(id)
        #else
        // Moving between days replaces the daily note on screen rather than stacking them.
        if case .item(.note(let current))? = shell.paths[shell.tab]?.last, current.hasPrefix("daily-") {
            shell.paths[shell.tab]?.removeLast()
        }
        shell.open(.note(id))
        #endif
    }

    /// A new note from a template, in the folder (or with the tag) being shown. Returns its ID.
    @discardableResult
    func createNote(fromTemplate templateID: String, in context: ListSelection?) -> String? {
        do {
            let folder: String? = if case .folder(let id) = context { id } else { nil }
            guard var note = try store.createNote(fromTemplate: templateID, folder: folder) else { return nil }
            if case .tag(let tag) = context, !note.tags.contains(where: { $0.lowercased() == tag.lowercased() }) {
                note.tags.append(tag)
                try store.save(note)
            }
            return note.id
        } catch {
            report(error)
            return nil
        }
    }

    /// A new, empty template. Returns its ID.
    @discardableResult
    func createTemplate() -> String? {
        var note = Note(title: String(localized: "New Template"))
        note.template = .note
        do {
            try store.save(note)
            return note.id
        } catch {
            report(error)
            return nil
        }
    }
}
