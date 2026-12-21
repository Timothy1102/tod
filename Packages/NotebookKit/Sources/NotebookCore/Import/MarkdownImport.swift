import Foundation

/// Turns a folder of Markdown files (Obsidian, Bear, iA Writer, a tidy export, …) into notes and
/// folders (PLAN.md 3.5, 8.1). Pure: the app reads the files, this decides what they become.
///
/// - Every file gets a new ID, so importing never touches existing notes (importing twice makes copies).
/// - Subdirectories become nested folders under one folder named after the imported folder.
/// - Front matter is kept: `title`, `tags`, `created`/`date`, `updated`, `pinned`, `archived` are used,
///   other keys stay in the file untouched.
/// - The title is the front-matter title, else a leading `# Heading` (taken out of the body, since
///   Notebook shows the title separately), else the file name.
public enum MarkdownImport {
    public static let fileExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "txt"]
    /// Larger files are skipped: they are not notes, and would make the editor slow.
    public static let maxFileSize = 5 * 1024 * 1024

    public struct Source: Sendable, Hashable {
        /// Relative to the imported folder, "/"-separated ("Work/Meetings/Kickoff.md").
        public var path: String
        public var data: Data
        public var created: Date?
        public var modified: Date?

        public init(path: String, data: Data, created: Date? = nil, modified: Date? = nil) {
            self.path = path
            self.data = data
            self.created = created
            self.modified = modified
        }
    }

    public struct Plan: Sendable, Equatable {
        /// Parents before children.
        public var folders: [Folder] = []
        public var notes: [Note] = []
        /// Files left out, with the reason.
        public var skipped: [(path: String, reason: String)] = []
        /// The folder everything went into (nil when importing loose files).
        public var rootFolder: String?

        public static func == (a: Plan, b: Plan) -> Bool {
            a.folders == b.folders && a.notes == b.notes && a.rootFolder == b.rootFolder
                && a.skipped.map(\.path) == b.skipped.map(\.path)
        }
    }

    /// Whether a path (relative or a file name) is something to import. Hidden files and folders
    /// (`.obsidian`, `.git`, `.trash`) are not.
    public static func accepts(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard let last = parts.last, !parts.contains(where: { $0.hasPrefix(".") }) else { return false }
        guard let dot = last.lastIndex(of: ".") else { return false }
        return fileExtensions.contains(last[last.index(after: dot)...].lowercased())
    }

    /// - Parameters:
    ///   - rootName: the imported folder's name; nil for loose files (no folders are made).
    ///   - rootOrder: `order` for the new top-level folder (after the existing ones).
    public static func plan(_ sources: [Source], rootName: String?, rootOrder: String = FractionalIndex.first, now: Date = .now) -> Plan {
        var plan = Plan()
        var folderIDs: [String: String] = [:] // relative directory path → folder id

        let accepted = sources.filter { s in
            if !accepts(s.path) {
                plan.skipped.append((s.path, "not a Markdown or text file"))
                return false
            }
            if s.data.count > maxFileSize {
                plan.skipped.append((s.path, "larger than 5 MB"))
                return false
            }
            return true
        }
        .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }

        if let rootName, !accepted.isEmpty {
            let root = Folder(name: rootName.isEmpty ? "Imported" : rootName, order: rootOrder, now: now)
            plan.folders.append(root)
            plan.rootFolder = root.id
            folderIDs[""] = root.id

            // Every directory that holds an imported file (and its parents), siblings ordered by name.
            var dirs = Set<String>()
            for s in accepted {
                var parts = s.path.split(separator: "/").dropLast().map(String.init)
                while !parts.isEmpty {
                    dirs.insert(parts.joined(separator: "/"))
                    parts.removeLast()
                }
            }
            let byParent = Dictionary(grouping: dirs) { d in d.split(separator: "/").dropLast().joined(separator: "/") }
            func addChildren(of parent: String) {
                let children = (byParent[parent] ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                for (dir, order) in zip(children, FractionalIndex.sequence(children.count)) {
                    let name = String(dir.split(separator: "/").last ?? "")
                    let f = Folder(name: name, parent: folderIDs[parent], order: order, now: now)
                    plan.folders.append(f)
                    folderIDs[dir] = f.id
                    addChildren(of: dir)
                }
            }
            addChildren(of: "")
        }

        for s in accepted {
            let dir = s.path.split(separator: "/").dropLast().joined(separator: "/")
            plan.notes.append(note(from: s, folder: rootName == nil ? nil : folderIDs[dir], now: now))
        }
        return plan
    }

    /// Keys that belong to the file's old home, not to the new note.
    static let droppedKeys: Set<String> = ["id", "type", "folder", "deleted"]

    static func note(from source: Source, folder: String?, now: Date) -> Note {
        var text = decodeText(source.data)
        if text.contains("\r\n") { text = text.replacingOccurrences(of: "\r\n", with: "\n") }
        if text.contains("\r") { text = text.replacingOccurrences(of: "\r", with: "\n") }
        let file = (try? RecordCodec.decodeMarkdown(text)) ?? RecordFile(body: text)
        let fm = file.frontMatter
        let r = FieldReader(fm: fm)

        var body = file.body
        let fileName = String(source.path.split(separator: "/").last ?? "")
        let baseName = fileName.lastIndex(of: ".").map { String(fileName[..<$0]) } ?? fileName
        var title = r.nonEmptyString("title")
        if let (heading, rest) = leadingHeading(body), title == nil || title == heading {
            title = heading
            body = rest
        }
        body = String(body.drop { $0 == "\n" })

        let created = r.timestamp("created") ?? r.timestamp("date") ?? source.created ?? Timestamp.truncated(now)
        var note = Note(title: title ?? baseName, body: body, folder: folder,
                        tags: r.stringArray("tags"), pinned: r.bool("pinned"), archived: r.bool("archived"), now: now)
        note.created = Timestamp.truncated(created)
        note.updated = Timestamp.truncated(r.timestamp("updated") ?? source.modified ?? created)
        if note.updated < note.created { note.updated = note.created }
        note.extra = fm.removing(droppedKeys.union(Note.knownKeys))
        return note
    }

    /// `# Heading` as the first non-blank line → (heading text, the body after it).
    static func leadingHeading(_ body: String) -> (String, String)? {
        let trimmed = body.drop { $0 == "\n" || $0 == " " }
        guard trimmed.hasPrefix("# ") else { return nil }
        let end = trimmed.firstIndex(of: "\n") ?? trimmed.endIndex
        var heading = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<end].trimmingCharacters(in: .whitespaces)
        // Closing hashes ("# Title #") are not part of the heading.
        while heading.hasSuffix("#") { heading.removeLast() }
        heading = heading.trimmingCharacters(in: .whitespaces)
        guard !heading.isEmpty else { return nil }
        let rest = end < trimmed.endIndex ? String(trimmed[trimmed.index(after: end)...]) : ""
        return (PlainText.from(markdown: heading), rest)
    }

    /// UTF-8 (with or without a BOM); old files in another encoding are read as Latin-1 rather than refused.
    static func decodeText(_ data: Data) -> String {
        if var s = String(data: data, encoding: .utf8) {
            if s.hasPrefix("\u{FEFF}") { s.removeFirst() }
            return s
        }
        if let s = String(data: data, encoding: .utf16), data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return s
        }
        return String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }
}
