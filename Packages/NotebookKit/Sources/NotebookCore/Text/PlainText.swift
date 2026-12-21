import Foundation

/// Plain-text projections of Markdown bodies, for search, list previews and (later) AI.
///
/// Deliberately simple and line-based; the full block parser arrives with the editor (Phase 3).
public enum PlainText {
    public static func from(markdown: String) -> String {
        var lines: [String] = []
        var inFence = false
        for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            if inFence { lines.append(line); continue }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" { continue }
            line = trimmed
            line = line.replacing(/^#{1,6}\s+/, with: "")
            line = line.replacing(/^>\s?/, with: "")
            line = line.replacing(/^([-*+]|\d+[.)])\s+(\[[ xX]\]\s+)?/, with: "")
            line = line.replacing(/\s\^[A-Za-z0-9-]+$/, with: "")
            line = line.replacing(/!\[[^\]]*\]\([^)]*\)/, with: "")
            line = line.replacing(/\[([^\]]*)\]\([^)]*\)/) { String($0.output.1) }
            line = line.replacing(/\[\[([^\]|]*)(\|[^\]]*)?\]\]/) { String($0.output.1) }
            line = line.replacing(/<\/?u>/, with: "")
            for mark in ["**", "__", "==", "~~", "`"] {
                line = line.replacingOccurrences(of: mark, with: "")
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A short single-line snippet, skipping a first line equal to the title.
    public static func preview(markdown: String, title: String, maxLength: Int = 160) -> String {
        let text = from(markdown: markdown)
        var parts = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let first = parts.first, first == title.trimmingCharacters(in: .whitespaces) { parts.removeFirst() }
        let joined = parts.joined(separator: " ")
        return joined.count > maxLength ? String(joined.prefix(maxLength - 1)) + "…" : joined
    }
}
