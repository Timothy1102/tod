import Foundation
import NotebookCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// `BlockDocument` ↔ the editor's attributed string (the encoding is described in
/// EditorAttributes.swift).
@MainActor
enum DocumentMapping {
    /// One editor paragraph: a block, or one line of a code block.
    struct Line {
        var style: BlockStyle
        var content: InlineText
    }

    static func lines(of document: BlockDocument) -> [Line] {
        var out: [Line] = []
        for block in document.blocks {
            let style = BlockStyle(block.kind, indent: block.indent, id: block.id)
            if case .code = block.kind {
                for line in block.content.plainText.split(separator: "\n", omittingEmptySubsequences: false) {
                    out.append(Line(style: style, content: InlineText(String(line))))
                }
            } else {
                out.append(Line(style: style, content: block.content))
            }
        }
        return out
    }

    static func attributedString(from document: BlockDocument, theme: EditorTheme) -> NSMutableAttributedString {
        var lines = lines(of: document)
        if lines.isEmpty { lines = [Line(style: .paragraph, content: InlineText())] }
        let out = NSMutableAttributedString(attributedString: theme.separator(EditorText.sentinel, paragraph: lines[0].style, next: lines[0].style))
        for (i, line) in lines.enumerated() {
            out.append(content(line.content, style: line.style, theme: theme))
            let next = i + 1 < lines.count ? lines[i + 1].style : .paragraph
            out.append(theme.separator(paragraph: line.style, next: next))
        }
        return out
    }

    /// Paragraphs as text to insert: each paragraph's content, separated by separators carrying
    /// the next one's style. No separator before the first or after the last.
    static func insertion(_ lines: [Line], theme: EditorTheme) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (i, line) in lines.enumerated() {
            out.append(content(line.content, style: line.style, theme: theme))
            if i + 1 < lines.count {
                out.append(theme.separator(paragraph: line.style, next: lines[i + 1].style))
            }
        }
        return out
    }

    /// Inline content as editor text in a paragraph of the given style.
    static func content(_ content: InlineText, style: BlockStyle, theme: EditorTheme) -> NSAttributedString {
        if style.kind.isAttachment { return theme.attachment(style) }
        let out = NSMutableAttributedString()
        for run in content.runs {
            let marks = style.kind.hasInlineMarks ? run.marks : []
            let link = style.kind.hasInlineMarks ? run.link : nil
            out.append(NSAttributedString(string: editorText(run.text), attributes: theme.attributes(block: style, marks: marks, link: link)))
        }
        return out
    }

    static func document(from text: NSAttributedString) -> BlockDocument {
        document(from: text, range: NSRange(location: 0, length: text.length))
    }

    /// The blocks in `range`. Partial paragraphs at the ends contribute the selected part, with
    /// the whole paragraph's style. Consecutive code lines make one code block.
    static func document(from text: NSAttributedString, range: NSRange) -> BlockDocument {
        let ns = text.string as NSString
        let length = ns.length
        var blocks: [Block] = []
        var codeLines: [String] = []
        var codeStyle: BlockStyle?

        func flushCode() {
            if let style = codeStyle {
                blocks.append(Block(style.kind, text: codeLines.joined(separator: "\n"), id: style.id))
            }
            codeStyle = nil
            codeLines = []
        }

        var start = range.location
        repeat {
            var paraStart = start
            while paraStart > 0 && ns.character(at: paraStart - 1) != EditorText.paragraphSeparatorUnit { paraStart -= 1 }
            var contentEnd = start
            while contentEnd < length && ns.character(at: contentEnd) != EditorText.paragraphSeparatorUnit { contentEnd += 1 }
            // The style is on the character before the paragraph: the sentinel or the previous "\n".
            let styleIndex = paraStart == 0 ? 0 : paraStart - 1
            let style = text.blockStyle(at: styleIndex)
            var takeStart = start
            if paraStart == 0, takeStart == 0, length > 0, ns.character(at: 0) == EditorText.sentinelUnit { takeStart = 1 }
            let takeEnd = min(contentEnd, range.upperBound)
            let contentRange = NSRange(location: takeStart, length: max(takeEnd - takeStart, 0))
            if style.isCode {
                if codeStyle == nil { codeStyle = style }
                codeLines.append(storedText(ns.substring(with: contentRange)))
            } else if style.kind.isAttachment {
                flushCode()
                // The attachment, and any text typed next to it that has not been moved to a line of its own yet.
                let raw = ns.substring(with: contentRange)
                if raw.contains(EditorText.attachmentCharacter) { blocks.append(Block(style.kind, id: style.id)) }
                let extra = inlineText(in: text, range: contentRange, kind: .paragraph)
                if !extra.isEmpty { blocks.append(Block(.paragraph, extra)) }
            } else {
                flushCode()
                blocks.append(Block(style.kind, inlineText(in: text, range: contentRange, kind: style.kind), indent: style.indent, id: style.id))
            }
            start = contentEnd + 1
        } while start < range.upperBound && start < length
        flushCode()
        return BlockDocument(blocks)
    }

    static func inlineText(in text: NSAttributedString, range: NSRange, kind: Block.Kind) -> InlineText {
        var out = InlineText()
        guard range.length > 0 else { return out }
        let ns = text.string as NSString
        switch kind {
        case .divider:
            return out
        case .code:
            return InlineText(storedText(ns.substring(with: range)))
        default:
            text.enumerateAttributes(in: range) { attrs, sub, _ in
                let marks = InlineMarks(rawValue: (attrs[.nbMarks] as? Int) ?? 0)
                let link = attrs[.nbLink] as? String
                out.append(InlineRun(storedText(ns.substring(with: sub)), marks, link: link))
            }
            return out
        }
    }

    /// Block text → editor text: line breaks inside a block become U+2028.
    static func editorText(_ s: String) -> String {
        s.contains("\n") ? s.replacingOccurrences(of: "\n", with: "\u{2028}") : s
    }

    /// Editor text → block text. Stray sentinels (zero-width) are dropped.
    static func storedText(_ s: String) -> String {
        var out = s
        if out.contains("\u{2028}") { out = out.replacingOccurrences(of: "\u{2028}", with: "\n") }
        if out.contains("\u{FEFF}") { out = out.replacingOccurrences(of: "\u{FEFF}", with: "") }
        // Attachment characters only mean something on an attachment's own line.
        if out.contains(EditorText.attachmentCharacter) { out = out.replacingOccurrences(of: EditorText.attachmentCharacter, with: "") }
        return out
    }
}
