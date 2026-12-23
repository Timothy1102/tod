import Foundation

/// Where attachments live and how notes refer to them (PLAN.md 6.1): files in `attachments/`
/// at the root of the sync folder, written once and never modified, linked from a note as
/// `../attachments/<path>` (relative to `notes/<id>.md`, so the link also works in other apps).
///
/// The path says where a file belongs: `<Folder>/<Note title>/<original name>-<random>.pdf`. It is only a hint
/// from the day the file was added. Renaming or moving the note leaves the file where it is, as a move would have to
/// rewrite the note's text too, and could then clash with an edit on another device.
///
/// The pictures of todos are in `Todos/<Project>/<Todo title>/` (see `PicturedText`).
///
/// "File name" here means the path inside `attachments/`. Files from before this layout lie directly in it.
public enum AttachmentPath {
    public static let directory = "attachments"

    /// The link a note uses for a file in `attachments/`.
    public static func source(fileName: String) -> String { "../\(directory)/\(fileName)" }

    /// The file in `attachments/` a link points at, or nil if it points elsewhere.
    /// Accepts `../attachments/x`, `attachments/x` and percent-encoded names.
    public static func fileName(fromSource source: String) -> String? {
        var s = Substring(source)
        if s.hasPrefix("../") { s = s.dropFirst(3) } else if s.hasPrefix("./") { s = s.dropFirst(2) }
        guard s.hasPrefix(directory + "/") else { return nil }
        let rest = String(s.dropFirst(directory.count + 1))
        let name = rest.removingPercentEncoding ?? rest
        return isInside(name) ? name : nil
    }

    /// Whether a name stays inside `attachments/`. Names come from links in notes, which anyone can write.
    public static func isInside(_ fileName: String) -> Bool {
        fileName.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    // MARK: New files

    /// The directory in `attachments/` for the files of a note.
    ///
    /// - Parameter folders: the names of the folder the note is in and those around it, outermost first.
    public static func directory(folders: [String], title: String, created: LocalDate) -> String {
        var path = parts(folders, title, created)
        // That name is for the pictures of todos (`isOfTodo`), on a disk that ignores case too.
        if path[0].lowercased() == todos.lowercased() { path[0] += "-Notes" }
        return path.joined(separator: "/")
    }

    /// The directory in `attachments/` for the pictures of a todo.
    public static func directory(ofTodoIn project: String?, title: String, created: LocalDate) -> String {
        ([todos] + parts(project.map { [$0] } ?? [], title, created)).joined(separator: "/")
    }

    private static let todos = "Todos"

    /// Whether the file was added to a todo, rather than to a note.
    public static func isOfTodo(_ fileName: String) -> Bool {
        fileName.hasPrefix(todos + "/") && !isLocked(fileName: fileName)
    }

    private static func parts(_ parents: [String], _ title: String, _ created: LocalDate) -> [String] {
        let last = component(title)
        return parents.map { component($0) }.map { $0.isEmpty ? "Untitled" : $0 } + [last.isEmpty ? "Untitled-\(created)" : last]
    }

    /// A new, unique file name that keeps the original name and extension (`Report-3f2a91bc.pdf`).
    public static func newFileName(_ name: String, extension ext: String) -> String {
        let stem = component(name), id = UUID().uuidString.prefix(8).lowercased()
        return (stem.isEmpty ? "File" : stem) + "-" + id + suffix(ext)
    }

    /// A new, unique file name that says nothing about the file (`<UUID>.png.locked`), for locked notes.
    public static func newLockedFileName(extension ext: String) -> String {
        UUID().uuidString + suffix(ext) + "." + lockedExtension
    }

    private static func suffix(_ ext: String) -> String {
        let clean = ext.lowercased().filter { $0.isLetter || $0.isNumber }
        return clean.isEmpty ? "" : ".\(clean.prefix(10))"
    }

    /// Text as one part of a path: letters and digits of any language, and hyphens for all else. So links need no
    /// escaping, and a title like "Tod.app" doesn't become a directory that Finder shows as an app.
    static func component(_ text: String, maxBytes: Int = 80) -> String {
        var out = ""
        for c in text.precomposedStringWithCanonicalMapping {
            if c.isLetter || c.isNumber || c == "_" { out.append(c) } else if !out.isEmpty, !out.hasSuffix("-") { out.append("-") }
        }
        while out.utf8.count > maxBytes || out.hasSuffix("-") { out.removeLast() }
        return out
    }

    /// Whether the last part of the path was made by the app and is found only once, so that a file someone moved
    /// to another directory can be recognised by it.
    public static func hasUniqueName(_ fileName: String) -> Bool {
        lastPart(fileName).contains(/^[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}(\.|$)|-[0-9a-f]{8}(\.[^.]+)?$/)
    }

    static func lastPart(_ fileName: String) -> String { (fileName as NSString).lastPathComponent }

    /// File extensions shown inline as pictures; other files appear as a file chip.
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp"]

    public static func isImage(fileName: String) -> Bool {
        imageExtensions.contains((openedName(fileName) as NSString).pathExtension.lowercased())
    }

    /// Added to the name of a file that is encrypted because its note is locked (`<UUID>.png.locked`).
    public static let lockedExtension = "locked"

    public static func isLocked(fileName: String) -> Bool { fileName.hasSuffix("." + lockedExtension) }

    /// The name without the mark of an encrypted file.
    public static func openedName(_ fileName: String) -> String {
        isLocked(fileName: fileName) ? String(fileName.dropLast(lockedExtension.count + 1)) : fileName
    }

    /// The attachment files a Markdown body links to.
    public static func referenced(inMarkdown markdown: String) -> Set<String> {
        guard markdown.contains(directory + "/") else { return [] }
        var out = Set<String>()
        for m in markdown.matches(of: /\]\(<?([^)>\s]*attachments\/[^)>\s]+)>?\)/) {
            if let name = fileName(fromSource: String(m.output.1)) { out.insert(name) }
        }
        return out
    }

    /// The attachment files a record links to: in its body, and in the comments of a todo.
    public static func referenced(in file: RecordFile) -> Set<String> {
        TodoComment.list(file.frontMatter["comments"]).reduce(into: referenced(inMarkdown: file.body)) {
            $0.formUnion(referenced(inMarkdown: $1.text))
        }
    }

    /// Those of the files a text mentions in any way. For deciding what may be deleted, so it accepts more than
    /// `referenced`: links with a title, HTML and other forms written by hand count too, and so does a file of the
    /// same name in another directory, where it may have been moved.
    public static func mentioned(_ names: Set<String>, in text: String) -> Set<String> {
        guard !names.isEmpty, text.contains(directory + "/") else { return [] }
        return names.filter { path in
            let name = lastPart(path)
            let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
            return Set([name, encoded]).contains { text.range(of: $0, options: .caseInsensitive) != nil }
        }
    }

    /// The names shown for the files a text links to (file → "Report final.pdf"). Pictures have none.
    public static func shownNames(inMarkdown markdown: String) -> [String: String] {
        guard markdown.contains(directory + "/") else { return [:] }
        var out: [String: String] = [:]
        for block in BlockDocument(markdown: markdown).blocks {
            if case .file(let source, let name) = block.kind, let file = fileName(fromSource: source) { out[file] = name }
        }
        return out
    }

    /// Points the links to some attachments at other files (old name → new name).
    public static func renaming(_ names: [String: String], inMarkdown markdown: String) -> String {
        guard !names.isEmpty, markdown.contains(directory + "/") else { return markdown }
        return markdown.replacing(/\]\(<?([^)>\s]*attachments\/[^)>\s]+)>?\)/) { m -> String in
            guard let new = fileName(fromSource: String(m.output.1)).flatMap({ names[$0] }) else { return String(m.output.0) }
            return "](" + source(fileName: new) + ")"
        }
    }
}

