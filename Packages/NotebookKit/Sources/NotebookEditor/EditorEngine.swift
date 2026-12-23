import Foundation
import NotebookCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// What the engine needs from the platform text view (UITextView / NSTextView subclass).
@MainActor
protocol EditorHost: AnyObject {
    var hostStorage: NSTextStorage { get }
    var hostSelection: NSRange { get set }
    var hostTypingAttributes: [NSAttributedString.Key: Any] { get set }
    var hostHasMarkedText: Bool { get }
    var hostUndoManager: UndoManager? { get }
    /// Replaces characters as one undoable step and selects `selection` afterwards. The engine
    /// never calls this while the keyboard is in the middle of handling a key.
    func hostReplace(_ range: NSRange, with text: NSAttributedString, selection: NSRange)
    /// Gives `range` the attributes of `text` (same length) as one undoable step. Safe while
    /// the keyboard is handling a key: no characters change.
    func hostSetAttributes(_ range: NSRange, from text: NSAttributedString)
    /// Brackets character changes made by the engine (they nest). On iOS this tells the
    /// keyboard the text is changing, which can make it first apply keys it still had queued,
    /// so the engine works out what to change only after `hostBeginEditing`.
    func hostBeginEditing()
    func hostEndEditing()
    func hostPromptForLink(current: String?, completion: @escaping @MainActor (String?) -> Void)
}

/// A paragraph of the text storage. `[start, end)` is the paragraph as TextKit sees it (for the
/// first paragraph that includes the sentinel); `[contentStart, contentEnd)` is its text;
/// `styleIndex` is the character holding its block style (see EditorAttributes.swift).
struct ParagraphSpan: Equatable {
    var start: Int
    var contentStart: Int
    var contentEnd: Int
    var end: Int

    var contentRange: NSRange { NSRange(location: contentStart, length: contentEnd - contentStart) }
    var range: NSRange { NSRange(location: start, length: end - start) }
    var hasTerminator: Bool { end > contentEnd }
    var isEmpty: Bool { contentEnd == contentStart }
    var styleIndex: Int { start == 0 ? 0 : start - 1 }
}

/// The editing logic shared by iOS and macOS.
///
/// The iPhone keyboard keeps its own copy of the text (for autocorrect, capitalization and
/// predictions). If an app refuses a key and changes the characters itself while the keyboard
/// is handling that key, the copy goes stale and later corrections replace the wrong text. So
/// typing, Return and Backspace always happen natively, and the engine only:
/// - changes *attributes* during a key press (the style of the paragraph a new "\n" starts,
///   marks of typed text, an empty list item leaving the list), which the keyboard ignores;
/// - changes characters (Markdown shortcuts, repairs) right after the key press is finished
///   (`didChangeText`), checking first that the text is still what the shortcut expects.
@MainActor
final class EditorEngine {
    let theme: EditorTheme
    weak var host: EditorHost?
    /// Called whenever the text or the selection's formatting may have changed.
    var onStateChange: (() -> Void)?
    var onTextChange: (() -> Void)?
    /// Run character changes asynchronously after a key press (iOS) instead of right away.
    var defersAfterInput = false
    /// The note is shown to read only: commands, input rules and pasting leave the text as it is.
    var isReadOnly = false

    private var isApplyingEdit = false
    private var isRestyling = false
    /// Marks and link for typed text (UIKit drops custom keys from typing attributes, so the
    /// engine applies them itself, see `stamp`).
    private(set) var typingMarks: InlineMarks = []
    private var typingLink: String?
    /// Marks to type with at one caret position: after a mark command with no selection, or
    /// after a Markdown shortcut ("**bold**" ends bold).
    private var pendingTypingMarks: (location: Int, marks: InlineMarks)?
    /// The style of the paragraph after a "\n" the text view is about to insert.
    private var pendingNewlineStyle: BlockStyle?
    /// Called with the line a "Make Todo" command anchored: (anchor, title, checked).
    var onMakeTodo: ((String, String, Bool) -> Void)?
    /// The `[[` being typed: the range from `[[` to the caret, and the text after `[[`.
    private(set) var linkQuery: (range: NSRange, text: String)?
    /// Where the user dismissed a `[[` (Escape): no suggestions for it until a new `[[`.
    private var dismissedLinkQuery: Int?

    init(theme: EditorTheme) {
        self.theme = theme
    }

    private var storage: NSTextStorage? { host?.hostStorage }
    private var ns: NSString { (storage?.string ?? "") as NSString }

    // MARK: - Loading and saving

    func load(_ markdown: String) {
        guard let host else { return }
        let text = DocumentMapping.attributedString(from: BlockDocument(markdown: markdown), theme: theme)
        let selection = host.hostSelection
        afterInput = []
        staged = []
        isApplyingEdit = true
        host.hostStorage.setAttributedString(text)
        dirty = NSRange(location: 0, length: text.length)
        restyleIfNeeded()
        isApplyingEdit = false
        host.hostUndoManager?.removeAllActions()
        host.hostSelection = clamped(NSRange(location: selection.location, length: 0))
        updateTypingState()
        onStateChange?()
    }

    var document: BlockDocument {
        guard let storage else { return BlockDocument() }
        return DocumentMapping.document(from: storage)
    }

    var markdown: String { MarkdownWriter.write(document, cache: writerCache) }
    private let writerCache = MarkdownWriter.Cache()

    var isEmpty: Bool {
        guard let storage else { return true }
        let s = storage.string as NSString
        let sentinel = s.length > 0 && s.character(at: 0) == EditorText.sentinelUnit ? 1 : 0
        return s.length - sentinel <= 1 && storage.blockStyle(at: 0).kind == .paragraph
    }

    // MARK: - Paragraphs

    func paragraph(at index: Int) -> ParagraphSpan {
        let s = ns
        let length = s.length
        let i = min(max(index, 0), length)
        var start = i
        if start > 0 {
            let r = s.range(of: "\n", options: .backwards, range: NSRange(location: 0, length: start))
            start = r.location == NSNotFound ? 0 : r.location + 1
        }
        let r = s.range(of: "\n", options: [], range: NSRange(location: i, length: length - i))
        let contentEnd = r.location == NSNotFound ? length : r.location
        var contentStart = start
        if start == 0, length > 0, s.character(at: 0) == EditorText.sentinelUnit { contentStart = min(1, contentEnd) }
        return ParagraphSpan(start: start, contentStart: contentStart, contentEnd: contentEnd, end: contentEnd < length ? contentEnd + 1 : contentEnd)
    }

    /// Paragraphs touched by `range` (at least one).
    func paragraphs(in range: NSRange) -> [ParagraphSpan] {
        var out = [paragraph(at: range.location)]
        let last = max(range.location, range.upperBound - (range.length > 0 ? 1 : 0))
        while let p = out.last, p.end <= last, p.end < ns.length {
            out.append(paragraph(at: p.end))
        }
        return out
    }

    private func next(_ p: ParagraphSpan) -> ParagraphSpan? { p.end < ns.length ? paragraph(at: p.end) : nil }
    private func previous(_ p: ParagraphSpan) -> ParagraphSpan? { p.start > 0 ? paragraph(at: p.start - 1) : nil }

    func block(of p: ParagraphSpan) -> BlockStyle {
        storage?.blockStyle(at: p.styleIndex) ?? .paragraph
    }

    private func text(_ p: ParagraphSpan) -> String { ns.substring(with: p.contentRange) }

    /// A "\n", or the sentinel at 0.
    private func isSeparator(_ index: Int) -> Bool {
        guard index >= 0, index < ns.length else { return false }
        let c = ns.character(at: index)
        return c == EditorText.paragraphSeparatorUnit || (index == 0 && c == EditorText.sentinelUnit)
    }

