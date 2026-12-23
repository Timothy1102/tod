import Foundation

/// Text with pictures below it: a todo's notes, or one of its comments.
///
/// In the file it is ordinary Markdown: the text, a blank line, and one `![](../attachments/…)` line per picture. The
/// text itself is edited as plain text, so the app takes the picture lines out of it and shows them on their own.
/// Picture lines written by hand between the text move below it with the next edit. Pictures from the web stay text.
public struct PicturedText: Sendable, Hashable {
    public struct Picture: Sendable, Hashable {
        /// The link to the file, as in a note (`AttachmentPath.source`).
        public var source: String
        public var alt: String

        public init(source: String, alt: String = "") {
            self.source = source
            self.alt = alt
        }

        /// Nil if the line holds anything else.
        init?(line: Substring) {
            guard line.contains(AttachmentPath.directory + "/"),
                  case .image(let source, let alt)? = MarkdownParser.attachment(onLine: line.trimmingCharacters(in: .whitespaces)),
                  AttachmentPath.fileName(fromSource: source) != nil else { return nil }
            self.init(source: source, alt: alt)
        }

        var line: String { "![" + MarkdownWriter.label(alt) + "](" + InlineWriter.destination(source) + ")" }
    }

    public var text: String
    public var pictures: [Picture]

    public init(text: String = "", pictures: [Picture] = []) {
        self.text = text
        self.pictures = pictures
    }

    /// Without pictures the text is the Markdown as it is. With them it is still exactly the text that was written,
    /// down to the last space, so that saving while someone types changes nothing under the cursor.
    public init(markdown: String) {
        self.init(text: markdown)
        guard markdown.contains(AttachmentPath.directory + "/") else { return }
        var lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)

        // The pictures at the end, and the blank line that sets them off.
        var below: [Picture] = [], end = lines.count
        for i in lines.indices.reversed() {
            if let picture = Picture(line: lines[i]) {
                below.insert(picture, at: 0)
                end = i
            } else if !lines[i].allSatisfy(\.isWhitespace) {
                break
            }
        }
        if !below.isEmpty {
            lines.removeSubrange(end...)
            if lines.last?.isEmpty == true { lines.removeLast() }
        }

        // Those between the text.
        var kept: [Substring] = [], skipsBlank = false
        for line in lines {
            if let picture = Picture(line: line) {
                pictures.append(picture)
                skipsBlank = kept.last?.isEmpty ?? true
            } else {
                if !(skipsBlank && line.isEmpty) { kept.append(line) }
                skipsBlank = false
            }
        }
        pictures += below
        if !pictures.isEmpty { text = kept.joined(separator: "\n") }
    }

    public var markdown: String {
        guard !pictures.isEmpty else { return text }
        return (text.isEmpty ? "" : text + "\n\n") + pictures.map(\.line).joined(separator: "\n") + "\n"
    }

    public var sources: [String] { pictures.map(\.source) }

    /// Nothing to read and nothing to see.
    public var isBlank: Bool { pictures.isEmpty && text.allSatisfy(\.isWhitespace) }
}

extension Todo {
    public var notes: PicturedText {
        get { PicturedText(markdown: body) }
        set { body = newValue.markdown }
    }
}

extension TodoComment {
    public var content: PicturedText { PicturedText(markdown: text) }
}
