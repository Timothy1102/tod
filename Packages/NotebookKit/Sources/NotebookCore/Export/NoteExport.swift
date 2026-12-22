import Foundation

/// One note turned into something to hand to another app: clean Markdown, plain text, or HTML
/// (the input for PDF). Pure functions, so every format is unit-tested without a UI.
///
/// The title is a separate field in Notebook, so every format starts with it as a heading,
/// unless the body already starts with that heading. `^id` anchors (links to todos) are left out:
/// they mean nothing outside Notebook.
public enum NoteExport {
    public enum Format: String, Sendable, Hashable, CaseIterable, Codable {
        case markdown, pdf, plainText

        public var fileExtension: String {
            switch self {
            case .markdown: "md"
            case .pdf: "pdf"
            case .plainText: "txt"
            }
        }
    }

    /// The note as a document with the title as its first heading, and without anchors.
    public static func document(title: String, markdown: String) -> BlockDocument {
        var doc = BlockDocument(markdown: markdown)
        for i in doc.blocks.indices { doc.blocks[i].id = nil }
        // Leading empty paragraphs would become blank lines before the content.
        while let first = doc.blocks.first, first.isEmptyParagraph { doc.blocks.removeFirst() }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return doc }
        if let first = doc.blocks.first, case .heading = first.kind,
           first.content.plainText.trimmingCharacters(in: .whitespaces) == title {
            return doc
        }
        doc.blocks.insert(Block(.heading(1), text: title), at: 0)
        return doc
    }

    /// Markdown without front matter, starting with `# Title`.
    public static func markdown(title: String, markdown: String) -> String {
        document(title: title, markdown: markdown).markdown
    }

    /// Readable text: list markers, numbers and checkboxes are kept as characters, formatting is dropped.
    public static func plainText(title: String, markdown: String) -> String {
        let doc = document(title: title, markdown: markdown)
        let numbers = ListNumbering.numbers(doc.blocks.map { ListNumbering.Item($0) })
        var lines: [String] = []
        var lastWasList = false
        for (i, block) in doc.blocks.enumerated() {
            if block.isEmptyParagraph {
                lines.append("")
                lastWasList = false
                continue
            }
            if !lines.isEmpty, !(lastWasList && block.kind.isList), lines.last != "" { lines.append("") }
            let pad = String(repeating: "    ", count: block.indent)
            let text = readableText(block.content)
            func prefixed(_ marker: String) -> [String] {
                text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { k, l in
                    k == 0 ? pad + marker + l : pad + String(repeating: " ", count: marker.count) + l
                }
            }
            switch block.kind {
            case .paragraph: lines.append(contentsOf: text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
            case .heading(let level):
                lines.append(text)
                if level <= 2 { lines.append(String(repeating: level == 1 ? "=" : "-", count: max(3, min(text.count, 60)))) }
            case .bullet: lines.append(contentsOf: prefixed("• "))
            case .numbered: lines.append(contentsOf: prefixed("\(numbers[i] ?? 1). "))
            case .checklist(let checked): lines.append(contentsOf: prefixed(checked ? "☑ " : "☐ "))
            case .quote: lines.append(contentsOf: text.split(separator: "\n", omittingEmptySubsequences: false).map { "  " + $0 })
            case .code: lines.append(contentsOf: block.content.plainText.split(separator: "\n", omittingEmptySubsequences: false).map { "    " + $0 })
            case .divider: lines.append("———")
            case .image(_, let alt): lines.append(alt.isEmpty ? String(localized: "[Image]") : String(localized: "[Image: \(alt)]"))
            case .file(_, let name): lines.append(String(localized: "[File: \(name)]"))
            }
            lastWasList = block.kind.isList
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A standalone HTML page, styled for print. Used to make PDFs.
    /// - Parameter attachmentURL: where an image's file is, so it can be shown; images it can't find
    ///   appear as their description.
    public static func html(title: String, markdown: String, attachmentURL: ((String) -> URL?)? = nil) -> String {
        let doc = document(title: title, markdown: markdown)
        let numbers = ListNumbering.numbers(doc.blocks.map { ListNumbering.Item($0) })
        var body = ""
        var openLists: [String] = [] // "ul" or "ol", one per open nesting level

        func closeLists(to depth: Int) {
            while openLists.count > depth { body += "</\(openLists.removeLast())>\n" }
        }

        for (i, block) in doc.blocks.enumerated() {
            if block.isEmptyParagraph { continue }
            if block.kind.isList {
                let tag = block.kind == .numbered ? "ol" : "ul"
                closeLists(to: block.indent + 1)
                if openLists.count == block.indent + 1, openLists.last != tag { closeLists(to: block.indent) }
                while openLists.count < block.indent + 1 {
                    let isLast = openLists.count == block.indent
                    let t = isLast ? tag : "ul"
                    if isLast, t == "ol", let n = numbers[i], n != 1 {
                        body += "<ol start=\"\(n)\">\n"
                    } else {
                        body += "<\(t)\(t == "ul" && !isLast ? " class=\"plain\"" : "")>\n"
                    }
                    openLists.append(t)
                }
                let inner = inlineHTML(block.content)
                switch block.kind {
                case .checklist(let checked):
                    body += "<li class=\"task\(checked ? " done" : "")\"><span class=\"box\">\(checked ? "☑" : "☐")</span> <span class=\"text\">\(inner)</span></li>\n"
                default:
                    body += "<li>\(inner)</li>\n"
                }
                continue
            }
            closeLists(to: 0)
            switch block.kind {
            case .paragraph: body += "<p>\(inlineHTML(block.content))</p>\n"
            case .heading(let level):
                let l = min(max(level, 1), 6)
                body += "<h\(l)>\(inlineHTML(block.content))</h\(l)>\n"
            case .quote: body += "<blockquote><p>\(inlineHTML(block.content))</p></blockquote>\n"
            case .code: body += "<pre><code>\(escape(block.content.plainText))</code></pre>\n"
            case .divider: body += "<hr>\n"
            case .image(let source, let alt):
                if let url = attachmentURL?(source) ?? URL(string: source).flatMap({ isSafeLink(source) ? $0 : nil }) {
                    body += "<p class=\"image\"><img src=\"\(escape(url.absoluteString))\" alt=\"\(escape(alt))\"></p>\n"
                } else {
                    body += "<p class=\"missing\">\(escape(alt.isEmpty ? String(localized: "[Image]") : String(localized: "[Image: \(alt)]")))</p>\n"
                }
            case .file(_, let name): body += "<p class=\"file\">📎 \(escape(name))</p>\n"
            case .bullet, .numbered, .checklist: break
            }
        }
        closeLists(to: 0)

        let pageTitle = escape(title.trimmingCharacters(in: .whitespacesAndNewlines))
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <title>\(pageTitle)</title>
        <style>
        body { font-family: -apple-system, "Helvetica Neue", sans-serif; font-size: 12pt; line-height: 1.45; color: #1d1d1f; }
        h1 { font-size: 22pt; margin: 0 0 10pt; }
        h2 { font-size: 17pt; margin: 16pt 0 6pt; }
        h3, h4, h5, h6 { font-size: 14pt; margin: 14pt 0 4pt; }
        p { margin: 0 0 8pt; }
        ul, ol { margin: 0 0 8pt; padding-left: 22pt; }
        ul.plain { list-style: none; }
        li.task { list-style: none; margin-left: -18pt; }
        li.done { color: #86868b; }
        li.done .text { text-decoration: line-through; }
        .box { font-family: "Apple Symbols", sans-serif; }
        blockquote { margin: 0 0 8pt; padding-left: 10pt; border-left: 3pt solid #d2d2d7; color: #515154; }
        pre { font-family: Menlo, monospace; font-size: 10pt; background: #f5f5f7; padding: 8pt; white-space: pre-wrap; }
        code { font-family: Menlo, monospace; font-size: 10.5pt; }
        mark { background: #fff3a3; }
        hr { border: none; border-top: 1pt solid #d2d2d7; margin: 12pt 0; }
        a { color: #0066cc; }
        img { max-width: 100%; }
        .missing, .file { color: #515154; }
        </style>
        </head>
        <body>
        \(body)</body>
        </html>

        """
    }

    // MARK: Inline

    /// Run text as a reader sees it: raw Markdown (images, wiki links, HTML) reduced to its text.
    static func readableText(_ text: InlineText) -> String {
        text.runs.map { $0.marks.contains(.raw) ? PlainText.readable(raw: $0.text) : $0.text }.joined()
    }

    static func inlineHTML(_ text: InlineText) -> String {
        var out = ""
        for run in text.runs {
            var s = escape(run.marks.contains(.raw) ? PlainText.readable(raw: run.text) : run.text)
                .replacingOccurrences(of: "\n", with: "<br>")
            if run.marks.contains(.code) { s = "<code>\(s)</code>" }
            if run.marks.contains(.highlight) { s = "<mark>\(s)</mark>" }
            if run.marks.contains(.underline) { s = "<u>\(s)</u>" }
            if run.marks.contains(.strikethrough) { s = "<s>\(s)</s>" }
            if run.marks.contains(.italic) { s = "<em>\(s)</em>" }
            if run.marks.contains(.bold) { s = "<strong>\(s)</strong>" }
            if let link = run.link, isSafeLink(link) { s = "<a href=\"\(escape(link))\">\(s)</a>" }
            out += s
        }
        return out
    }

    /// Only ordinary web and mail links become clickable in a PDF.
    static func isSafeLink(_ link: String) -> Bool {
        let l = link.lowercased()
        return l.hasPrefix("http://") || l.hasPrefix("https://") || l.hasPrefix("mailto:")
    }

    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(ch)
            }
        }
        return out
    }
}

/// Human-friendly file names for exports (titles instead of IDs).
public enum ExportFileName {
    /// A title made safe as a file name on macOS, iOS, Windows and Google Drive.
    public static func safe(_ title: String, fallback: String = "Untitled", maxLength: Int = 100) -> String {
        var s = ""
        for ch in title {
            if ch.isNewline || ch.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .control }) {
                s.append(" ")
            } else if "/\\:*?\"<>|".contains(ch) {
                s.append(ch == ":" || ch == "/" || ch == "\\" ? "-" : " ")
            } else {
                s.append(ch)
            }
        }
        s = s.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst() }
        while s.hasSuffix(".") || s.hasSuffix(" ") { s.removeLast() }
        if s.count > maxLength { s = String(s.prefix(maxLength)).trimmingCharacters(in: .whitespaces) }
        return s.isEmpty ? fallback : s
    }

    /// `name.ext`, or `name 2.ext`, `name 3.ext`… when `taken` already has it (compared case-insensitively,
    /// as the Mac and iPhone file systems do). Inserts the result into `taken`.
    public static func unique(_ name: String, ext: String?, taken: inout Set<String>) -> String {
        func full(_ base: String) -> String { ext.map { "\(base).\($0)" } ?? base }
        var candidate = full(name)
        var n = 2
        while taken.contains(candidate.lowercased()) {
            candidate = full("\(name) \(n)")
            n += 1
        }
        taken.insert(candidate.lowercased())
        return candidate
    }
}