    // MARK: - Keeping styles consistent

    /// Range still to restyle (see `storageWillProcessEditing`).
    private var dirty: NSRange?

    /// Called from the text storage's `willProcessEditing`. Gives typed text its marks and new
    /// separators their style, and notes the range to restyle.
    ///
    /// Only the edited characters change here: attribute changes outside them would widen the
    /// edited range, and TextKit then moves the caret to the end of that wider range. The rest
    /// (fonts, numbers, …) is done by `restyleIfNeeded` as its own attribute-only edit, right
    /// after the change (hosts call it from their did-change callbacks).
    func storageWillProcessEditing(characters: Bool, range editedRange: NSRange, delta: Int) {
        guard let storage, !isRestyling, storage.length > 0 else { return }
        let length = storage.length
        let location = min(editedRange.location, length)
        let edited = NSRange(location: location, length: min(editedRange.length, length - location))
        if characters {
            isRestyling = true
            stamp(edited, in: storage)
            isRestyling = false
            shiftJobs(editedRange: edited, delta: delta)
        }
        let wasClean = dirty == nil
        if let d = dirty {
            let start = min(d.location, edited.location)
            let end = max(d.upperBound + (d.upperBound > edited.location ? delta : 0), edited.upperBound)
            dirty = NSRange(location: min(start, length), length: max(min(end, length) - min(start, length), 0))
        } else {
            dirty = edited
        }
        if wasClean {
            // A safety net for changes no callback reports.
            DispatchQueue.main.async { [weak self] in self?.restyleIfNeeded() }
        }
    }

    /// Derives the look of the paragraphs touched since the last call.
    func restyleIfNeeded() {
        guard let storage, let d = dirty, !isRestyling else { return }
        dirty = nil
        guard storage.length > 0 else { return }
        isRestyling = true
        storage.beginEditing()
        restyle(d, in: storage)
        storage.endEditing()
        isRestyling = false
    }

    private func restyle(_ range: NSRange, in storage: NSTextStorage) {
        let length = storage.length
        let location = min(range.location, length - 1)
        // The paragraphs in the range, and the one after it: a changed separator styles the
        // paragraph that follows it.
        let first = paragraph(at: location)
        let lastIndex = min(max(range.upperBound, location), length - 1)
        var spans = [first]
        while let p = spans.last, p.end <= lastIndex, p.end < length {
            spans.append(paragraph(at: p.end))
        }
        for s in spans { restyleParagraph(s, in: storage) }
        updateDerived(from: first, to: spans.last!, in: storage)
    }

    /// Typed text has only the typing attributes the text view kept: characters get their
    /// marks, new separators the style of the paragraph they start.
    private func stamp(_ range: NSRange, in storage: NSTextStorage) {
        let newlineStyle = pendingNewlineStyle
        pendingNewlineStyle = nil
        guard range.length > 0 else { return }
        let s = storage.string as NSString
        var missingMarks: [NSRange] = []
        var strayBlocks: [NSRange] = []
        storage.enumerateAttributes(in: range) { attrs, r, _ in
            if attrs[.nbMarks] == nil { missingMarks.append(r) }
            if attrs[.nbBlock] != nil { strayBlocks.append(r) }
        }
        for r in missingMarks {
            storage.addAttribute(.nbMarks, value: typingMarks.rawValue, range: r)
            if let typingLink { storage.addAttribute(.nbLink, value: typingLink, range: r) }
        }
        // Only separators carry a block style.
        for r in strayBlocks {
            for i in r.location..<r.upperBound where !isSeparator(i) {
                storage.removeAttribute(.nbBlock, range: NSRange(location: i, length: 1))
            }
        }
        var i = range.location
        while i < range.upperBound {
            let found = s.range(of: "\n", options: [], range: NSRange(location: i, length: range.upperBound - i))
            guard found.location != NSNotFound else { break }
            let index = found.location
            if range == NSRange(location: index, length: 1), let newlineStyle {
                storage.addAttribute(.nbBlock, value: newlineStyle, range: found)
            } else if storage.attribute(.nbBlock, at: index, effectiveRange: nil) == nil {
                // Lines typed at once (dictation): they continue the paragraph's style.
                storage.addAttribute(.nbBlock, value: block(of: paragraph(at: index)).with(id: .some(nil)), range: found)
            }
            i = index + 1
        }
    }

    private static let derivedKeys: [NSAttributedString.Key] = {
        var keys: [NSAttributedString.Key] = [
            .nbLink, .link, .nbWebLink, .underlineStyle, .strikethroughStyle, .backgroundColor, .nbListNumber, .nbCodeShape,
        ]
        #if canImport(UIKit)
        keys += [.accessibilityTextHeadingLevel, .accessibilityTextCustom]
        #else
        keys += [.toolTip]
        #endif
        return keys
    }()

    private func restyleParagraph(_ p: ParagraphSpan, in storage: NSTextStorage) {
        guard p.end > p.start else { return }
        let block = storage.blockStyle(at: p.styleIndex)
        let anchor = min(p.contentStart, p.end - 1)
        let number = storage.attribute(.nbListNumber, at: anchor, effectiveRange: nil) as? Int
        let shape = storage.attribute(.nbCodeShape, at: anchor, effectiveRange: nil) as? Int ?? CodeShape.single
        var runs: [(NSRange, InlineMarks, String?)] = []
        if p.contentStart > p.start { runs.append((NSRange(location: p.start, length: p.contentStart - p.start), [], nil)) }
        storage.enumerateAttributes(in: p.contentRange) { attrs, range, _ in
            runs.append((range, InlineMarks(rawValue: (attrs[.nbMarks] as? Int) ?? 0), attrs[.nbLink] as? String))
        }
        if p.hasTerminator { runs.append((NSRange(location: p.contentEnd, length: 1), [], nil)) }
        for (range, marks, link) in runs {
            let wanted = theme.attributes(block: block, marks: marks, link: link, listNumber: number, codeShape: shape)
            for key in Self.derivedKeys where wanted[key] == nil {
                storage.removeAttribute(key, range: range)
            }
            storage.addAttributes(wanted, range: range)
            if marks.contains(.raw) { styleWikiLinks(in: range, block: block, marks: marks, storage: storage) }
        }
        if block.kind.hasInlineMarks { styleWebLinks(in: p.contentRange, storage: storage) }
    }

    /// Web addresses typed as plain text look and open like links.
    private func styleWebLinks(in paragraph: NSRange, storage: NSTextStorage) {
        for m in WebLinks.find(in: (storage.string as NSString).substring(with: paragraph)) {
            let range = NSRange(location: paragraph.location + m.range.location, length: m.range.length)
            // Not inside code, and not over a link that goes somewhere else.
            var isPlain = true
            storage.enumerateAttributes(in: range) { attrs, _, stop in
                let marks = InlineMarks(rawValue: (attrs[.nbMarks] as? Int) ?? 0)
                if attrs[.nbLink] != nil || attrs[.link] != nil || marks.contains(.code) {
                    isPlain = false
                    stop.pointee = true
                }
            }
            if isPlain { storage.addAttributes(theme.webLinkAttributes(m.url), range: range) }
        }
    }

    /// `[[Title]]` kept as raw text looks and clicks like a link.
    private func styleWikiLinks(in range: NSRange, block: BlockStyle, marks: InlineMarks, storage: NSTextStorage) {
        let text = (storage.string as NSString).substring(with: range)
        guard text.contains("[[") else { return }
        for m in text.matches(of: /\[\[[^\[\]\n]+\]\]/) {
            guard let title = NoteLinks.wikiTitle(String(m.output)) else { continue }
            let sub = NSRange(m.range, in: text)
            var a = theme.attributes(block: block, marks: marks, link: nil)
            theme.styleWikiLink(title, into: &a)
            storage.addAttributes(a, range: NSRange(location: range.location + sub.location, length: sub.length))
        }
    }

