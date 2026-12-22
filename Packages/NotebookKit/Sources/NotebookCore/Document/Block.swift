import Foundation

/// The in-memory document the editor edits (PLAN.md 6.4): a list of blocks, each holding
/// inline text with marks. `MarkdownParser` and `MarkdownWriter` convert it to and from the
/// Markdown stored in note files.
public struct BlockDocument: Equatable, Sendable {
    public var blocks: [Block]

    public init(_ blocks: [Block] = []) {
        self.blocks = blocks
    }

    public init(markdown: String) {
        self = MarkdownParser.parse(markdown)
    }

    public var markdown: String { MarkdownWriter.write(self) }

    /// The text without any formatting, one block per line (search, previews, AI).
    public var plainText: String {
        blocks.compactMap { b -> String? in
            switch b.kind {
            case .divider, .image: return nil
            case .file(_, let name): return name
            default: return b.content.plainText
            }
        }
        .joined(separator: "\n")
    }
}

public struct Block: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case paragraph
        /// 1…6. The editor offers 1–3 and shows 4–6 like 3.
        case heading(Int)
        case bullet
        case numbered
        case checklist(checked: Bool)
        case quote
        /// The content is the code, with no marks; lines are separated by "\n".
        case code(language: String)
        case divider
        /// An image on a line of its own: `![alt](source)`. The content is empty; `source` is
        /// usually `../attachments/<file>` (see `AttachmentPath`), but any URL is kept.
        case image(source: String, alt: String)
        /// A file from `attachments/` on a line of its own: `[name](../attachments/<file>)`.
        case file(source: String, name: String)

        public var isList: Bool {
            switch self {
            case .bullet, .numbered, .checklist: true
            default: false
            }
        }

        /// Blocks whose content can carry inline marks.
        public var hasInlineMarks: Bool {
            switch self {
            case .code, .divider, .image, .file: false
            default: true
            }
        }

        /// An image or a file: a whole line that is one object rather than text.
        public var isAttachment: Bool {
            switch self {
            case .image, .file: true
            default: false
            }
        }
    }

    public var kind: Kind
    /// Nesting level of list items (0 = top level). Always 0 for other kinds.
    public var indent: Int
    public var content: InlineText
    /// The `^id` anchor at the end of the block (links a checklist line to a todo, PLAN.md 6.2).
    public var id: String?

    public init(_ kind: Kind = .paragraph, _ content: InlineText = InlineText(), indent: Int = 0, id: String? = nil) {
        self.kind = kind
        self.content = content
        self.indent = kind.isList ? max(indent, 0) : 0
        self.id = id
    }

    public init(_ kind: Kind = .paragraph, text: String, indent: Int = 0, id: String? = nil) {
        self.init(kind, InlineText(text), indent: indent, id: id)
    }

    /// An empty paragraph: written as an extra blank line, so blank lines between blocks survive.
    public var isEmptyParagraph: Bool { kind == .paragraph && content.isEmpty && id == nil }
}

/// Inline formatting. `raw` marks Markdown the editor does not understand yet (images,
/// `[[note links]]`, HTML): it is shown as typed and written back unchanged.
public struct InlineMarks: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let bold = InlineMarks(rawValue: 1 << 0)
    public static let italic = InlineMarks(rawValue: 1 << 1)
    public static let underline = InlineMarks(rawValue: 1 << 2)
    public static let strikethrough = InlineMarks(rawValue: 1 << 3)
    public static let code = InlineMarks(rawValue: 1 << 4)
    public static let highlight = InlineMarks(rawValue: 1 << 5)
    public static let raw = InlineMarks(rawValue: 1 << 6)

    /// Marks written with paired delimiters whose spans must not start or end with whitespace.
    static let delimited: InlineMarks = [.bold, .italic, .strikethrough, .highlight]
}

public struct InlineRun: Equatable, Sendable {
    public var text: String
    public var marks: InlineMarks
    public var link: String?

    public init(_ text: String, _ marks: InlineMarks = [], link: String? = nil) {
        self.text = text
        self.marks = marks
        self.link = link
    }

    func sameFormatting(as other: InlineRun) -> Bool { marks == other.marks && link == other.link }
}

/// Text with marks, as runs of uniform formatting. Always normalized: no empty runs and no
/// two neighbouring runs with the same formatting. A line break inside a block is "\n".
public struct InlineText: Equatable, Sendable {
    public private(set) var runs: [InlineRun]

    public init(_ runs: [InlineRun] = []) {
        self.runs = []
        for r in runs { append(r) }
    }

    public init(_ text: String) {
        self.init([InlineRun(text)])
    }

    public var isEmpty: Bool { runs.isEmpty }
    public var plainText: String { runs.map(\.text).joined() }

    public mutating func append(_ run: InlineRun) {
        guard !run.text.isEmpty else { return }
        if let last = runs.last, last.sameFormatting(as: run) {
            runs[runs.count - 1].text += run.text
        } else {
            runs.append(run)
        }
    }

    public mutating func append(_ text: String, _ marks: InlineMarks = [], link: String? = nil) {
        append(InlineRun(text, marks, link: link))
    }
}

extension InlineText: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self.init(value) }
}