/// Links from one note to another (PLAN.md 3.1, "wiki links").
///
/// Tod writes them as ordinary Markdown links to the other note's file,
/// `[Title](../notes/<id>.md)`: stable when the note is renamed, and they open the right file in
/// any Markdown app. `[[Title]]` links written by hand or imported (Obsidian) are understood too,
/// matched by title.
public enum NoteLinks {
    public static func destination(noteID: String) -> String { "../notes/\(noteID).md" }

    /// The note a link destination points at, if it is a note link.
    public static func noteID(fromDestination link: String) -> String? {
        guard let m = link.wholeMatch(of: /(?:\.\.\/|\.\/)?notes\/([A-Za-z0-9][A-Za-z0-9._-]*)\.md/) else { return nil }
        return String(m.output.1)
    }

    /// The title in raw `[[Title]]` or `[[Title|shown text]]` text.
    public static func wikiTitle(_ raw: String) -> String? {
        guard let m = raw.wholeMatch(of: /\[\[([^\[\]|\n]+)(?:\|[^\[\]\n]*)?\]\]/) else { return nil }
        let title = m.output.1.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }

    /// What a note links to: note IDs and `[[titles]]`.
    public struct References: Equatable, Sendable {
        public var noteIDs: [String] = []
        public var titles: [String] = []
        public var isEmpty: Bool { noteIDs.isEmpty && titles.isEmpty }

        /// For the index: `id:<id>` and `title:<lowercased title>`.
        public var keys: [String] { noteIDs.map { "id:" + $0 } + titles.map { "title:" + $0.lowercased() } }
    }

    public static func references(inMarkdown markdown: String) -> References {
        guard markdown.contains("notes/") || markdown.contains("[[") else { return References() }
        var out = References()
        var seenIDs = Set<String>(), seenTitles = Set<String>()
        for block in BlockDocument(markdown: markdown).blocks where block.kind.hasInlineMarks {
            for run in block.content.runs {
                if let link = run.link, let id = noteID(fromDestination: link), seenIDs.insert(id).inserted {
                    out.noteIDs.append(id)
                }
                if run.marks.contains(.raw), run.text.hasPrefix("[["), let title = wikiTitle(run.text),
                   seenTitles.insert(title.lowercased()).inserted {
                    out.titles.append(title)
                }
            }
        }
        return out
    }

    /// The index keys that mean "links to this note".
    public static func keys(pointingTo noteID: String, title: String) -> Set<String> {
        var keys: Set<String> = ["id:" + noteID]
        let t = title.trimmingCharacters(in: .whitespaces).lowercased()
        if !t.isEmpty { keys.insert("title:" + t) }
        return keys
    }
}
