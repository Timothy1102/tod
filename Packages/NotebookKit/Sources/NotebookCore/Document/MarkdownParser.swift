import Foundation

/// Markdown → `BlockDocument`.
///
/// Tolerant by design: any text opens, files edited by hand or by other tools included.
/// It reads CommonMark block structure plus task lists, and the extensions in PLAN.md 6.2
/// (`==highlight==`, `<u>underline</u>`, a trailing `^id`). Differences from CommonMark, chosen
/// so that files round-trip exactly through the editor:
/// - Line breaks inside a paragraph are kept as line breaks (as Obsidian and Bear do).
/// - Each blank line beyond the one that separates two blocks is an empty paragraph.
/// - Constructs the editor does not edit (images, `[[links]]`, inline HTML, tables) are kept as
///   text, marked `raw` where needed so they are written back unchanged.
public enum MarkdownParser {
    public static func parse(_ markdown: String) -> BlockDocument {
        var text = markdown.unicodeScalars.contains("\r") ? markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") : markdown
        if text.hasSuffix("\n") { text.removeLast() }
        if text.isEmpty { return BlockDocument() }
        var parser = BlockParser(lines: text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
        return BlockDocument(parser.run())
    }

    /// Inline Markdown → runs. Exposed for tests and for pasting.
    public static func parseInline(_ source: String) -> InlineText {
        var parser = InlineParser(source)
        return parser.run()
    }

    /// The image or file on a line that holds nothing else.
    static func attachment(onLine line: String) -> Block.Kind? { BlockParser.attachment(line) }
}

// MARK: - Blocks

private struct BlockParser {
    let lines: [String]
    var i = 0
    var blocks: [Block] = []
    var hasContent = false
    var lastWasList = false
    var blankRun = 0
    /// (column, level) of the list items above the current one, for nesting.
    var listStack: [(col: Int, level: Int)] = []

    init(lines: [String]) {
        self.lines = lines
    }

    mutating func run() -> [Block] {
        while i < lines.count {
            let line = lines[i]
            if isBlank(line) {
                blankRun += 1
                i += 1
                continue
            }
            for block in parseBlocks() { emit(block) }
        }
        return blocks
    }

    private mutating func emit(_ block: Block) {
        let separator = hasContent ? (lastWasList && block.kind.isList ? 0 : 1) : 0
        let gaps = max(blankRun - separator, 0)
        blocks.append(contentsOf: repeatElement(Block(), count: gaps))
        blankRun = 0
        blocks.append(block)
        hasContent = true
        lastWasList = block.kind.isList
        if !block.kind.isList { listStack.removeAll() }
    }