    private func isListOrGap(_ p: ParagraphSpan, in storage: NSTextStorage) -> Bool {
        let b = storage.blockStyle(at: p.styleIndex)
        return b.kind.isList || (b.kind == .paragraph && p.isEmpty && b.id == nil)
    }

    /// List numbers and code-line shapes depend on neighbouring paragraphs.
    private func updateDerived(from first: ParagraphSpan, to last: ParagraphSpan, in storage: NSTextStorage) {
        let length = storage.length
        // Numbers: the run of list items (and gaps) around the edit.
        var regionStart = first
        while let prev = previous(regionStart), isListOrGap(prev, in: storage) { regionStart = prev }
        var spans = [regionStart]
        while let p = spans.last, p.end < length {
            let n = paragraph(at: p.end)
            if p.end >= last.end && !isListOrGap(n, in: storage) { break }
            spans.append(n)
        }
        let items = spans.map { s -> ListNumbering.Item in
            let b = storage.blockStyle(at: s.styleIndex)
            return ListNumbering.Item(isList: b.kind.isList, isNumbered: b.kind == .numbered, indent: b.indent,
                                      isEmptyParagraph: b.kind == .paragraph && s.isEmpty && b.id == nil)
        }
        for (s, n) in zip(spans, ListNumbering.numbers(items)) where s.end > s.start {
            let current = storage.attribute(.nbListNumber, at: min(s.contentStart, s.end - 1), effectiveRange: nil) as? Int
            guard current != n else { continue }
            if let n {
                storage.addAttribute(.nbListNumber, value: n, range: s.range)
            } else {
                storage.removeAttribute(.nbListNumber, range: s.range)
            }
        }

        // Code shapes: the touched paragraphs and their neighbours.
        let stop = next(last)?.end ?? last.end
        var c = previous(first) ?? first
        while true {
            let b = storage.blockStyle(at: c.styleIndex)
            if b.isCode, c.end > c.start {
                let prevCode = previous(c).map { storage.blockStyle(at: $0.styleIndex).isCode } ?? false
                let nextCode = next(c).map { storage.blockStyle(at: $0.styleIndex).isCode } ?? false
                let shape = (prevCode ? 0 : CodeShape.top) | (nextCode ? 0 : CodeShape.bottom)
                let current = storage.attribute(.nbCodeShape, at: min(c.contentStart, c.end - 1), effectiveRange: nil) as? Int
                if current != shape {
                    storage.addAttribute(.nbCodeShape, value: shape, range: c.range)
                    storage.addAttribute(.paragraphStyle, value: theme.paragraphStyle(for: b, codeShape: shape), range: c.range)
                }
            }
            if c.end >= stop || c.end >= length { break }
            c = paragraph(at: c.end)
        }
    }

    // MARK: - Selection and typing

    /// Keeps a selection between the sentinel and the final "\n".
    func clamped(_ sel: NSRange) -> NSRange {
        let s = ns
        let length = s.length
        guard length > 0 else { return sel }
        let minimum = s.character(at: 0) == EditorText.sentinelUnit ? 1 : 0
        let maximum = max(s.character(at: length - 1) == EditorText.paragraphSeparatorUnit ? length - 1 : length, minimum)
        let start = min(max(sel.location, minimum), maximum)
        let end = min(max(sel.upperBound, start), maximum)
        return NSRange(location: start, length: end - start)
    }

    func selectionDidChange() {
        guard let host else { return }
        let sel = host.hostSelection
        let fixed = clamped(sel)
        if fixed != sel, !host.hostHasMarkedText { host.hostSelection = fixed }
        if let pending = pendingTypingMarks, pending.location != fixed.location || fixed.length > 0 {
            pendingTypingMarks = nil
        }
        updateTypingState()
        linkQuery = findLinkQuery()
        onStateChange?()
    }

    func updateTypingState() {
        guard let host, let storage else { return }
        let caret = host.hostSelection.location
        let p = paragraph(at: caret)
        let block = self.block(of: p)
        var marks: InlineMarks = []
        if caret > p.contentStart {
            marks = storage.marks(at: caret - 1)
        } else if caret < p.contentEnd {
            marks = storage.marks(at: caret)
        }
        marks.remove(.raw)
        if let pending = pendingTypingMarks, pending.location == caret { marks = pending.marks }
        // Continue a link only when typing inside it.
        var link: String?
        if caret > p.contentStart, caret < p.contentEnd, let l = storage.link(at: caret - 1), storage.link(at: caret) == l { link = l }
        typingMarks = block.kind.hasInlineMarks ? marks : []
        typingLink = block.kind.hasInlineMarks ? link : nil
        let number = storage.attribute(.nbListNumber, at: min(p.contentStart, max(p.end - 1, 0)), effectiveRange: nil) as? Int
        host.hostTypingAttributes = theme.attributes(block: block, marks: typingMarks, link: typingLink, listNumber: number)
    }

    /// Formatting at the selection, for toolbars.
    var selectionState: (block: BlockStyle, marks: InlineMarks) {
        guard let host, let storage else { return (.paragraph, []) }
        let sel = host.hostSelection
        let block = self.block(of: paragraph(at: sel.location))
        if sel.length == 0 { return (block, typingMarks) }
        var common: InlineMarks?
        let s = ns
        storage.enumerateAttribute(.nbMarks, in: sel) { value, range, _ in
            if s.substring(with: range).allSatisfy({ $0 == "\n" || $0 == "\u{FEFF}" }) { return }
            let m = InlineMarks(rawValue: (value as? Int) ?? 0)
            common = common.map { $0.intersection(m) } ?? m
        }
        return (block, common ?? [])
    }

    // MARK: - Edits

    /// A character change made by the engine.
    private func apply(_ range: NSRange, _ replacement: NSAttributedString, selection: NSRange) {
        guard let host, !isReadOnly else { return }
        isApplyingEdit = true
        host.hostReplace(range, with: replacement, selection: selection)
        restyleIfNeeded()
        isApplyingEdit = false
        host.hostSelection = clamped(host.hostSelection)
        updateTypingState()
        onTextChange?()
        onStateChange?()
    }

    /// An attribute-only change of `range`, made on a copy by `change`.
    private func applyAttributes(_ range: NSRange, _ change: (NSMutableAttributedString) -> Void) {
        guard let host, range.length > 0, !isReadOnly else { return }
        let copy = NSMutableAttributedString(attributedString: substring(range))
        change(copy)
        isApplyingEdit = true
        host.hostSetAttributes(range, from: copy)
        restyleIfNeeded()
        isApplyingEdit = false
        updateTypingState()
        onTextChange?()
        onStateChange?()
    }

    /// New block styles for paragraphs (set on the characters before them).
    private func setStyles(_ changes: [(ParagraphSpan, BlockStyle)]) {
        let changes = changes.filter { block(of: $0.0) != $0.1 }
        guard let first = changes.map(\.0.styleIndex).min(), let last = changes.map(\.0.styleIndex).max() else { return }
        applyAttributes(NSRange(location: first, length: last - first + 1)) { copy in
            for (p, style) in changes {
                copy.addAttribute(.nbBlock, value: style, range: NSRange(location: p.styleIndex - first, length: 1))
            }
        }
    }

    private func substring(_ range: NSRange) -> NSAttributedString {
        storage?.attributedSubstring(from: range) ?? NSAttributedString()
    }

