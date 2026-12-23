import Foundation

/// Where attachments live and how notes refer to them (PLAN.md 6.1): files in `attachments/`
/// at the root of the sync folder, written once and never modified, linked from a note as
/// `../attachments/<file>` (relative to `notes/<id>.md`, so the link also works in other apps).
public enum AttachmentPath {
    public static let directory = "attachments"

    /// The link a note uses for a file in `attachments/`.
    public static func source(fileName: String) -> String { "../\(directory)/\(fileName)" }

    /// The file name in `attachments/` a link points at, or nil if it points elsewhere.
    /// Accepts `../attachments/x`, `attachments/x` and percent-encoded names.
    public static func fileName(fromSource source: String) -> String? {
        var s = Substring(source)
        if s.hasPrefix("../") { s = s.dropFirst(3) } else if s.hasPrefix("./") { s = s.dropFirst(2) }
        guard s.hasPrefix(directory + "/") else { return nil }
        let rest = String(s.dropFirst(directory.count + 1))
        let name = rest.removingPercentEncoding ?? rest
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { return nil }
        return name
    }

    /// A new, unique file name keeping the original extension (`<UUID>.png`).
    public static func newFileName(extension ext: String) -> String {
        let clean = ext.lowercased().filter { $0.isLetter || $0.isNumber }
        return clean.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(clean.prefix(10))"
    }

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

    /// Those of the files a text mentions in any way. For deciding what may be deleted, so it accepts more than
    /// `referenced`: links with a title, HTML and other forms written by hand count too.
    public static func mentioned(_ names: Set<String>, in text: String) -> Set<String> {
        guard !names.isEmpty, text.contains(directory + "/") else { return [] }
        return names.filter { name in
            let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
            return Set([name, encoded]).contains { text.range(of: $0, options: .caseInsensitive) != nil }
        }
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
