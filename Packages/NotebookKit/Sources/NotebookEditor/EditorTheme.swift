import Foundation
import NotebookCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Derives how text looks from what it is (block kind, marks). Nothing here is stored in
/// the note: change the theme and the same document simply renders differently.
@MainActor
final class EditorTheme {
    nonisolated static let maxIndent = 6

    let style: EditorStyle
    let bodyFont: PlatformFont
    let accent: PlatformColor
    var bodySize: CGFloat { bodyFont.pointSize }
    /// Pictures of the note's images, loaded in the background.
    let images = AttachmentImages()

    init(style: EditorStyle = EditorStyle()) {
        self.style = style
        bodyFont = style.font(ofSize: style.size)
        accent = style.accentColor
        images.accent = accent
    }

    // MARK: Metrics

    /// Width of one list nesting level.
    var indentStep: CGFloat { (bodySize * 1.45).rounded() }
    /// Room for a bullet, number or checkbox before a list item's text.
    var markerWidth: CGFloat { (bodySize * 1.75).rounded() }
    var quoteIndent: CGFloat { (bodySize * 1.1).rounded() }
    var codeInset: CGFloat { 10 }

    func contentIndent(for block: BlockStyle) -> CGFloat {
        switch block.kind {
        case .bullet, .numbered, .checklist: CGFloat(block.indent) * indentStep + markerWidth
        case .quote: quoteIndent
        case .code: codeInset
        default: 0
        }
    }

    // MARK: Fonts

    func font(for block: BlockStyle, marks: InlineMarks) -> PlatformFont {
        var base: PlatformFont
        switch block.kind {
        case .heading(let level):
            let scale: CGFloat = level <= 1 ? 1.6 : level == 2 ? 1.32 : 1.13
            base = style.font(ofSize: (bodySize * scale).rounded(), weight: level <= 2 ? .bold : .semibold)
        case .code:
            return PlatformFont.monospacedSystemFont(ofSize: (bodySize * 0.88).rounded(), weight: .regular)
        default:
            base = bodyFont
        }
        if marks.contains(.code) {
            let mono = PlatformFont.monospacedSystemFont(ofSize: (base.pointSize * 0.9).rounded(), weight: marks.contains(.bold) ? .semibold : .regular)
            return marks.contains(.italic) ? Self.adding(italic: true, bold: false, to: mono) : mono
        }
        return Self.adding(italic: marks.contains(.italic), bold: marks.contains(.bold), to: base)
    }

