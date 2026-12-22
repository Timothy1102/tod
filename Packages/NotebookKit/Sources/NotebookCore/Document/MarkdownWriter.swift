import Foundation

/// `BlockDocument` → Markdown. Deterministic, and `MarkdownParser` reads the output back to
/// the same document (tested). Escapes only where a character would otherwise change meaning,
/// so files stay pleasant to read and edit by hand.
public enum MarkdownWriter {
    /// Spaces per list nesting level.
    static let indentWidth = 4

    /// Inline Markdown for text inside one paragraph (copying part of a line).
    public static func inline(_ text: InlineText) -> String {
        InlineWriter.write(text, context: .paragraph)
    }

    /// Remembers the text of each paragraph between writes of one document, so that saving a long note
    /// only works out the paragraphs that changed.
    public final class Cache {
        struct Key: Hashable { var text: InlineText; var context: InlineWriter.Context }
        private var last: [Key: String] = [:]
        private var current: [Key: String] = [:]

        public init() {}

        func text(_ content: InlineText, _ context: InlineWriter.Context) -> String {
            let key = Key(text: content, context: context)
            if let known = current[key] { return known }
            let text = last[key] ?? InlineWriter.write(content, context: context)
            current[key] = text
            return text
        }

        /// Forgets paragraphs the document no longer has.
        func finish() {
            last = current
            current = [:]
        }
    }

    public static func write(_ document: BlockDocument, cache: Cache? = nil) -> String {
        defer { cache?.finish() }
        var lines: [String] = []
        var hasContent = false
        var lastWasList = false
        var gaps = 0
        let numbers = ListNumbering.numbers(document.blocks.map { ListNumbering.Item($0) })

        for (index, block) in document.blocks.enumerated() {
            if block.isEmptyParagraph {
                gaps += 1
                continue
            }
            let separator = hasContent ? (lastWasList && block.kind.isList ? 0 : 1) : 0
            lines.append(contentsOf: repeatElement("", count: separator + gaps))
            gaps = 0
            lines.append(contentsOf: render(block, number: numbers[index] ?? 1, cache: cache))
            hasContent = true
            lastWasList = block.kind.isList
        }
        // Trailing empty paragraphs are dropped: a file ends with exactly one newline.
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    static func render(_ block: Block, number: Int, cache: Cache? = nil) -> [String] {
        let anchor = block.id.map { "^\($0)" }

        func content(_ context: InlineWriter.Context) -> [String] {
            var text = cache?.text(block.content, context) ?? InlineWriter.write(block.content, context: context)
            if let anchor { text += text.isEmpty ? anchor : " " + anchor }
            return text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        }

        func prefixed(_ first: String, _ rest: String, _ lines: [String]) -> [String] {
            lines.enumerated().map { k, l in
                if k == 0 { return l.isEmpty ? trimmedTrailing(first) : first + l }
                return l.isEmpty ? "" : rest + l
            }
        }

        let pad = String(repeating: " ", count: block.indent * indentWidth)
        switch block.kind {
        case .paragraph:
            return content(.paragraph)
        case .heading(let level):
            let hashes = String(repeating: "#", count: min(max(level, 1), 6))
            let text = content(.heading).joined(separator: " ")
            return [text.isEmpty ? hashes : hashes + " " + text]
        case .bullet:
            return prefixed(pad + "- ", pad + "  ", content(.listItem))
        case .numbered:
            let marker = "\(number). "
            return prefixed(pad + marker, pad + String(repeating: " ", count: marker.count), content(.listItem))
        case .checklist(let checked):
            return prefixed(pad + (checked ? "- [x] " : "- [ ] "), pad + "  ", content(.checklist))
        case .quote:
            return content(.paragraph).map { $0.isEmpty ? ">" : "> " + $0 }
        case .code(let language):
            let code = block.content.plainText
            let longest = code.split(separator: "\n" as Character, omittingEmptySubsequences: false)
                .map { (line: Substring) in line.drop { $0 == " " }.prefix { $0 == "`" }.count }
                .max() ?? 0
            let fence = String(repeating: "`", count: max(3, longest + 1))
            let lang = language.split(separator: " ").first.map(String.init) ?? ""
            return [fence + lang] + (code.isEmpty ? [] : code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)) + [fence]
        case .divider:
            return ["---"]
        case .image(let source, let alt):
            return ["![" + label(alt) + "](" + InlineWriter.destination(source) + ")" + (anchor.map { " " + $0 } ?? "")]
        case .file(let source, let name):
            return ["[" + label(name) + "](" + InlineWriter.destination(source) + ")" + (anchor.map { " " + $0 } ?? "")]
        }
    }