    /// The character before `p` (sentinel or "\n") carrying a new style for `p`, for
    /// replacements that start there.
    private func separator(of p: ParagraphSpan, style: BlockStyle) -> NSAttributedString {
        let copy = NSMutableAttributedString(attributedString: substring(NSRange(location: p.styleIndex, length: 1)))
        copy.addAttribute(.nbBlock, value: style, range: NSRange(location: 0, length: copy.length))
        return copy
    }

    /// Runs `body`, which changes characters, as one edit the keyboard is told about.
    private func editing(_ body: () -> Void) {
        guard let host else { return }
        host.hostBeginEditing()
        body()
        host.hostEndEditing()
    }

    // MARK: - Input rules

    /// Character changes waiting for the current key press to finish. Each sits at a position
    /// that later edits keep on the same character.
    private enum Job {
        /// Remove these characters: Markdown markers whose formatting is already applied.
        /// `typing`: marks to type with if the caret ends up where they were.
        case remove(String, typing: InlineMarks?)
        /// At the separator before a "```lang" line: the line goes, the code block stays.
        case removeFence(String)
        /// At the separator before a divider line.
        case moveTextOffDivider
        case dividerToParagraph
        /// At the separator before an image or file line: text typed there moves to a line of its own,
        /// and a line whose attachment was deleted becomes an ordinary line.
        case attachmentLine
        case repair(BlockStyle)
    }

    private var afterInput: [(position: Int, job: Job)] = []
    /// Jobs for the change the text view is about to make, positioned as after that change.
    private var staged: [(position: Int, job: Job)] = []
    private var isRunningJobs = false

    private func later(_ job: Job, at position: Int) {
        staged.append((position, job))
    }

    private func shiftJobs(editedRange: NSRange, delta: Int) {
        let oldEnd = editedRange.location + editedRange.length - delta
        for i in afterInput.indices {
            let p = afterInput[i].position
            if p >= oldEnd {
                afterInput[i].position = p + delta
            } else if p > editedRange.location {
                afterInput[i].position = -1  // its characters were replaced
            }
        }
        afterInput.append(contentsOf: staged)
        staged = []
    }