    /// Parses the block starting at line `i` and advances past it. Usually one block; a
    /// quote containing several paragraphs gives one block per paragraph.
    private mutating func parseBlocks() -> [Block] {
        let line = lines[i]
        let (col, rest) = leadingIndent(line)

        if let fence = Self.fenceOpen(rest) {
            i += 1
            var code: [String] = []
            while i < lines.count {
                let l = lines[i]
                if Self.isFenceClose(leadingIndent(l).rest, char: fence.char, length: fence.length) {
                    i += 1
                    break
                }
                code.append(stripIndent(l, upTo: col))
                i += 1
            }
            return [Block(.code(language: fence.info), text: code.joined(separator: "\n"))]
        }

        if Self.isThematicBreak(rest) {
            i += 1
            return [Block(.divider)]
        }

        if let (level, content) = Self.atxHeading(rest) {
            i += 1
            let (inline, id) = Self.inlineAndID(content)
            return [Block(.heading(level), inline, id: id)]
        }

        if rest.hasPrefix(">") {
            var groups: [[String]] = [[]]
            while i < lines.count {
                let (_, r) = leadingIndent(lines[i])
                if r.hasPrefix(">") {
                    var s = r.dropFirst()
                    if s.first == " " || s.first == "\t" { s = s.dropFirst() }
                    let content = String(s)
                    if isBlank(content) {
                        if !(groups.last?.isEmpty ?? true) { groups.append([]) }
                    } else {
                        groups[groups.count - 1].append(content.trimmingCharacters(in: .whitespaces))
                    }
                    i += 1
                } else if !isBlank(lines[i]) && !startsBlock(lines[i]) && !(groups.last?.isEmpty ?? true) {
                    groups[groups.count - 1].append(r.trimmingCharacters(in: .whitespaces))  // lazy continuation
                    i += 1
                } else {
                    break
                }
            }
            let nonEmpty = groups.filter { !$0.isEmpty }
            if nonEmpty.isEmpty { return [Block(.quote)] }
            return nonEmpty.map { g in
                let (inline, id) = Self.inlineAndID(Self.joinLines(g))
                return Block(.quote, inline, id: id)
            }
        }

        if let item = Self.listItem(line) {
            i += 1
            var contentLines = [item.content]
            while i < lines.count, !isBlank(lines[i]), !startsBlock(lines[i]) {
                contentLines.append(lines[i].trimmingCharacters(in: .whitespaces))
                i += 1
            }
            let level = listLevel(column: item.column)
            let (inline, id) = Self.inlineAndID(Self.joinLines(contentLines))
            return [Block(item.kind, inline, indent: level, id: id)]
        }

        // Paragraph.
        var contentLines = [rest.trimmingCharacters(in: .whitespaces)]
        i += 1
        while i < lines.count, !isBlank(lines[i]), !startsBlock(lines[i]) {
            contentLines.append(lines[i].trimmingCharacters(in: .whitespaces))
            i += 1
        }
        let source = Self.joinLines(contentLines)
        if contentLines.count == 1 {
            // An image or attachment on a line of its own (optionally with an anchor).
            var line = source, id: String?
            if let m = line.firstMatch(of: Self.anchorRegex) {
                id = String(m.output.1)
                line = String(line[..<m.range.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            if let kind = Self.attachment(line) { return [Block(kind, id: id)] }
        }
        let (inline, id) = Self.inlineAndID(source)
        return [Block(.paragraph, inline, id: id)]
    }

    private mutating func listLevel(column col: Int) -> Int {
        while let top = listStack.last, col < top.col { listStack.removeLast() }
        let level: Int
        if let top = listStack.last {
            if col == top.col {
                level = top.level
            } else {
                level = top.level + 1
                listStack.append((col, level))
            }
        } else {
            level = col / 4
            listStack.append((col, level))
        }
        return level
    }

    private func startsBlock(_ line: String) -> Bool {
        let rest = leadingIndent(line).rest
        return Self.fenceOpen(rest) != nil || Self.isThematicBreak(rest) || Self.atxHeading(rest) != nil
            || rest.hasPrefix(">") || Self.listItem(line) != nil
    }

    // MARK: Line helpers

    private func isBlank(_ s: String) -> Bool { s.allSatisfy { $0 == " " || $0 == "\t" } }

    /// Leading whitespace as columns (tab = 4) and the rest of the line.
    private func leadingIndent(_ s: String) -> (col: Int, rest: String) {
        var col = 0
        var idx = s.startIndex
        while idx < s.endIndex {
            if s[idx] == " " { col += 1 } else if s[idx] == "\t" { col += 4 - col % 4 } else { break }
            idx = s.index(after: idx)
        }
        return (col, String(s[idx...]))
    }

    private func stripIndent(_ s: String, upTo n: Int) -> String {
        var removed = 0
        var idx = s.startIndex
        while idx < s.endIndex, removed < n, s[idx] == " " {
            removed += 1
            idx = s.index(after: idx)
        }
        return String(s[idx...])
    }

    /// Joins the lines of one block, removing hard-break markers (trailing `\` or two spaces):
    /// every line break inside a block is kept anyway.
    static func joinLines(_ lines: [String]) -> String {
        var out = lines
        for k in out.indices {
            var l = out[k]
            while l.hasSuffix(" ") || l.hasSuffix("\t") { l.removeLast() }
            if k < out.count - 1, l.hasSuffix("\\") {
                let slashes = l.reversed().prefix { $0 == "\\" }.count
                if slashes % 2 == 1 { l.removeLast() }
            }
            out[k] = l
        }
        return out.joined(separator: "\n")
    }

    // MARK: Block recognisers

    static func fenceOpen(_ rest: String) -> (char: Character, length: Int, info: String)? {
        guard let c = rest.first, c == "`" || c == "~" else { return nil }
        let length = rest.prefix { $0 == c }.count
        guard length >= 3 else { return nil }
        let info = rest.dropFirst(length).trimmingCharacters(in: .whitespaces)
        if c == "`" && info.contains("`") { return nil }
        let language = info.split(separator: " ").first.map(String.init) ?? ""
        return (c, length, language)
    }

    static func isFenceClose(_ rest: String, char: Character, length: Int) -> Bool {
        let run = rest.prefix { $0 == char }.count
        return run >= length && rest.dropFirst(run).allSatisfy { $0 == " " || $0 == "\t" }
    }

    static func isThematicBreak(_ rest: String) -> Bool {
        guard let c = rest.first, c == "-" || c == "*" || c == "_" else { return false }
        var count = 0
        for ch in rest {
            if ch == c { count += 1 } else if ch != " " && ch != "\t" { return false }
        }
        return count >= 3
    }

    static func atxHeading(_ rest: String) -> (Int, String)? {
        let hashes = rest.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        var content = rest.dropFirst(hashes)
        guard content.isEmpty || content.first == " " || content.first == "\t" else { return nil }
        content = content.drop { $0 == " " || $0 == "\t" }
        var s = String(content)
        while s.hasSuffix(" ") || s.hasSuffix("\t") { s.removeLast() }
        // Optional closing sequence: " ###".
        let trailing = s.reversed().prefix { $0 == "#" }.count
        if trailing > 0 {
            let before = s.dropLast(trailing)
            if before.isEmpty {
                s = ""
            } else if before.hasSuffix(" ") || before.hasSuffix("\t") {
                s = String(before)
                while s.hasSuffix(" ") || s.hasSuffix("\t") { s.removeLast() }
            }
        }
        return (hashes, s)
    }

    struct ListItem {
        var column: Int
        var kind: Block.Kind
        var content: String
    }

    nonisolated(unsafe) static let listRegex = /^([ \t]*)([-*+]|[0-9]{1,9}[.)])(?:[ \t]+(.*))?$/

    static func listItem(_ line: String) -> ListItem? {
        guard let m = line.wholeMatch(of: listRegex) else { return nil }
        let indent = String(m.output.1)
        var col = 0
        for ch in indent { col += ch == "\t" ? 4 - col % 4 : 1 }
        let marker = m.output.2
        var content = String(m.output.3 ?? "")
        var kind: Block.Kind = marker.first!.isNumber ? .numbered : .bullet
        // Task list: "[ ] ", "[x] " (also "[ ]" alone).
        if content.count >= 3, content.hasPrefix("["), content.dropFirst(2).hasPrefix("]") {
            let mark = content[content.index(after: content.startIndex)]
            let after = content.dropFirst(3)
            if (mark == " " || mark == "x" || mark == "X") && (after.isEmpty || after.first == " " || after.first == "\t") {
                kind = .checklist(checked: mark != " ")
                content = String(after.drop { $0 == " " || $0 == "\t" })
            }
        }
        while content.hasSuffix(" ") || content.hasSuffix("\t") { content.removeLast() }
        return ListItem(column: col, kind: kind, content: content)
    }

    nonisolated(unsafe) static let imageLineRegex = /!\[((?:[^\]\\\n]|\\.)*)\]\((<[^<>\n]*>|[^\s()<>]*)\)/
    nonisolated(unsafe) static let fileLineRegex = /\[((?:[^\[\]\\\n]|\\.)*)\]\((<[^<>\n]*>|[^\s()<>]*)\)/

    /// `![alt](dest)` → an image block; `[name](../attachments/…)` → a file block.
    static func attachment(_ line: String) -> Block.Kind? {
        func destination(_ d: Substring) -> String {
            d.hasPrefix("<") ? String(d.dropFirst().dropLast()).replacingOccurrences(of: "\\<", with: "<").replacingOccurrences(of: "\\>", with: ">") : String(d)
        }
        if let m = line.wholeMatch(of: imageLineRegex) {
            return .image(source: destination(m.output.2), alt: unescapeLabel(m.output.1))
        }
        if let m = line.wholeMatch(of: fileLineRegex) {
            let dest = destination(m.output.2)
            guard AttachmentPath.fileName(fromSource: dest) != nil else { return nil }
            return .file(source: dest, name: unescapeLabel(m.output.1))
        }
        return nil
    }

    private static func unescapeLabel(_ s: Substring) -> String {
        var out = ""
        var escaping = false
        for c in s {
            if escaping {
                if !c.isASCIIPunctuation { out.append("\\") }
                out.append(c)
                escaping = false
            } else if c == "\\" {
                escaping = true
            } else {
                out.append(c)
            }
        }
        if escaping { out.append("\\") }
        return out
    }

    nonisolated(unsafe) static let anchorRegex = /(?:^|[ \t])\^([A-Za-z0-9][A-Za-z0-9-]*)[ \t]*$/

    /// Splits a trailing `^id` anchor off the block's source, then parses the inline content.
    static func inlineAndID(_ source: String) -> (InlineText, String?) {
        if let m = source.firstMatch(of: anchorRegex) {
            let id = String(m.output.1)
            var s = String(source[..<m.range.lowerBound])
            while s.hasSuffix(" ") || s.hasSuffix("\t") { s.removeLast() }
            return (MarkdownParser.parseInline(s), id)
        }
        return (MarkdownParser.parseInline(source), nil)
    }
}

// MARK: - Inline

/// A CommonMark-style inline parser: backslash escapes, code spans, links, `*`/`_` emphasis
/// (with the delimiter-run rules), `~~strike~~`, `==highlight==`, `<u>underline</u>`, and
/// raw pass-through for images, `[[note links]]`, autolinks and HTML.
private struct InlineParser {
    enum Kind: Equatable {
        case text
        case delimiter(Character)
        case underlineOpen, underlineClose
        case bracket
        case atom  // code span or raw: never split, never re-parsed
    }

