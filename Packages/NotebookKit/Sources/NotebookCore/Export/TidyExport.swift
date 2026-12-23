import Foundation

/// A file of an export: a path relative to the export folder ("Notes/Work/Meeting notes.md") and its bytes.
public struct ExportedFile: Sendable, Hashable {
    public var path: String
    public var data: Data

    public init(path: String, data: Data) {
        self.path = path
        self.data = data
    }

    public var text: String { String(decoding: data, as: UTF8.self) }
}

/// The "tidy export" (PLAN.md 3.5, 8.1): everything as Markdown files named after their titles,
/// arranged like the sidebar, for handing to someone else or to another app.
///
/// ```
/// Notes/<folder>/<subfolder>/<Title>.md
/// Archived Notes/<folder>/<Title>.md
/// Projects/[<Area>/]<Project>.md     project notes, then its todos as a checklist
/// Todos.md                           todos without a project
/// Attachments/                       copied by the writer, when the folder has any
/// ```
///
/// Records in Recently Deleted are left out. Unlike the sync folder, names here are not stable:
/// this is a copy to read, not a format to sync.
public enum TidyExport {
    public static let notesDirectory = "Notes"
    public static let archiveDirectory = "Archived Notes"
    public static let projectsDirectory = "Projects"
    public static let todosFile = "Todos.md"
    public static let attachmentsDirectory = "Attachments"