    /// The host calls this after each change the text view made itself (typing, deleting).
    func didChangeText() {
        restyleIfNeeded()
        updateLinkQuery()
        guard !afterInput.isEmpty, !isRunningJobs else { return }
        let run: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, let host = self.host, !self.afterInput.isEmpty, !self.isRunningJobs else { return }
            // While text is being composed (e.g. Vietnamese Telex) wait until it is committed.
            if host.hostHasMarkedText { return }
            self.isRunningJobs = true
            self.editing {
                // Keys the keyboard applies when editing begins can queue more jobs: run them too.
                while !self.afterInput.isEmpty {
                    let (position, job) = self.afterInput.removeFirst()
                    self.perform(job, at: position)
                }
            }
            self.isRunningJobs = false
        }
        if defersAfterInput {
            DispatchQueue.main.async(execute: run)
        } else {
            run()
        }
    }

    /// Whether the text view may apply a typed change. When it returns false nothing changed
    /// but attributes (see the type comment).
    func shouldChange(_ range: NSRange, replacement text: String) -> Bool {
        if isReadOnly { return false }
        guard let host, let storage, !isApplyingEdit, !isRestyling else { return true }
        pendingNewlineStyle = nil
        staged = []
        if host.hostHasMarkedText { return true }
        if let um = host.hostUndoManager, um.isUndoing || um.isRedoing { return true }
        guard storage.length > 0 else { return true }
        let allowed = decide(range, text)
        if !allowed { staged = [] }
        return allowed
    }

    private func decide(_ range: NSRange, _ text: String) -> Bool {
        // The sentinel and the final "\n" are put back if an edit removes them.
        if range.location == 0 || range.upperBound >= ns.length {
            later(.repair(block(of: paragraph(at: min(range.upperBound, ns.length - 1)))), at: 0)
        }
        if text == "\n" { return handleReturn(range) }
        if text.isEmpty { return handleDelete(range) }

        let p = paragraph(at: range.location)
        let b = block(of: p)
        if text == "\t", range.length == 0, b.kind.isList {
            indent(by: 1)
            return false
        }
        if case .divider = b.kind { later(.moveTextOffDivider, at: p.styleIndex) }
        if b.kind.isAttachment { later(.attachmentLine, at: p.styleIndex) }
        if range.length == 0, text == " " { blockShortcut(spaceAt: range.location, in: p) }
        if range.length == 0, text.count == 1, let c = text.first, "*_`~=".contains(c) {
            inlineShortcut(c, closingAt: range.location, in: p)
        }
        return true
    }

    /// The style of the paragraph a Return starts after `b`: lists continue (unchecked, without
    /// the anchor); after a heading's end comes body text.
    private func nextStyle(after b: BlockStyle, atEnd: Bool) -> BlockStyle {
        switch b.kind {
        case .heading: atEnd ? .paragraph : b.with(id: .some(nil))
        case .checklist: b.with(kind: .checklist(checked: false), id: .some(nil))
        case .divider, .image, .file: .paragraph
        default: b.with(id: .some(nil))
        }
    }

    private func handleReturn(_ range: NSRange) -> Bool {
        let p = paragraph(at: range.location)
        let b = block(of: p)
        if range.length == 0, p.isEmpty {
            switch b.kind {
            case .bullet, .numbered, .checklist, .quote:
                // Return on an empty item leaves the list, one level at a time.
                setStyles([(p, b.kind.isList && b.indent > 0 ? b.with(indent: b.indent - 1) : .paragraph)])
                return false
            case .code where !(next(p).map { block(of: $0).isCode } ?? false):
                // Return on an empty last line leaves the code block.
                setStyles([(p, .paragraph)])
                return false
            default:
                break
            }
        }
        if range.length == 0, range.location == p.contentStart, !p.isEmpty {
            // At the start of a line: an empty line above, this one unchanged.
            setStyles([(p, nextStyle(after: b, atEnd: true))])
            pendingNewlineStyle = b
            return true
        }
        var newStyle = nextStyle(after: b, atEnd: range.upperBound >= paragraph(at: range.upperBound).contentEnd)
        if b.kind == .paragraph, range.length == 0, range.location == p.contentEnd {
            let content = text(p)
            if content == "---" || content == "***" || content == "___" {
                // A divider: the style now, the characters right after the key press.
                setStyles([(p, BlockStyle(.divider, id: b.id))])
                later(.remove(content, typing: nil), at: p.contentStart)
            } else if let m = content.wholeMatch(of: /```[ \t]*([A-Za-z0-9_+.#-]*)[ \t]*/) {
                // A code block starts on the new line; the fence line goes right after.
                newStyle = BlockStyle(.code(language: String(m.output.1)))
                later(.removeFence(content), at: p.styleIndex)
            }
        }
        pendingNewlineStyle = newStyle
        return true
    }

    private func handleDelete(_ range: NSRange) -> Bool {
        guard let host, range.length > 0 else { return true }
        let isBackspaceAtStart = range.length == 1 && isSeparator(range.location)
            && host.hostSelection == NSRange(location: range.upperBound, length: 0)
        guard isBackspaceAtStart else {
            let first = paragraph(at: range.location)
            later(.moveTextOffDivider, at: first.styleIndex)
            later(.attachmentLine, at: first.styleIndex)
            return true
        }
        let p = paragraph(at: range.upperBound)
        let b = block(of: p)
        let plain = BlockStyle.paragraph.with(id: .some(b.id))
        if b.kind.isAttachment {
            if let prev = previous(p), prev.isEmpty, block(of: prev).kind == .paragraph {
                // An empty line above the image goes (right after the key press: the image's line keeps its style).
                let at = p.contentStart
                DispatchQueue.main.async { [weak self] in self?.removeEmptyLine(beforeAttachmentAt: at) }
            } else {
                // Backspace at an image selects it; the next one deletes it.
                selectLater(p.contentRange)
            }
            return false
        }
        if let prev = previous(p), block(of: prev).kind.isAttachment, !p.isEmpty {
            // Text after an image doesn't join it: Backspace selects the image instead.
            selectLater(prev.contentRange)
            return false
        }
        if range.location == 0 {
            // At the start of the note: only the formatting can go.
            setStyles([(p, plain)])
            return false
        }
        let prev = previous(p)
        switch b.kind {
        case .paragraph, .divider:
            break
        case .code where prev.map({ block(of: $0).isCode }) ?? false:
            break  // joins code lines
        default:
            // The first Backspace removes the formatting (or one level of nesting).
            setStyles([(p, b.kind.isList && b.indent > 0 ? b.with(indent: b.indent - 1) : plain)])
            return false
        }
        if let prev, case .divider = block(of: prev).kind, !p.isEmpty {
            // Joining text to a divider replaces the divider.
            later(.dividerToParagraph, at: prev.styleIndex)
        }
        return true
    }

    /// "# ", "- ", "1. ", "[] ", "> " at the start of a paragraph: the style now, the
    /// characters right after the key press.
    private func blockShortcut(spaceAt at: Int, in p: ParagraphSpan) {
        guard at >= p.contentStart else { return }
        let b = block(of: p)
        let prefix = ns.substring(with: NSRange(location: p.contentStart, length: at - p.contentStart))
        var next: BlockStyle?
        if b.kind == .paragraph {
            switch prefix {
            case "#": next = BlockStyle(.heading(1))
            case "##": next = BlockStyle(.heading(2))
            case "###": next = BlockStyle(.heading(3))
            case "-", "*", "+", "•": next = BlockStyle(.bullet)
            case "[]", "[ ]", "-[]", "- []", "- [ ]": next = BlockStyle(.checklist(checked: false))
            case "[x]", "[X]", "- [x]", "- [X]": next = BlockStyle(.checklist(checked: true))
            case ">": next = BlockStyle(.quote)
            default:
                if prefix.wholeMatch(of: /[0-9]{1,3}[.)]/) != nil { next = BlockStyle(.numbered) }
            }
        } else if b.kind == .bullet, prefix == "[]" || prefix == "[ ]" {
            next = b.with(kind: .checklist(checked: false))
        }
        guard let next else { return }
        setStyles([(p, next.with(id: .some(b.id)))])
        later(.remove(prefix + " ", typing: nil), at: p.contentStart)
    }

    nonisolated(unsafe) private static let inlinePatterns: [(Character, Regex<(Substring, Substring)>, InlineMarks, Int)] = [
        // (closing char, pattern on the paragraph up to and including it, mark, delimiter length)
        ("`", /`([^`]+)`$/, .code, 1),
        ("*", /\*\*([^*\s](?:[^*]*[^*\s])?)\*\*$/, .bold, 2),
        ("*", /(?:^|[^*\w])\*([^*\s](?:[^*]*[^*\s])?)\*$/, .italic, 1),
        ("_", /(?:^|[^_\w])_([^_\s](?:[^_]*[^_\s])?)_$/, .italic, 1),
        ("~", /~~([^~\s](?:[^~]*[^~\s])?)~~$/, .strikethrough, 2),
        ("=", /==([^=\s](?:[^=]*[^=\s])?)==$/, .highlight, 2),
    ]

    /// `**bold**`, `*italic*`, `` `code` ``, `~~strike~~`, `==highlight==` when the closing
    /// delimiter is typed: the mark now, the delimiters right after the key press.
    private func inlineShortcut(_ typed: Character, closingAt at: Int, in p: ParagraphSpan) {
        guard let storage, at >= p.contentStart, block(of: p).kind.hasInlineMarks else { return }
        let before = ns.substring(with: NSRange(location: p.contentStart, length: at - p.contentStart)) + String(typed)
        for (char, regex, mark, delimiter) in Self.inlinePatterns where char == typed {
            guard let m = before.firstMatch(of: regex) else { continue }
            let content = String(m.output.1)
            guard !content.contains("\u{2028}") else { continue }
            let contentLength = (content as NSString).length
            let contentStart = p.contentStart + (String(before[..<m.output.1.startIndex]) as NSString).length
            let openStart = contentStart - delimiter
            guard openStart >= p.contentStart else { continue }
            if mark != .code, storage.marks(at: contentStart).contains(.code) { continue }
            var after = storage.marks(at: contentStart)
            after.remove(mark)
            after.remove(.raw)
            let delimiters = String(repeating: typed, count: delimiter)
            applyAttributes(NSRange(location: contentStart, length: contentLength)) { copy in
                copy.enumerateAttribute(.nbMarks, in: NSRange(location: 0, length: copy.length)) { value, r, _ in
                    var marks = InlineMarks(rawValue: (value as? Int) ?? 0)
                    marks.insert(mark)
                    copy.addAttribute(.nbMarks, value: marks.rawValue, range: r)
                }
            }
            later(.remove(delimiters, typing: nil), at: openStart)
            later(.remove(delimiters, typing: after), at: contentStart + contentLength)
            // Typing on after the closing delimiter is without the mark.
            pendingTypingMarks = (at + 1, after)
            return
        }
    }

    // MARK: After-input changes (each checks the text first: more keys may have come in)

    private func perform(_ job: Job, at position: Int) {
        guard position >= 0, position < ns.length else { return }
        switch job {
        case .remove(let chars, let typing):
            let range = NSRange(location: position, length: (chars as NSString).length)
            guard range.upperBound <= ns.length, ns.substring(with: range) == chars else { return }
            let caretWasAfter = host?.hostSelection == NSRange(location: range.upperBound, length: 0)
            replaceKeepingSelection(range, NSAttributedString())
            if let typing, caretWasAfter {
                pendingTypingMarks = (position, typing)
                updateTypingState()
                onStateChange?()
            }
        case .removeFence(let fence):
            guard let p = paragraph(afterSeparator: position), text(p) == fence, block(of: p).kind == .paragraph,
                  let n = next(p), block(of: n).isCode else { return }
            replaceKeepingSelection(NSRange(location: p.styleIndex, length: p.end - p.styleIndex), separator(of: p, style: block(of: n)))
        case .moveTextOffDivider:
            guard let p = paragraph(afterSeparator: position), case .divider = block(of: p).kind, !p.isEmpty else { return }
            replaceKeepingSelection(NSRange(location: p.contentStart, length: 0), theme.separator(paragraph: block(of: p), next: .paragraph))
        case .dividerToParagraph:
            guard let p = paragraph(afterSeparator: position), case .divider = block(of: p).kind, !p.isEmpty else { return }
            setStyles([(p, .paragraph)])
        case .attachmentLine:
            guard let p = paragraph(afterSeparator: position) else { return }
            tidyAttachmentLine(p)
        case .repair(let style):
            repair(firstStyle: style)
        }
    }

    /// The paragraph whose style is on the character at `index`, if that is a separator.
    private func paragraph(afterSeparator index: Int) -> ParagraphSpan? {
        guard isSeparator(index) else { return nil }
        let p = paragraph(at: index == 0 ? 0 : index + 1)
        return p.styleIndex == index ? p : nil
    }

    /// An image or file line holds just its attachment. Text typed next to it moves to a new line after
    /// it (caret included); a line whose attachment was deleted becomes an ordinary line.
    private func tidyAttachmentLine(_ p: ParagraphSpan) {
        let b = block(of: p)
        guard b.kind.isAttachment, let host else { return }
        let content = text(p) as NSString
        let k = content.range(of: EditorText.attachmentCharacter)
        if k.location == NSNotFound {
            setStyles([(p, BlockStyle.paragraph.with(id: .some(b.id)))])
            return
        }
        guard content.length > 1 else { return }
        let attachmentIndex = p.contentStart + k.location
        let moved = NSMutableAttributedString()
        if attachmentIndex > p.contentStart { moved.append(substring(NSRange(location: p.contentStart, length: attachmentIndex - p.contentStart))) }
        if attachmentIndex + 1 < p.contentEnd { moved.append(substring(NSRange(location: attachmentIndex + 1, length: p.contentEnd - attachmentIndex - 1))) }
        let replacement = NSMutableAttributedString(attributedString: substring(NSRange(location: attachmentIndex, length: 1)))
        replacement.append(theme.separator(paragraph: b, next: .paragraph))
        replacement.append(moved)
        let caretInside = host.hostSelection.location >= p.contentStart && host.hostSelection.location <= p.contentEnd
        let end = p.contentStart + replacement.length
        apply(p.contentRange, replacement, selection: caretInside ? NSRange(location: end, length: 0) : adjusted(host.hostSelection, removing: p.contentRange, inserting: replacement.length))
    }

    private func removeEmptyLine(beforeAttachmentAt index: Int) {
        let p = paragraph(at: index)
        guard block(of: p).kind.isAttachment, let prev = previous(p), prev.isEmpty, block(of: prev).kind == .paragraph else { return }
        editing {
            apply(NSRange(location: prev.styleIndex, length: p.styleIndex - prev.styleIndex + 1), separator(of: prev, style: block(of: p)),
                  selection: NSRange(location: prev.styleIndex + 1, length: 0))
        }
    }

    /// Selects `range` once the current key press is over.
    private func selectLater(_ range: NSRange) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let host = self.host, range.upperBound <= self.ns.length else { return }
            host.hostSelection = range
            self.selectionDidChange()
        }
    }

    private func adjusted(_ sel: NSRange, removing removed: NSRange, inserting count: Int) -> NSRange {
        func map(_ i: Int) -> Int {
            if i <= removed.location { return i }
            if i >= removed.upperBound { return i - removed.length + count }
            return removed.location + count
        }
        let a = map(sel.location), b = map(sel.upperBound)
        return NSRange(location: a, length: max(b - a, 0))
    }

    private func replaceKeepingSelection(_ range: NSRange, _ replacement: NSAttributedString) {
        guard let host else { return }
        apply(range, replacement, selection: adjusted(host.hostSelection, removing: range, inserting: replacement.length))
    }

    /// Puts back the sentinel at the start and the "\n" at the end.
    private func repair(firstStyle: BlockStyle) {
        guard let host else { return }
        if ns.length == 0 || ns.character(at: 0) != EditorText.sentinelUnit {
            let sel = host.hostSelection
            apply(NSRange(location: 0, length: 0), theme.separator(EditorText.sentinel, paragraph: firstStyle, next: firstStyle),
                  selection: NSRange(location: sel.location + 1, length: sel.length))
        }
        if ns.character(at: ns.length - 1) != EditorText.paragraphSeparatorUnit {
            let last = paragraph(at: ns.length - 1)
            apply(NSRange(location: ns.length, length: 0), theme.separator(paragraph: block(of: last), next: .paragraph), selection: host.hostSelection)
        }
    }

    // MARK: - Commands

    func toggle(_ mark: InlineMarks) {
        guard let host, let storage, !isReadOnly else { return }
        let sel = host.hostSelection
        if sel.length == 0 {
            var marks = typingMarks
            marks.formSymmetricDifference(mark)
            pendingTypingMarks = (sel.location, marks)
            updateTypingState()
            onStateChange?()
            return
        }
        var allHave = true
        let s = ns
        storage.enumerateAttribute(.nbMarks, in: sel) { value, range, stop in
            if s.substring(with: range).allSatisfy({ $0 == "\n" || $0 == "\u{FEFF}" }) { return }
            if !InlineMarks(rawValue: (value as? Int) ?? 0).contains(mark) { allHave = false; stop.pointee = true }
        }
        applyAttributes(sel) { copy in
            copy.enumerateAttribute(.nbMarks, in: NSRange(location: 0, length: copy.length)) { value, r, _ in
                var marks = InlineMarks(rawValue: (value as? Int) ?? 0)
                if allHave { marks.remove(mark) } else { marks.insert(mark) }
                copy.addAttribute(.nbMarks, value: marks.rawValue, range: r)
            }
        }
    }

    private static func sameFamily(_ a: Block.Kind, _ b: Block.Kind) -> Bool {
        switch (a, b) {
        case (.checklist, .checklist), (.code, .code): true
        default: a == b
        }
    }

    /// Sets the block kind of every paragraph in the selection; applying a kind the paragraphs
    /// already have turns them back into body text.
    func setBlock(_ kind: Block.Kind) {
        guard let host else { return }
        if case .divider = kind {
            insertDivider()
            return
        }
        let spans = paragraphs(in: host.hostSelection).filter { !block(of: $0).kind.isAttachment }
        guard !spans.isEmpty else { return }
        let blocks = spans.map(block(of:))
        let toggleOff = kind != .paragraph && blocks.allSatisfy { Self.sameFamily($0.kind, kind) }
        let target: Block.Kind = toggleOff ? .paragraph : kind
        setStyles(zip(spans, blocks).map { s, b in
            if case .checklist = target, case .checklist = b.kind { return (s, b) }
            return (s, BlockStyle(target, indent: b.indent, id: b.id))
        })
    }

    func indent(by delta: Int) {
        guard let host else { return }
        setStyles(paragraphs(in: host.hostSelection).compactMap { s in
            let b = block(of: s)
            return b.kind.isList ? (s, b.with(indent: b.indent + delta)) : nil
        })
    }

    func toggleChecklistItem(atParagraphStart start: Int) {
        let p = paragraph(at: start)
        let b = block(of: p)
        guard case .checklist(let checked) = b.kind else { return }
        setStyles([(p, b.with(kind: .checklist(checked: !checked)))])
    }

    /// Checks or unchecks the checklist items in the selection (all get the state the first one doesn't have),
    /// so boxes can be used from the keyboard and with VoiceOver.
    func toggleChecked() {
        guard let host else { return }
        let items = paragraphs(in: host.hostSelection).map { ($0, block(of: $0)) }.filter {
            if case .checklist = $0.1.kind { true } else { false }
        }
        guard let first = items.first else { return }
        let checked = !first.1.isChecked
        setStyles(items.map { ($0.0, $0.1.with(kind: .checklist(checked: checked))) })
    }

    func insertDivider() {
        editing { insertDividerNow() }
    }

    private func insertDividerNow() {
        guard let host else { return }
        let p = paragraph(at: host.hostSelection.location)
        let b = block(of: p)
        if p.isEmpty, b.kind == .paragraph {
            // This empty line becomes the divider, and a new empty line follows.
            let replacement = NSMutableAttributedString(attributedString: separator(of: p, style: BlockStyle(.divider)))
            replacement.append(theme.separator(paragraph: BlockStyle(.divider), next: .paragraph))
            apply(NSRange(location: p.styleIndex, length: 1), replacement, selection: NSRange(location: p.styleIndex + 2, length: 0))
        } else {
            let replacement = NSMutableAttributedString(attributedString: theme.separator(paragraph: b, next: BlockStyle(.divider)))
            replacement.append(theme.separator(paragraph: BlockStyle(.divider), next: .paragraph))
            apply(NSRange(location: p.contentEnd, length: 0), replacement, selection: NSRange(location: p.contentEnd + 2, length: 0))
        }
    }

    /// Asks for a URL and links the selection (or inserts the URL as a link).
    func editLink() {
        guard let host, let storage, !isReadOnly else { return }
        let sel = host.hostSelection
        guard block(of: paragraph(at: sel.location)).kind.hasInlineMarks else { return }
        let current = sel.length > 0 ? storage.link(at: sel.location) : (sel.location > 0 ? storage.link(at: sel.location - 1) : nil)
        host.hostPromptForLink(current: current) { [weak self] url in
            guard let self, let url else { return }
            self.setLink(url.isEmpty ? nil : url, range: sel)
        }
    }

    func setLink(_ url: String?, range sel: NSRange) {
        if sel.length == 0 {
            guard let url else { return }
            editing {
                let sel = clamped(sel)
                let p = paragraph(at: sel.location)
                let text = NSMutableAttributedString(string: url, attributes: theme.attributes(block: block(of: p), marks: [], link: url))
                apply(sel, text, selection: NSRange(location: sel.location + text.length, length: 0))
            }
            return
        }
        applyAttributes(sel) { copy in
            let all = NSRange(location: 0, length: copy.length)
            if let url { copy.addAttribute(.nbLink, value: url, range: all) } else { copy.removeAttribute(.nbLink, range: all) }
        }
    }

    // MARK: - Copy and paste

    /// The selection as Markdown (for the pasteboard) and as plain text.
    func copySelection() -> (markdown: String, plain: String)? {
        guard let host, let storage else { return nil }
        let sel = host.hostSelection
        guard sel.length > 0 else { return nil }
        let plain = DocumentMapping.storedText(ns.substring(with: sel))
        let doc = DocumentMapping.document(from: storage, range: sel)
        if doc.blocks.count == 1, !sel.containsParagraphEnd(in: ns), doc.blocks[0].kind.hasInlineMarks {
            // Part of one paragraph: just the inline Markdown.
            return (MarkdownWriter.inline(doc.blocks[0].content), plain)
        }
        var md = doc.markdown
        if md.hasSuffix("\n") { md.removeLast() }
        return (md, plain)
    }

    /// Pasted or dropped text. Several lines are read as Markdown (lists, headings, …); one
    /// line is inserted as is.
    func insert(plainText: String, replacing range: NSRange) {
        editing { insertNow(plainText: plainText, replacing: range) }
    }

    func insert(markdown: String, replacing range: NSRange) {
        editing { insertNow(markdown: markdown, replacing: range) }
    }

    private func insertNow(plainText: String, replacing range: NSRange) {
        let text = plainText.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.contains("\n") {
            insert(document: BlockDocument(markdown: text), replacing: range)
        } else {
            insert(inline: InlineText(text), replacing: range)
        }
    }

    private func insertNow(markdown: String, replacing range: NSRange) {
        var md = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        if md.hasSuffix("\n") { md.removeLast() }
        let doc = BlockDocument(markdown: md)
        if !md.contains("\n"), doc.blocks.count == 1, doc.blocks[0].kind == .paragraph {
            insert(inline: doc.blocks[0].content, replacing: range)
        } else {
            insert(document: doc, replacing: range)
        }
    }

    private func insert(inline content: InlineText, replacing range: NSRange) {
        var range = clamped(range)
        if range.length == 0, block(of: paragraph(at: range.location)).kind.isAttachment {
            range = NSRange(location: lineAfterAttachment(at: range.location), length: 0)
        }
        let insertion = DocumentMapping.content(content, style: block(of: paragraph(at: range.location)), theme: theme)
        apply(range, insertion, selection: NSRange(location: range.location + insertion.length, length: 0))
    }

    private func insert(document doc: BlockDocument, replacing selection: NSRange) {
        var blocks = doc.blocks
        while blocks.last?.isEmptyParagraph == true { blocks.removeLast() }
        guard !blocks.isEmpty else { return }
        if blocks.count == 1, blocks[0].kind == .paragraph {
            insert(inline: blocks[0].content, replacing: selection)
            return
        }
        let lines = DocumentMapping.lines(of: BlockDocument(blocks)).map {
            DocumentMapping.Line(style: $0.style.with(id: .some(nil)), content: $0.content)
        }
        let selection = clamped(selection)
        if selection.length > 0 {
            apply(selection, NSAttributedString(), selection: NSRange(location: selection.location, length: 0))
        }
        let caret = selection.location
        let p = paragraph(at: caret)
        let current = block(of: p)
        let pasted = DocumentMapping.insertion(lines, theme: theme)
        let replacement = NSMutableAttributedString()

        if p.isEmpty || caret == p.contentStart {
            // The pasted paragraphs start here; a non-empty line moves below them.
            replacement.append(separator(of: p, style: lines[0].style))
            replacement.append(pasted)
            let end = p.styleIndex + replacement.length
            if !p.isEmpty { replacement.append(theme.separator(paragraph: lines.last!.style, next: current)) }
            apply(NSRange(location: p.styleIndex, length: 1), replacement, selection: NSRange(location: end, length: 0))
        } else {
            // After text: the pasted paragraphs follow; the rest of the line comes after them.
            replacement.append(theme.separator(paragraph: current, next: lines[0].style))
            replacement.append(pasted)
            let end = caret + replacement.length
            if caret < p.contentEnd {
                replacement.append(theme.separator(paragraph: lines.last!.style, next: current.with(id: .some(nil))))
            }
            apply(NSRange(location: caret, length: 0), replacement, selection: NSRange(location: end, length: 0))
        }
    }

    // MARK: - Attachments

    /// A new empty line right after the image or file line at `index`; returns where it starts.
    private func lineAfterAttachment(at index: Int) -> Int {
        let p = paragraph(at: index)
        apply(NSRange(location: p.contentEnd, length: 0), theme.separator(paragraph: block(of: p), next: .paragraph),
              selection: NSRange(location: p.contentEnd + 1, length: 0))
        return p.contentEnd + 1
    }

    /// Images and files at the caret, each on its own line, with the caret on a line after them.
    func insertAttachments(_ kinds: [Block.Kind]) {
        guard let host, !kinds.isEmpty, !isReadOnly else { return }
        editing {
            let sel = clamped(host.hostSelection)
            let p = paragraph(at: sel.location)
            // At the start of a line of text the attachments go above it, and the caret stays on it.
            let beforeText = sel.length == 0 && sel.location == p.contentStart && !p.isEmpty && !block(of: p).kind.isAttachment
            insert(document: BlockDocument(kinds.map { Block($0) }), replacing: sel)
            let caret = host.hostSelection.location
            let now = paragraph(at: caret)
            guard block(of: now).kind.isAttachment else { return }
            if beforeText, let following = next(now) {
                host.hostSelection = NSRange(location: following.contentStart, length: 0)
                selectionDidChange()
            } else {
                _ = lineAfterAttachment(at: caret)
            }
        }
    }

    /// Redraws the attachments showing `source` (its picture arrived or failed).
    func refreshAttachments(source: String) {
        guard let storage, storage.length > 0 else { return }
        var ranges: [NSRange] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let a = value as? NotebookAttachment, a.source == source { ranges.append(range) }
        }
        guard !ranges.isEmpty else { return }
        isRestyling = true
        storage.beginEditing()
        for r in ranges { storage.edited(.editedAttributes, range: r, changeInLength: 0) }
        storage.endEditing()
        isRestyling = false
    }

    /// The image or file at a character, if there is one.
    func attachment(at index: Int) -> NotebookAttachment? {
        guard let storage, index >= 0, index < storage.length else { return nil }
        return storage.attribute(.attachment, at: index, effectiveRange: nil) as? NotebookAttachment
    }

    // MARK: - Links between notes

    /// Looks for a `[[` being typed before the caret (no `]` yet, on this line, not in code).
    func updateLinkQuery() {
        let old = linkQuery
        linkQuery = findLinkQuery()
        if old?.range != linkQuery?.range || old?.text != linkQuery?.text { onStateChange?() }
    }

    private func findLinkQuery() -> (range: NSRange, text: String)? {
        guard let host, let storage, host.hostSelection.length == 0, !host.hostHasMarkedText else { return nil }
        let caret = host.hostSelection.location
        let p = paragraph(at: caret)
        guard block(of: p).kind.hasInlineMarks, caret > p.contentStart else { return nil }
        let start = max(p.contentStart, caret - 80)
        let before = ns.substring(with: NSRange(location: start, length: caret - start)) as NSString
        let open = before.range(of: "[[", options: .backwards)
        guard open.location != NSNotFound else { return nil }
        let query = before.substring(from: open.location + 2)
        guard !query.contains("]"), !query.contains("["), !query.contains("\u{2028}"), (query as NSString).length <= 60 else { return nil }
        let openIndex = start + open.location
        if dismissedLinkQuery == openIndex { return nil }
        if storage.marks(at: openIndex).contains(.code) || storage.link(at: openIndex) != nil { return nil }
        return (NSRange(location: openIndex, length: caret - openIndex), query)
    }

    /// Stops suggesting notes for the `[[` being typed.
    func dismissLinkQuery() {
        guard let q = linkQuery else { return }
        dismissedLinkQuery = q.range.location
        linkQuery = nil
        onStateChange?()
    }

    /// Replaces the `[[…` being typed with a link to the note.
    func completeNoteLink(noteID: String, title: String) {
        guard let q = findLinkQuery() ?? linkQuery, q.range.upperBound <= ns.length else { return }
        editing {
            let p = paragraph(at: q.range.location)
            var range = q.range
            // "]]" typed already (or added by a keyboard) goes too.
            if range.upperBound + 2 <= p.contentEnd, ns.substring(with: NSRange(location: range.upperBound, length: 2)) == "]]" { range.length += 2 }
            let text = NSAttributedString(string: title.isEmpty ? String(localized: "Untitled") : title,
                                          attributes: theme.attributes(block: block(of: p), marks: [], link: NoteLinks.destination(noteID: noteID)))
            apply(range, text, selection: NSRange(location: range.location + text.length, length: 0))
        }
        linkQuery = nil
        onStateChange?()
    }

    /// Types `[[` at the caret, which starts suggesting notes.
    func startNoteLink() {
        guard let host, !isReadOnly else { return }
        let sel = clamped(host.hostSelection)
        if block(of: paragraph(at: sel.location)).kind.isAttachment { return }
        dismissedLinkQuery = nil
        insert(plainText: "[[", replacing: sel)
        updateLinkQuery()
    }

    /// What a link, web address, `[[Title]]`, image or file at a character opens.
    func link(at index: Int) -> EditorLink? {
        guard let storage, index >= 0, index < storage.length else { return nil }
        if let a = attachment(at: index) { return .attachment(a.source) }
        if let dest = storage.link(at: index) {
            if let id = NoteLinks.noteID(fromDestination: dest) { return .note(id) }
            if let url = URL(string: dest), url.scheme != nil { return .url(url) }
            return nil
        }
        if let url = storage.attribute(.nbWebLink, at: index, effectiveRange: nil) as? URL { return .url(url) }
        if let url = storage.attribute(.link, at: index, effectiveRange: nil) as? URL, url.scheme == "x-notebook-wiki" {
            return URLComponents(url: url, resolvingAgainstBaseURL: false).map { .wiki($0.path) }
        }
        return nil
    }

    // MARK: - Todos from lines

    /// Makes a todo of each line in the selection (text lines become checklist items) and links them
    /// with an anchor. Lines that already have a todo are reported again (the app opens it).
    func makeTodoFromLine() {
        guard let host, !isReadOnly else { return }
        var changes: [(ParagraphSpan, BlockStyle)] = []
        var made: [(String, String, Bool)] = []
        for p in paragraphs(in: host.hostSelection) {
            let b = block(of: p)
            guard b.kind.hasInlineMarks else { continue }
            let title = DocumentMapping.storedText(text(p)).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { continue }
            let anchor = b.id ?? LineTodoLink.newAnchor()
            var kind = b.kind
            if case .checklist = kind {} else { kind = .checklist(checked: false) }
            changes.append((p, BlockStyle(kind, indent: b.kind.isList ? b.indent : 0, id: anchor)))
            made.append((anchor, title, kind == .checklist(checked: true)))
        }
        setStyles(changes)
        for m in made { onMakeTodo?(m.0, m.1, m.2) }
    }

    // MARK: - Hit testing

    /// The character drawn at `point` (text container coordinates), if the point is on it.
    func characterIndex(at point: CGPoint, layoutManager: NSTextLayoutManager) -> Int? {
        guard let fragment = layoutManager.textLayoutFragment(for: point), let content = layoutManager.textContentManager else { return nil }
        let frame = fragment.layoutFragmentFrame
        let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        guard let line = fragment.textLineFragments.first(where: { $0.typographicBounds.insetBy(dx: 0, dy: -2).contains(local) }) else { return nil }
        let inLine = CGPoint(x: local.x - line.typographicBounds.minX, y: local.y - line.typographicBounds.minY)
        let i = line.characterIndex(for: inLine)
        let range = line.characterRange
        // The character whose box holds the point: the one at `i` or the one before it.
        for k in [i, i - 1] where k >= range.location && k < range.upperBound {
            let x0 = line.locationForCharacter(at: k).x, x1 = line.locationForCharacter(at: k + 1).x
            if inLine.x >= min(x0, x1) - 1 && inLine.x <= max(x0, x1) + 1 {
                let paragraphStart = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
                return paragraphStart + k
            }
        }
        return nil
    }

    /// The linked todo whose badge is at `point`, if any.
    func linkedTodoBadge(at point: CGPoint, layoutManager: NSTextLayoutManager) -> String? {
        guard let fragment = layoutManager.textLayoutFragment(for: point) as? BlockLayoutFragment,
              let badge = fragment.badgeRect(), let anchor = fragment.block.id else { return nil }
        let frame = fragment.layoutFragmentFrame
        return badge.offsetBy(dx: frame.minX, dy: frame.minY).insetBy(dx: -8, dy: -6).contains(point) ? anchor : nil
    }

    // MARK: - Checkbox hit testing

    /// The paragraph whose checkbox is at `point` (text container coordinates), if any.
    func checklistParagraph(at point: CGPoint, layoutManager: NSTextLayoutManager) -> Int? {
        guard let fragment = layoutManager.textLayoutFragment(for: point) as? BlockLayoutFragment,
              let box = fragment.checkboxRect() else { return nil }
        let frame = fragment.layoutFragmentFrame
        let hit = box.offsetBy(dx: frame.minX, dy: frame.minY).insetBy(dx: -8, dy: -6)
        guard hit.contains(point), let content = layoutManager.textContentManager else { return nil }
        return content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
    }
}

extension NSRange {
    /// Whether the range includes a paragraph's "\n".
    func containsParagraphEnd(in s: NSString) -> Bool {
        length > 0 && s.range(of: "\n", options: [], range: self).location != NSNotFound
    }
}