    struct Node {
        var kind: Kind
        var text: String
        var marks: InlineMarks = []
        var link: String?
        var count = 0
        var originalCount = 0
        var canOpen = false
        var canClose = false
        /// For brackets: can still start a link.
        var active = true
    }

    let chars: [Character]
    var nodes: [Node] = []
    var brackets: [Int] = []  // indices of bracket nodes
    /// For each link read so far: index of its closing ")" → index of its "]".
    var linkEnds: [Int: Int] = [:]

    init(_ source: String) {
        chars = Array(source)
    }

    mutating func run() -> InlineText {
        var i = 0
        var buffer = ""

        func flush(_ nodes: inout [Node], _ buffer: inout String) {
            if !buffer.isEmpty {
                nodes.append(Node(kind: .text, text: buffer))
                buffer = ""
            }
        }

        while i < chars.count {
            let c = chars[i]
            switch c {
            case "\\":
                if i + 1 < chars.count, chars[i + 1].isASCIIPunctuation {
                    buffer.append(chars[i + 1])
                    i += 2
                } else {
                    buffer.append(c)
                    i += 1
                }

            case "`":
                let n = run(of: "`", at: i)
                if let close = findBacktickRun(length: n, from: i + n) {
                    flush(&nodes, &buffer)
                    var content = String(chars[(i + n)..<close])
                    if content.count >= 2, content.first == " ", content.last == " ", content.contains(where: { $0 != " " }) {
                        content = String(content.dropFirst().dropLast())
                    }
                    nodes.append(Node(kind: .atom, text: content, marks: .code))
                    i = close + n
                } else {
                    buffer += String(repeating: "`", count: n)
                    i += n
                }

            case "!" where i + 1 < chars.count && chars[i + 1] == "[":
                if let end = matchRaw(Self.imageRegex, at: i) {
                    flush(&nodes, &buffer)
                    nodes.append(Node(kind: .atom, text: String(chars[i..<end]), marks: .raw))
                    i = end
                } else {
                    buffer.append(c)
                    i += 1
                }

            case "[":
                if let end = matchRaw(Self.wikiRegex, at: i) {
                    flush(&nodes, &buffer)
                    nodes.append(Node(kind: .atom, text: String(chars[i..<end]), marks: .raw))
                    i = end
                } else {
                    flush(&nodes, &buffer)
                    brackets.append(nodes.count)
                    nodes.append(Node(kind: .bracket, text: "["))
                    i += 1
                }

            case "]":
                flush(&nodes, &buffer)
                i = closeBracket(at: i)

            case "<":
                if matches("<u>", at: i) {
                    flush(&nodes, &buffer)
                    nodes.append(Node(kind: .underlineOpen, text: "<u>"))
                    i += 3
                } else if matches("</u>", at: i) {
                    flush(&nodes, &buffer)
                    nodes.append(Node(kind: .underlineClose, text: "</u>"))
                    i += 4
                } else if let end = matchRaw(Self.autolinkRegex, at: i) ?? matchRaw(Self.htmlRegex, at: i) ?? matchRaw(Self.commentRegex, at: i) {
                    flush(&nodes, &buffer)
                    nodes.append(Node(kind: .atom, text: String(chars[i..<end]), marks: .raw))
                    i = end
                } else {
                    buffer.append(c)
                    i += 1
                }

            case "*", "_", "~", "=":
                let n = run(of: c, at: i)
                if (c == "~" || c == "=") && n != 2 {
                    buffer += String(repeating: c, count: n)
                    i += n
                    continue
                }
                flush(&nodes, &buffer)
                let before = effectiveNeighbor(from: i - 1, step: -1)
                let after = effectiveNeighbor(from: i + n, step: 1)
                let (left, right) = Self.flanking(before: before, after: after)
                var node = Node(kind: .delimiter(c), text: "", count: n, originalCount: n)
                if c == "_" {
                    node.canOpen = left && (!right || Self.isPunct(before))
                    node.canClose = right && (!left || Self.isPunct(after))
                } else {
                    node.canOpen = left
                    node.canClose = right
                }
                nodes.append(node)
                i += n

            default:
                buffer.append(c)
                i += 1
            }
        }
        flush(&nodes, &buffer)
        processEmphasis(after: -1)
        return assemble()
    }