    public static func files(notes: [Note], todos: [Todo], projects: [Project], folders: [Folder], areas: [Area]) -> [ExportedFile] {
        var out: [ExportedFile] = []
        var taken: [String: Set<String>] = [:] // directory path → names used in it (lowercased)

        func place(_ dir: [String], _ name: String, ext: String?) -> [String] {
            let key = dir.joined(separator: "/")
            var set = taken[key] ?? []
            let unique = ExportFileName.unique(name, ext: ext, taken: &set)
            taken[key] = set
            return dir + [unique]
        }

        // Folder paths, resolved once (a folder's name is made unique among its siblings).
        let liveFolders = Dictionary(folders.filter { !$0.isDeleted }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var folderNames: [String: String] = [:]
        let siblings = Dictionary(grouping: liveFolders.values) { f in f.parent.flatMap { liveFolders[$0] != nil ? $0 : nil } ?? "" }
        for (_, group) in siblings {
            var set = Set<String>()
            for f in group.sorted(by: { ($0.order, $0.name) < ($1.order, $1.name) }) {
                folderNames[f.id] = ExportFileName.unique(ExportFileName.safe(f.name, fallback: "Untitled Folder"), ext: nil, taken: &set)
            }
        }
        func folderPath(_ id: String?) -> [String] {
            var parts: [String] = []
            var seen = Set<String>()
            var current = id
            while let c = current, let f = liveFolders[c], seen.insert(c).inserted {
                parts.insert(folderNames[c] ?? "Untitled Folder", at: 0)
                current = f.parent
            }
            return parts
        }

        // Notes. Paths first, so links between notes can point at the exported files.
        var notePaths: [(Note, [String])] = []
        for note in notes.filter({ !$0.isDeleted }).sorted(by: { ($0.title, $0.created) < ($1.title, $1.created) }) {
            let dir = [note.archived ? archiveDirectory : notesDirectory] + folderPath(note.folder)
            notePaths.append((note, place(dir, ExportFileName.safe(note.title), ext: "md")))
        }
        let pathByID = Dictionary(notePaths.map { ($0.0.id, $0.1) }, uniquingKeysWith: { a, _ in a })
        for (note, path) in notePaths {
            let text = rewriteNoteLinks(noteFile(note, depth: path.count - 1), from: Array(path.dropLast()), to: pathByID)
            out.append(ExportedFile(path: path.joined(separator: "/"), data: Data(text.utf8)))
        }

        // Todos, grouped by project
        let liveTodos = todos.filter { !$0.isDeleted }
        let liveProjects = Dictionary(projects.filter { !$0.isDeleted }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let liveAreas = Dictionary(areas.filter { !$0.isDeleted }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let byProject = Dictionary(grouping: liveTodos) { t in t.project.flatMap { liveProjects[$0] != nil ? $0 : nil } ?? "" }

        var areaNames: [String: String] = [:]
        var areaSet = Set<String>()
        for a in liveAreas.values.sorted(by: { ($0.order, $0.name) < ($1.order, $1.name) }) {
            areaNames[a.id] = ExportFileName.unique(ExportFileName.safe(a.name, fallback: "Untitled Area"), ext: nil, taken: &areaSet)
        }
        taken[projectsDirectory] = areaSet
        for project in liveProjects.values.sorted(by: { ($0.order, $0.title) < ($1.order, $1.title) }) {
            var dir = [projectsDirectory]
            if let a = project.area, let name = areaNames[a] { dir.append(name) }
            let path = place(dir, ExportFileName.safe(project.title, fallback: "Untitled Project"), ext: "md")
            let text = projectFile(project, todos: byProject[project.id] ?? [], depth: path.count - 1)
            out.append(ExportedFile(path: path.joined(separator: "/"), data: Data(text.utf8)))
        }

        let loose = byProject[""] ?? []
        if !loose.isEmpty {
            var text = "# Todos\n"
            text += todoSections(loose, depth: 0)
            out.append(ExportedFile(path: todosFile, data: Data(rewriteAttachmentLinks(text, depth: 0).utf8)))
        }
        return out
    }

    // MARK: Notes and projects

    static func noteFile(_ note: Note, depth: Int) -> String {
        var fm = FMMap()
        if !note.tags.isEmpty { fm["tags"] = .array(note.tags.map(FMValue.string)) }
        fm["created"] = .string(Timestamp.format(note.created))
        fm["updated"] = .string(Timestamp.format(note.updated))
        if note.pinned { fm["pinned"] = .bool(true) }
        let body = NoteExport.markdown(title: note.title.isEmpty ? "Untitled" : note.title, markdown: note.body)
        return "---\n" + YAMLCodec.emit(fm) + "---\n" + rewriteAttachmentLinks(body, depth: depth)
    }

    static func projectFile(_ project: Project, todos: [Todo], depth: Int) -> String {
        var fm = FMMap()
        fm["status"] = .string(project.status.rawValue)
        if let d = project.deadline { fm["deadline"] = .string(d.description) }
        if !project.tags.isEmpty { fm["tags"] = .array(project.tags.map(FMValue.string)) }
        fm["created"] = .string(Timestamp.format(project.created))
        fm["updated"] = .string(Timestamp.format(project.updated))
        var text = "---\n" + YAMLCodec.emit(fm) + "---\n"
        text += NoteExport.markdown(title: project.title.isEmpty ? "Untitled Project" : project.title, markdown: project.body)
        text += todoSections(todos, depth: depth)
        return rewriteAttachmentLinks(text, depth: depth)
    }

    // MARK: Todos

    /// "## To Do", "## Someday" and "## Completed" checklists (subtasks nested under their todo).
    static func todoSections(_ todos: [Todo], depth: Int) -> String {
        let ids = Set(todos.map(\.id))
        let children = Dictionary(grouping: todos.filter { $0.parent.map(ids.contains) ?? false }) { $0.parent! }
        let top = todos.filter { !($0.parent.map(ids.contains) ?? false) }

        let open = top.filter { $0.status.isOpen && !$0.someday }.sorted(by: openOrder)
        let someday = top.filter { $0.status.isOpen && $0.someday }.sorted(by: openOrder)
        let closed = top.filter { !$0.status.isOpen }.sorted { ($0.completed ?? $0.updated) > ($1.completed ?? $1.updated) }

        var text = ""
        for (title, list) in [("To Do", open), ("Someday", someday), ("Completed", closed)] where !list.isEmpty {
            text += "\n## \(title)\n\n"
            for todo in list { text += todoLines(todo, children: children, indent: 0) }
        }
        return text
    }

    static func openOrder(_ a: Todo, _ b: Todo) -> Bool {
        let da = a.start ?? a.deadline, db = b.start ?? b.deadline
        switch (da, db) {
        case let (x?, y?) where x != y: return x < y
        case (.some, nil): return true
        case (nil, .some): return false
        default: return a.order < b.order
        }
    }

    static func todoLines(_ todo: Todo, children: [String: [Todo]], indent: Int, seen: Set<String> = []) -> String {
        let pad = String(repeating: "  ", count: indent)
        var title = InlineWriterEscaping.escape(todo.title.isEmpty ? "Untitled" : todo.title)
        if todo.status == .cancelled { title = "~~\(title)~~" }
        var details: [String] = []
        if todo.status == .inProgress { details.append("in progress") }
        if todo.status == .cancelled { details.append("cancelled") }
        if let s = todo.start { details.append("start \(readable(s))") }
        if let d = todo.deadline { details.append("due \(readable(d))") }
        if todo.priority != .none { details.append("\(todo.priority.rawValue) priority") }
        if !todo.status.isOpen, let c = todo.completed { details.append("\(todo.status == .done ? "done" : "closed") \(LocalDate(c).description)") }
        var line = pad + (todo.status.isOpen ? "- [ ] " : "- [x] ") + title
        if !details.isEmpty { line += " (" + details.joined(separator: ", ") + ")" }
        if !todo.tags.isEmpty { line += " " + todo.tags.map { "#" + $0.replacingOccurrences(of: " ", with: "-") }.joined(separator: " ") }
        var text = line + "\n"
        let notes = todo.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            for l in notes.split(separator: "\n", omittingEmptySubsequences: false) {
                text += l.isEmpty ? "\n" : pad + "  " + l + "\n"
            }
        }
        for comment in todo.comments {
            // A quote per comment, under the todo it belongs to.
            text += "\n"
            for l in "\(LocalDate(comment.created)): \(comment.text)".split(separator: "\n", omittingEmptySubsequences: false) {
                text += pad + "  > \(l)\n"
            }
        }
        if !todo.comments.isEmpty { text += "\n" }
        var seen = seen
        seen.insert(todo.id)
        for child in (children[todo.id] ?? []).sorted(by: { $0.order < $1.order }) where !seen.contains(child.id) {
            text += todoLines(child, children: children, indent: indent + 1, seen: seen)
        }
        return text
    }

    static func readable(_ d: PlanDate) -> String {
        d.time.map { "\(d.day) \($0)" } ?? d.day.description
    }

    // MARK: Links between notes

    /// `](../notes/<id>.md)` → a relative path to that note's exported file (links to notes that were not
    /// exported are left as they are).
    static func rewriteNoteLinks(_ text: String, from dir: [String], to paths: [String: [String]]) -> String {
        guard text.contains("notes/") else { return text }
        return text.replacing(/\]\(<?((?:\.\.\/)?notes\/[A-Za-z0-9][A-Za-z0-9._-]*\.md)>?\)/) { m -> String in
            guard let id = NoteLinks.noteID(fromDestination: String(m.output.1)), let target = paths[id] else { return String(m.output.0) }
            var common = 0
            while common < dir.count, common < target.count - 1, dir[common] == target[common] { common += 1 }
            let rel = Array(repeating: "..", count: dir.count - common) + target[common...]
            let path = rel.joined(separator: "/")
            return "](" + (path.contains { $0 == " " || $0 == "(" || $0 == ")" || $0 == "<" || $0 == ">" } ? "<\(path)>" : path) + ")"
        }
    }

    // MARK: Attachments

    /// `](../attachments/x.png)` in the sync folder → a path to `Attachments/` from a file `depth` folders deep.
    static func rewriteAttachmentLinks(_ text: String, depth: Int) -> String {
        guard text.contains("attachments/") else { return text }
        let prefix = String(repeating: "../", count: depth) + attachmentsDirectory + "/"
        return text.replacing(/\]\(<?(?:\.\.\/)?attachments\//) { m in
            m.output.hasPrefix("](<") ? "](<" + prefix : "](" + prefix
        }
    }
}

/// Escapes the few characters that would turn a todo title into Markdown formatting.
enum InlineWriterEscaping {
    static func escape(_ s: String) -> String {
        InlineWriter.write(InlineText(s), context: .checklist)
    }
}
