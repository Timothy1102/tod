import Foundation
import NotebookCore

#if canImport(UIKit)
import UIKit
public typealias PlatformFont = UIFont
public typealias PlatformColor = UIColor
typealias PlatformImage = UIImage
#else
import AppKit
public typealias PlatformFont = NSFont
public typealias PlatformColor = NSColor
typealias PlatformImage = NSImage
#endif

/// How the editor's text storage encodes the document.
///
/// - One text paragraph per block, and one per line of a code block. Every paragraph, the
///   last included, ends with "\n". The text starts with a zero-width sentinel (U+FEFF).
/// - A paragraph's block style is stored on the character *before* it: the sentinel for the
///   first paragraph, the previous paragraph's "\n" for the others (`.nbBlock`). This is what
///   lets UIKit type Return and Backspace natively, keyboard and undo included: a new "\n"
///   only needs the next paragraph's style, and joining two paragraphs needs no change at all.
/// - A line break inside a block (Markdown soft break) is U+2028 (LINE SEPARATOR).
/// - `.nbMarks` and `.nbLink` on characters say how text is formatted.
/// - Everything else (fonts, colours, paragraph styles, and the derived `.nbRenderBlock`,
///   `.nbListNumber`, `.nbCodeShape` that layout fragments draw from) is derived by
///   `EditorTheme` and `EditorEngine.restyle` and never read back into the document.
extension NSAttributedString.Key {
    /// On separators: the block style of the paragraph that follows.
    static let nbBlock = NSAttributedString.Key("nb.block")
    static let nbMarks = NSAttributedString.Key("nb.marks")
    static let nbLink = NSAttributedString.Key("nb.link")
    /// Derived, on every character of a paragraph: its block style (for drawing).
    static let nbRenderBlock = NSAttributedString.Key("nb.renderBlock")
    /// Derived: the number shown for a numbered list item (see `ListNumbering`).
    static let nbListNumber = NSAttributedString.Key("nb.listNumber")
    /// Derived: the address a web address typed as plain text opens (a URL). It stays plain text in the note.
    static let nbWebLink = NSAttributedString.Key("nb.webLink")
    /// Derived: `CodeShape` of a code line.
    static let nbCodeShape = NSAttributedString.Key("nb.codeShape")
}

enum EditorText {
    static let paragraphSeparator: Character = "\n"
    static let lineSeparator: Character = "\u{2028}"
    static let paragraphSeparatorUnit: unichar = 0x0A
    static let lineSeparatorUnit: unichar = 0x2028
    static let sentinel = "\u{FEFF}"
    static let sentinelUnit: unichar = 0xFEFF
    /// U+FFFC, the character an image or file is drawn in place of.
    static let attachmentCharacter = "\u{FFFC}"
    static let attachmentUnit: unichar = 0xFFFC
}

/// The block attribute: one value shared by every character of a paragraph.
/// An object (attribute values must be), compared by value.
final class BlockStyle: NSObject, @unchecked Sendable {
    let kind: Block.Kind
    let indent: Int
    let id: String?

    init(_ kind: Block.Kind = .paragraph, indent: Int = 0, id: String? = nil) {
        self.kind = kind
        self.indent = kind.isList ? min(max(indent, 0), EditorTheme.maxIndent) : 0
        self.id = id
    }

    static let paragraph = BlockStyle()

    func with(kind: Block.Kind? = nil, indent: Int? = nil, id: String?? = .none) -> BlockStyle {
        BlockStyle(kind ?? self.kind, indent: indent ?? self.indent, id: id ?? self.id)
    }

    var isChecked: Bool {
        if case .checklist(let checked) = kind { return checked }
        return false
    }

    var isCode: Bool {
        if case .code = kind { return true }
        return false
    }

    var headingLevel: Int? {
        if case .heading(let l) = kind { return l }
        return nil
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let o = object as? BlockStyle else { return false }
        return kind == o.kind && indent == o.indent && id == o.id
    }

    override var hash: Int {
        var h = Hasher()
        h.combine(String(describing: kind))
        h.combine(indent)
        h.combine(id)
        return h.finalize()
    }

    override var description: String { "BlockStyle(\(kind), indent: \(indent), id: \(id ?? "-"))" }
}

extension NSAttributedString {
    func blockStyle(at index: Int) -> BlockStyle {
        guard index >= 0, index < length else { return .paragraph }
        return attribute(.nbBlock, at: index, effectiveRange: nil) as? BlockStyle ?? .paragraph
    }

    func renderBlock(at index: Int) -> BlockStyle {
        guard index >= 0, index < length else { return .paragraph }
        return attribute(.nbRenderBlock, at: index, effectiveRange: nil) as? BlockStyle ?? .paragraph
    }

    func marks(at index: Int) -> InlineMarks {
        guard index >= 0, index < length else { return [] }
        return InlineMarks(rawValue: (attribute(.nbMarks, at: index, effectiveRange: nil) as? Int) ?? 0)
    }

    func link(at index: Int) -> String? {
        guard index >= 0, index < length else { return nil }
        return attribute(.nbLink, at: index, effectiveRange: nil) as? String
    }
}

extension NSTextStorage {
    /// Replaces the attributes at `location` with those of `text` (attributes only).
    func setAttributes(of text: NSAttributedString, at location: Int) {
        beginEditing()
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, r, _ in
            setAttributes(attrs, range: NSRange(location: location + r.location, length: r.length))
        }
        endEditing()
    }
}