    // MARK: Scanning helpers

    private func run(of c: Character, at i: Int) -> Int {
        var j = i
        while j < chars.count, chars[j] == c { j += 1 }
        return j - i
    }

    /// The character next to a delimiter run for the flanking rules, looking through other
    /// delimiters, backticks, `<u>` tags and link brackets. Plain CommonMark would not, so `**==x==**a` would
    /// not close; looking through keeps nested marks readable wherever they touch text.
    private func effectiveNeighbor(from start: Int, step: Int) -> Character? {
        var j = start
        while j >= 0 && j < chars.count {
            let c = chars[j]
            if c == "*" || c == "_" || c == "~" || c == "=" || c == "`" {
                j += step
                continue
            }
            if step > 0, c == "[" {
                j += 1
                continue
            }
            if step < 0, c == ")", let bracket = linkEnds[j] {
                j = bracket - 1
                continue
            }
            if step < 0, c == ">" {
                if j >= 2, chars[(j - 2)...j] == ["<", "u", ">"] { j -= 3; continue }
                if j >= 3, chars[(j - 3)...j] == ["<", "/", "u", ">"] { j -= 4; continue }
            }
            if step > 0, c == "<" {
                if matches("<u>", at: j) { j += 3; continue }
                if matches("</u>", at: j) { j += 4; continue }
            }
            return c
        }
        return nil
    }