    /// Image alt text and file names: one line, with the characters that would end the label escaped.
    static func label(_ s: String) -> String {
        var out = ""
        for c in s {
            switch c {
            case "\\", "[", "]": out += "\\" + String(c)
            case "\n", "\r", "\u{2028}": out += " "
            default: out.append(c)
            }
        }
        return out
    }

    private static func trimmedTrailing(_ s: String) -> String {
        var s = s
        while s.hasSuffix(" ") { s.removeLast() }
        return s
    }
}

/// Numbers for numbered list items, shared by the writer and the editor so both show the
/// same numbers. A run of numbered items at one level counts up; nested items, other list
/// kinds at deeper levels and empty paragraphs don't interrupt it.
public enum ListNumbering {
    public struct Item: Sendable {
        public var isList: Bool
        public var isNumbered: Bool
        public var indent: Int
        public var isEmptyParagraph: Bool

        public init(isList: Bool, isNumbered: Bool, indent: Int, isEmptyParagraph: Bool) {
            self.isList = isList
            self.isNumbered = isNumbered
            self.indent = indent
            self.isEmptyParagraph = isEmptyParagraph
        }

        init(_ b: Block) {
            self.init(isList: b.kind.isList, isNumbered: b.kind == .numbered, indent: b.indent, isEmptyParagraph: b.isEmptyParagraph)
        }
    }

    public static func numbers(_ items: [Item]) -> [Int?] {
        var counters: [Int: Int] = [:]
        return items.map { item in
            if item.isEmptyParagraph { return nil }
            guard item.isList else {
                counters.removeAll()
                return nil
            }
            counters = counters.filter { $0.key <= item.indent }
            if item.isNumbered {
                let n = (counters[item.indent] ?? 0) + 1
                counters[item.indent] = n
                return n
            }
            counters[item.indent] = nil
            return nil
        }
    }
}

// MARK: - Inline

enum InlineWriter {
    enum Context { case paragraph, heading, listItem, checklist }

    /// Nesting order when several marks open at once (outermost first).
    private static let order: [InlineMarks] = [.bold, .italic, .strikethrough, .highlight, .underline]

    private struct Cell {
        var char: Character
        var marks: InlineMarks
        var link: String?
    }

    static func write(_ text: InlineText, context: Context) -> String {
        var cells: [Cell] = []
        for run in text.runs {
            for ch in run.text { cells.append(Cell(char: ch, marks: run.marks, link: run.link)) }
        }
        guard !cells.isEmpty else { return "" }
        normalize(&cells)

        // Markdown can't express every combination of marks next to punctuation. Check the
        // output reads back the same; if not, give up marks until it does. The text itself
        // always survives.
        let expected = InlineText(cells.map { InlineRun(String($0.char), $0.marks, link: $0.link) })
        let delimited: InlineMarks = [.italic, .strikethrough, .highlight, .bold]
        let fallbacks: [(marks: InlineMarks, links: Bool)] = [
            ([], false), (.italic, false), (.strikethrough, false), (.highlight, false), (.bold, false),
            (delimited, false), (delimited.union(.underline), false), (delimited.union(.underline), true),
            (delimited.union([.underline, .code]), true),
        ]
        for (dropped, dropLinks) in fallbacks {
            var attempt = cells
            for k in attempt.indices {
                attempt[k].marks.subtract(dropped)
                if dropLinks { attempt[k].link = nil }
            }
            let out = render(attempt, context: context)
            let want = dropped.isEmpty && !dropLinks ? expected : InlineText(attempt.map { InlineRun(String($0.char), $0.marks, link: $0.link) })
            if MarkdownParser.parseInline(out) == want { return out }
        }
        // Last resort: plain text with every ASCII punctuation character escaped.
        var out = ""
        for c in cells.map(\.char) {
            if c.isASCIIPunctuation { out += "\\" }
            out.append(c)
        }
        return out
    }

