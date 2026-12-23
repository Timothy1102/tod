import Foundation

/// Plain-text projections of Markdown bodies, for search, list previews and (later) AI.
public enum PlainText {
    /// The text a reader sees: one line per block (code blocks keep their lines), without
    /// Markdown markers, escapes, anchors, images or HTML.
    public static func from(markdown: String) -> String {
        BlockDocument(markdown: markdown).blocks.compactMap { block -> String? in
            switch block.kind {
            case .divider:
                return nil
            case .code:
                return block.content.plainText
            case .image(_, let alt):
                return alt.isEmpty ? nil : alt
            case .file(_, let name):
                return name
            default:
                let text = block.content.runs.map { $0.marks.contains(.raw) ? readable(raw: $0.text) : $0.text }.joined()
                    .trimmingCharacters(in: .whitespaces)
                return text.isEmpty ? nil : text
            }
        }
        .joined(separator: "\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Text kept as written (images, wiki links, autolinks, HTML) as a reader sees it.
    static func readable(raw: String) -> String {
        var s = raw
        s = s.replacing(/!\[[^\]]*\]\([^)]*\)/, with: "")
        s = s.replacing(/\[\[([^\]|]*)(?:\|([^\]]*))?\]\]/) { m in String(m.output.2 ?? m.output.1) }
        s = s.replacing(/<!--[\s\S]*?-->/, with: "")
        s = s.replacing(/<([A-Za-z][A-Za-z0-9+.-]*:[^<>\s]*)>/) { String($0.output.1) }
        s = s.replacing(/<\/?[A-Za-z][^<>]*>/, with: "")
        return s
    }

    /// A short single-line snippet, skipping a first line equal to the title.
    public static func preview(markdown: String, title: String, maxLength: Int = 160) -> String {
        preview(plainText: from(markdown: markdown), title: title, maxLength: maxLength)
    }

    /// The same from text that `from(markdown:)` already made.
    public static func preview(plainText text: String, title: String, maxLength: Int = 160) -> String {
        // The start is enough: a preview is short.
        let start = text.prefix(title.count + 20 * maxLength)
        var parts = start.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let first = parts.first, first == title.trimmingCharacters(in: .whitespaces) { parts.removeFirst() }
        // Lines that end a sentence run on; others ("Boxes", "Tape") need something between them.
        let joined = parts.reduce(into: "") { out, part in
            if let last = out.last { out += ".,;:!?…".contains(last) ? " " : " · " }
            out += part
        }
        return joined.count > maxLength ? String(joined.prefix(maxLength - 1)) + "…" : joined
    }
}