    private func findBacktickRun(length n: Int, from start: Int) -> Int? {
        var j = start
        while j < chars.count {
            if chars[j] == "`" {
                let r = run(of: "`", at: j)
                if r == n { return j }
                j += r
            } else {
                j += 1
            }
        }
        return nil
    }

    private func matches(_ s: String, at i: Int) -> Bool {
        let a = Array(s)
        guard i + a.count <= chars.count else { return false }
        return Array(chars[i..<(i + a.count)]) == a
    }

    nonisolated(unsafe) static let imageRegex = /!\[[^\]\n]*\]\([^)\n]*\)/
    nonisolated(unsafe) static let wikiRegex = /\[\[[^\[\]\n]+\]\]/
    nonisolated(unsafe) static let autolinkRegex = /<[A-Za-z][A-Za-z0-9.+-]{1,31}:[^\s<>]*>/
    nonisolated(unsafe) static let htmlRegex = /<\/?[A-Za-z][A-Za-z0-9-]*(?:\s[^<>\n]*)?\/?>/
    nonisolated(unsafe) static let commentRegex = /<!--[\s\S]*?-->/

    /// If `regex` matches at position `i`, the index after the match.
    private func matchRaw(_ regex: Regex<Substring>, at i: Int) -> Int? {
        // Bounded, so a long paragraph full of brackets stays linear.
        let rest = String(chars[i..<min(chars.count, i + 2000)])
        guard let m = rest.prefixMatch(of: regex) else { return nil }
        return i + rest[..<m.range.upperBound].count
    }