    private static func render(_ cells: [Cell], context: Context) -> String {
        let escapes = escapePositions(cells, context: context)

        // Back to runs.
        var runs: [(range: Range<Int>, marks: InlineMarks, link: String?)] = []
        var start = 0
        for k in 1...cells.count {
            if k == cells.count || cells[k].marks != cells[start].marks || cells[k].link != cells[start].link {
                runs.append((start..<k, cells[start].marks, cells[start].link))
                start = k
            }
        }

        enum Open: Equatable {
            case mark(InlineMarks)
            case link(String)
        }
        var out = ""
        var stack: [Open] = []

        func close(_ o: Open) {
            switch o {
            case .mark(let m): out += closer(m)
            case .link(let url): out += "](" + destination(url) + ")"
            }
        }

        for run in runs {
            let wanted: [Open] = (run.link.map { [Open.link($0)] } ?? [])
                + order.filter { run.marks.contains($0) }.map { Open.mark($0) }
            // Close down to the first open item that no longer applies.
            if let firstStale = stack.firstIndex(where: { !wanted.contains($0) }) {
                for o in stack[firstStale...].reversed() { close(o) }
                stack.removeSubrange(firstStale...)
            }
            for o in wanted where !stack.contains(o) {
                switch o {
                case .link:
                    // "!" right before "[" would turn the link into an image.
                    if out.hasSuffix("!") && !out.hasSuffix("\\!") {
                        out.removeLast()
                        out += "\\!"
                    }
                    out += "["
                case .mark(let m): out += opener(m)
                }
                stack.append(o)
            }

            let chars = cells[run.range].map(\.char)
            if run.marks.contains(.raw) {
                out += String(chars)
            } else if run.marks.contains(.code) {
                out += codeSpan(String(chars))
            } else {
                for (offset, ch) in chars.enumerated() {
                    if escapes.contains(run.range.lowerBound + offset) { out += "\\" }
                    out.append(ch)
                }
            }
        }
        for o in stack.reversed() { close(o) }
        return out
    }

    private static func opener(_ m: InlineMarks) -> String {
        switch m {
        case .bold: "**"
        case .italic: "*"
        case .strikethrough: "~~"
        case .highlight: "=="
        case .underline: "<u>"
        default: ""
        }
    }

    private static func closer(_ m: InlineMarks) -> String {
        m == .underline ? "</u>" : opener(m)
    }