    private static func adding(italic: Bool, bold: Bool, to font: PlatformFont) -> PlatformFont {
        guard italic || bold else { return font }
        #if canImport(UIKit)
        var traits = font.fontDescriptor.symbolicTraits
        if italic { traits.insert(.traitItalic) }
        if bold { traits.insert(.traitBold) }
        guard let d = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
        return UIFont(descriptor: d, size: font.pointSize)
        #else
        var traits = font.fontDescriptor.symbolicTraits
        if italic { traits.insert(.italic) }
        if bold { traits.insert(.bold) }
        return NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) ?? font
        #endif
    }

    // MARK: Colours

    #if canImport(UIKit)
    static let text = UIColor.label
    static let secondaryText = UIColor.secondaryLabel
    static let tertiaryText = UIColor.tertiaryLabel
    static let codeFill = UIColor.secondarySystemFill
    static let inlineCodeFill = UIColor.tertiarySystemFill
    static let separator = UIColor.separator
    #else
    static let text = NSColor.labelColor
    static let secondaryText = NSColor.secondaryLabelColor
    static let tertiaryText = NSColor.tertiaryLabelColor
    static let codeFill = NSColor.quaternaryLabelColor.withAlphaComponent(0.12)
    static let inlineCodeFill = NSColor.quaternaryLabelColor.withAlphaComponent(0.16)
    static let separator = NSColor.separatorColor
    #endif
    static let highlight = PlatformColor.systemYellow.withAlphaComponent(0.38)

    // MARK: Paragraphs

    private var paragraphStyles: [String: NSParagraphStyle] = [:]

    /// `codeShape`: for code lines, whether the line starts (`CodeShape.top`) and/or ends
    /// (`CodeShape.bottom`) its block, so spacing goes around the block, not between its lines.
    func paragraphStyle(for block: BlockStyle, codeShape: Int = CodeShape.single) -> NSParagraphStyle {
        let key = "\(block.kind)/\(block.indent)/\(block.isCode ? codeShape : 0)"
        if let cached = paragraphStyles[key] { return cached }
        let p = NSMutableParagraphStyle()
        p.lineSpacing = (bodySize * 0.18).rounded()
        p.paragraphSpacing = (bodySize * 0.3).rounded()
        let indent = contentIndent(for: block)
        p.headIndent = indent
        p.firstLineHeadIndent = indent
        switch block.kind {
        case .heading(let level):
            p.paragraphSpacingBefore = (bodySize * (level <= 1 ? 0.9 : 0.6)).rounded()
            p.paragraphSpacing = (bodySize * 0.35).rounded()
        case .bullet, .numbered, .checklist:
            p.paragraphSpacing = (bodySize * 0.22).rounded()
        case .code:
            p.tailIndent = -codeInset
            p.lineSpacing = 2
            p.paragraphSpacingBefore = codeShape & CodeShape.top != 0 ? (bodySize * 0.5).rounded() : 0
            p.paragraphSpacing = codeShape & CodeShape.bottom != 0 ? (bodySize * 0.8).rounded() : 0
        case .divider:
            p.minimumLineHeight = (bodySize * 1.6).rounded()
        case .image, .file:
            p.paragraphSpacingBefore = (bodySize * 0.4).rounded()
            p.paragraphSpacing = (bodySize * 0.5).rounded()
        default:
            break
        }
        paragraphStyles[key] = p
        return p
    }

    // MARK: Attributes

    /// How a paragraph's text looks, plus the derived keys the layout fragments read. The
    /// semantic `.nbMarks` / `.nbLink` are included so typed text carries them; `.nbBlock` is
    /// never included (it lives only on paragraph separators, see EditorAttributes.swift).
    func attributes(block: BlockStyle, marks rawMarks: InlineMarks, link: String?, listNumber: Int? = nil, codeShape: Int = CodeShape.single) -> [NSAttributedString.Key: Any] {
        let marks = block.kind.hasInlineMarks ? rawMarks : []
        var a: [NSAttributedString.Key: Any] = [
            .nbRenderBlock: block,
            .nbMarks: marks.rawValue,
            .font: font(for: block, marks: marks),
            .paragraphStyle: paragraphStyle(for: block, codeShape: codeShape),
        ]
        if let listNumber { a[.nbListNumber] = listNumber }
        #if canImport(UIKit)
        // VoiceOver: headings are in the rotor and announced with their level.
        if case .heading(let level) = block.kind { a[.accessibilityTextHeadingLevel] = level }
        // Boxes are drawn, not text, so their state is spoken from here.
        if case .checklist(let checked) = block.kind {
            a[.accessibilityTextCustom] = [checked ? String(localized: "Checked") : String(localized: "Not checked")]
        }
        #endif
        if block.isCode { a[.nbCodeShape] = codeShape }

        var color: PlatformColor = Self.text
        if block.isChecked { color = Self.secondaryText; a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if case .quote = block.kind { color = Self.secondaryText }
        if marks.contains(.raw) { color = Self.secondaryText }
        if marks.contains(.underline) { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if marks.contains(.strikethrough) { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if marks.contains(.highlight) { a[.backgroundColor] = Self.highlight }
        if marks.contains(.code) { a[.backgroundColor] = Self.inlineCodeFill }
        if let link, block.kind.hasInlineMarks {
            a[.nbLink] = link
            color = accent
            a[.underlineStyle] = NSUnderlineStyle.single.rawValue
            // Clicks on links are handled by the editor (`EditorEngine.link(at:)`); `.link` makes the
            // Mac show the pointing hand and lets the text view report the click.
            if let url = URL(string: link) { a[.link] = url }
        }
        a[.foregroundColor] = color
        return a
    }

    /// An image or file: the attachment character in a paragraph of that kind.
    func attachment(_ block: BlockStyle) -> NSAttributedString {
        let a = NSMutableAttributedString(attachment: NotebookAttachment(kind: block.kind, images: images))
        a.addAttributes(attributes(block: block, marks: [], link: nil), range: NSRange(location: 0, length: a.length))
        return a
    }

    /// `[[Title]]` text: drawn like a link.
    func styleWikiLink(_ title: String, into a: inout [NSAttributedString.Key: Any]) {
        a[.foregroundColor] = accent
        a[.underlineStyle] = NSUnderlineStyle.single.rawValue
        var c = URLComponents()
        c.scheme = "x-notebook-wiki"
        c.path = title
        if let url = c.url { a[.link] = url }
    }

    /// A web address typed as plain text. Without `.link`, so on the Mac a click still puts the cursor into it;
    /// ⌘-click opens it.
    func webLinkAttributes(_ url: URL) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.nbWebLink: url, .foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue]
        #if !canImport(UIKit)
        a[.toolTip] = String(localized: "⌘-click to open")
        #endif
        return a
    }

    /// A paragraph separator: it looks like the end of `paragraph` and carries the block style
    /// of the paragraph after it.
    func separator(_ character: String = "\n", paragraph: BlockStyle, next: BlockStyle) -> NSAttributedString {
        var a = attributes(block: paragraph, marks: [], link: nil)
        a[.nbBlock] = next
        return NSAttributedString(string: character, attributes: a)
    }
}

/// Where a code line sits in its block (stored as `.nbCodeShape`).
enum CodeShape {
    static let top = 1
    static let bottom = 2
    static let single = 3
}