    private static func isWhitespace(_ c: Character?) -> Bool {
        guard let c else { return true }
        return c.isWhitespace
    }

    private static func isPunct(_ c: Character?) -> Bool {
        guard let c else { return false }
        return c.isPunctuation || c.isSymbol
    }

    static func flanking(before: Character?, after: Character?) -> (left: Bool, right: Bool) {
        let left = !isWhitespace(after) && (!isPunct(after) || isWhitespace(before) || isPunct(before))
        let right = !isWhitespace(before) && (!isPunct(before) || isWhitespace(after) || isPunct(after))
        return (left, right)
    }

    // MARK: Links

    /// Handles `]`: a link if a usable `[` is open and `(destination)` follows.
    private mutating func closeBracket(at i: Int) -> Int {
        guard let openerIndex = brackets.last else {
            nodes.append(Node(kind: .text, text: "]"))
            return i + 1
        }
        brackets.removeLast()
        if nodes[openerIndex].active, let (dest, end) = linkDestination(at: i + 1) {
            processEmphasis(after: openerIndex)
            for k in (openerIndex + 1)..<nodes.count where nodes[k].link == nil {
                nodes[k].link = dest
            }
            nodes[openerIndex].text = ""
            nodes[openerIndex].kind = .text
            // No links inside links.
            for b in brackets { nodes[b].active = false }
            linkEnds[end - 1] = i
            return end
        }
        nodes[openerIndex].kind = .text  // literal "["
        nodes.append(Node(kind: .text, text: "]"))
        return i + 1
    }

    /// Parses `(dest "title")` starting at `p`. Returns the destination and the index after `)`.
    private func linkDestination(at p: Int) -> (String, Int)? {
        guard p < chars.count, chars[p] == "(" else { return nil }
        var j = p + 1
        func skipSpace() { while j < chars.count, chars[j] == " " || chars[j] == "\t" || chars[j] == "\n" { j += 1 } }
        skipSpace()
        var dest = ""
        if j < chars.count, chars[j] == "<" {
            j += 1
            while j < chars.count, chars[j] != ">" {
                if chars[j] == "\n" || chars[j] == "<" { return nil }
                if chars[j] == "\\", j + 1 < chars.count, chars[j + 1].isASCIIPunctuation {
                    dest.append(chars[j + 1]); j += 2; continue
                }
                dest.append(chars[j]); j += 1
            }
            guard j < chars.count else { return nil }
            j += 1
        } else {
            var depth = 0
            while j < chars.count {
                let c = chars[j]
                if c == "\\", j + 1 < chars.count, chars[j + 1].isASCIIPunctuation {
                    dest.append(chars[j + 1]); j += 2; continue
                }
                if c.isWhitespace { break }
                if c == "(" { depth += 1 }
                if c == ")" {
                    if depth == 0 { break }
                    depth -= 1
                }
                dest.append(c)
                j += 1
            }
        }
        skipSpace()
        // Optional title (dropped).
        if j < chars.count, let close: Character = ["\"": "\"", "'": "'", "(": ")"][chars[j]] {
            j += 1
            while j < chars.count, chars[j] != close {
                if chars[j] == "\\" { j += 1 }
                j += 1
            }
            guard j < chars.count else { return nil }
            j += 1
            skipSpace()
        }
        guard j < chars.count, chars[j] == ")" else { return nil }
        return (dest, j + 1)
    }