    static func destination(_ url: String) -> String {
        if url.isEmpty || url.contains(where: { $0.isWhitespace || $0 == "(" || $0 == ")" || $0 == "<" || $0 == ">" }) {
            let escaped = url.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "<", with: "\\<").replacingOccurrences(of: ">", with: "\\>")
            return "<" + escaped + ">"
        }
        return url
    }

    private static func codeSpan(_ code: String) -> String {
        var longest = 0, current = 0
        for ch in code {
            if ch == "`" { current += 1; longest = max(longest, current) } else { current = 0 }
        }
        let fence = String(repeating: "`", count: longest + 1)
        let needsPad = code.hasPrefix("`") || code.hasSuffix("`")
            || (code.count >= 2 && code.hasPrefix(" ") && code.hasSuffix(" ") && code.contains { $0 != " " })
        let pad = needsPad ? " " : ""
        return fence + pad + code + pad + fence
    }

    /// Delimited marks can't start or end on whitespace (the delimiter would not be read back
    /// as one), so edge whitespace loses those marks. Raw and code text keeps only what it can.
    private static func normalize(_ cells: inout [Cell]) {
        for k in cells.indices {
            if cells[k].marks.contains(.raw) { cells[k].marks = cells[k].marks.intersection([.raw, .bold, .italic, .strikethrough, .highlight, .underline]) }
        }
        for mark in [InlineMarks.bold, .italic, .strikethrough, .highlight] {
            var k = 0
            while k < cells.count {
                guard cells[k].marks.contains(mark) else { k += 1; continue }
                var end = k
                while end < cells.count, cells[end].marks.contains(mark) { end += 1 }
                var a = k, b = end - 1
                while a <= b, cells[a].char.isWhitespace { cells[a].marks.remove(mark); a += 1 }
                while b >= a, cells[b].char.isWhitespace { cells[b].marks.remove(mark); b -= 1 }
                k = end
            }
        }
        // Links can't span line breaks in a way that survives the block prefixes; keep them
        // but never let one start or end with a line break.
        for k in cells.indices where cells[k].char == "\n" {
            cells[k].marks.subtract([.code])
            if cells[k].link != nil {
                let prevLinked = k > 0 && cells[k - 1].link == cells[k].link
                let nextLinked = k + 1 < cells.count && cells[k + 1].link == cells[k].link
                if !(prevLinked && nextLinked) { cells[k].link = nil }
            }
        }
    }

    nonisolated(unsafe) private static let linkPattern = /\[[^\]]*\]\(/
    nonisolated(unsafe) private static let anchorPattern = /(?:^|[ \t])\^[A-Za-z0-9][A-Za-z0-9-]*[ \t]*$/
    nonisolated(unsafe) private static let orderedMarker = /[0-9]{1,9}[.)](?:[ \t]|$)/
    nonisolated(unsafe) private static let taskMarker = /\[[ xX]\](?:[ \t]|$)/

    /// Positions (in `cells`) that need a backslash.
    private static func escapePositions(_ cells: [Cell], context: Context) -> Set<Int> {
        var out = Set<Int>()
        let chars = cells.map(\.char)
        let n = chars.count
        func plain(_ k: Int) -> Bool { !cells[k].marks.contains(.raw) && !cells[k].marks.contains(.code) }
        func sameRun(_ a: Int, _ b: Int) -> Bool {
            b >= 0 && b < n && cells[a].marks == cells[b].marks && cells[a].link == cells[b].link
        }
        func isWS(_ k: Int) -> Bool { k < 0 || k >= n || chars[k].isWhitespace }
        func isAlnum(_ k: Int) -> Bool { k >= 0 && k < n && (chars[k].isLetter || chars[k].isNumber) }

        for k in 0..<n where plain(k) {
            let c = chars[k]
            let edge = !sameRun(k, k - 1) || !sameRun(k, k + 1)
            let inLink = cells[k].link != nil
            switch c {
            case "\\":
                if k + 1 >= n || chars[k + 1] == "\n" || chars[k + 1].isASCIIPunctuation || !sameRun(k, k + 1) { out.insert(k) }
            case "*":
                if !(isWS(k - 1) && isWS(k + 1)) || edge { out.insert(k) }
            case "_":
                if !(isAlnum(k - 1) && isAlnum(k + 1)) || edge { out.insert(k) }
            case "`":
                out.insert(k)
            case "~", "=":
                if (k > 0 && chars[k - 1] == c) || (k + 1 < n && chars[k + 1] == c) || edge { out.insert(k) }
            case "<":
                if k + 1 < n, chars[k + 1].isLetter || chars[k + 1] == "/" || chars[k + 1] == "!" || chars[k + 1] == "?" { out.insert(k) } else if edge { out.insert(k) }
            case "[":
                if inLink || edge || (k + 1 < n && chars[k + 1] == "[" && !sameRun(k, k + 1)) {
                    out.insert(k)
                } else if String(chars[k..<min(n, k + 2000)]).prefixMatch(of: linkPattern) != nil {
                    out.insert(k)
                }
            case "]":
                if inLink { out.insert(k) }
            case "!":
                if k + 1 < n, chars[k + 1] == "[" { out.insert(k) }
            default:
                break
            }
        }

        // Line starts: anything the block parser would read as a block marker.
        var lineStart = 0
        while lineStart < n {
            var lineEnd = lineStart
            while lineEnd < n, chars[lineEnd] != "\n" { lineEnd += 1 }
            if lineStart < lineEnd, plain(lineStart) {
                let line = String(chars[lineStart..<lineEnd])
                let first = chars[lineStart]
                if first == "#" && (line.drop { $0 == "#" }.first.map { $0 == " " || $0 == "\t" } ?? true) && line.prefix(while: { $0 == "#" }).count <= 6 {
                    out.insert(lineStart)
                } else if first == ">" {
                    out.insert(lineStart)
                } else if (first == "-" || first == "+" || first == "*") && (line.count == 1 || line.dropFirst().first == " " || line.dropFirst().first == "\t") {
                    out.insert(lineStart)
                } else if first.isNumber, line.prefixMatch(of: orderedMarker) != nil {
                    let digits = line.prefix { $0.isNumber }.count
                    out.insert(lineStart + digits)
                } else if first == "-" || first == "_" || first == "*" {
                    if line.allSatisfy({ $0 == first || $0 == " " || $0 == "\t" }) && line.filter({ $0 == first }).count >= 3 {
                        out.insert(lineStart)
                    }
                }
                // "[ ] " at the start of a bullet would turn it into a checklist item.
                if lineStart == 0, context == .listItem, first == "[", line.prefixMatch(of: taskMarker) != nil {
                    out.insert(lineStart)
                }
            }
            lineStart = lineEnd + 1
        }

        // A trailing " ^word" would be read as the block's anchor.
        let whole = String(chars)
        if let m = whole.firstMatch(of: anchorPattern) {
            let caret = whole[m.range].firstIndex(of: "^")!
            let k = whole.distance(from: whole.startIndex, to: caret)
            if plain(k) { out.insert(k) }
        }
        // Headings: a trailing " #" run would be read as a closing sequence.
        if context == .heading, let last = chars.last, last == "#" {
            var k = n - 1
            while k > 0, chars[k - 1] == "#" { k -= 1 }
            if k == 0 || chars[k - 1] == " " || chars[k - 1] == "\t", plain(k) { out.insert(k) }
        }
        return out
    }
}