    // MARK: Emphasis

    /// The CommonMark "process emphasis" procedure over delimiters after `bottom`.
    private mutating func processEmphasis(after bottom: Int) {
        var closer = bottom + 1
        while closer < nodes.count {
            guard case .delimiter(let c) = nodes[closer].kind, nodes[closer].canClose, nodes[closer].count > 0 else {
                closer += 1
                continue
            }
            var found: Int?
            var j = closer - 1
            while j > bottom {
                if case .delimiter(let oc) = nodes[j].kind, oc == c, nodes[j].canOpen, nodes[j].count > 0 {
                    let o = nodes[j], cl = nodes[closer]
                    let ruleOfThree = (c == "*" || c == "_") && (o.canClose || cl.canOpen)
                        && (o.originalCount + cl.originalCount) % 3 == 0
                        && !(o.originalCount % 3 == 0 && cl.originalCount % 3 == 0)
                    if !ruleOfThree { found = j; break }
                }
                j -= 1
            }
            guard let opener = found else {
                if !nodes[closer].canOpen { nodes[closer].canClose = false }
                closer += 1
                continue
            }
            let use: Int
            let mark: InlineMarks
            switch c {
            case "~": use = 2; mark = .strikethrough
            case "=": use = 2; mark = .highlight
            default:
                use = nodes[opener].count >= 2 && nodes[closer].count >= 2 ? 2 : 1
                mark = use == 2 ? .bold : .italic
            }
            for k in (opener + 1)..<closer {
                nodes[k].marks.insert(mark)
                // Delimiters between the pair can no longer match.
                if case .delimiter = nodes[k].kind {
                    nodes[k].canOpen = false
                    nodes[k].canClose = false
                }
            }
            nodes[opener].count -= use
            nodes[closer].count -= use
            if nodes[closer].count == 0 { closer += 1 }
        }

        // Underline tags pair up innermost first.
        var openTags: [Int] = []
        for k in (bottom + 1)..<nodes.count {
            switch nodes[k].kind {
            case .underlineOpen: openTags.append(k)
            case .underlineClose:
                if let o = openTags.popLast() {
                    for m in (o + 1)..<k { nodes[m].marks.insert(.underline) }
                    nodes[o].kind = .text; nodes[o].text = ""
                    nodes[k].kind = .text; nodes[k].text = ""
                }
            default: break
            }
        }
        // Whatever did not pair is literal text from now on.
        for k in (bottom + 1)..<nodes.count {
            switch nodes[k].kind {
            case .delimiter(let c):
                nodes[k].text = String(repeating: c, count: nodes[k].count)
                nodes[k].kind = .text
            case .underlineOpen, .underlineClose:
                nodes[k].marks.insert(.raw)
                nodes[k].kind = .atom
            default:
                break
            }
        }
    }

    private func assemble() -> InlineText {
        var out = InlineText()
        for n in nodes {
            out.append(InlineRun(n.text, n.marks, link: n.link))
        }
        return out
    }
}

extension Character {
    var isASCIIPunctuation: Bool {
        guard let a = asciiValue else { return false }
        return (33...47).contains(a) || (58...64).contains(a) || (91...96).contains(a) || (123...126).contains(a)
    }
}
