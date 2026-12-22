#if os(macOS)
import AppKit
import NotebookCore
import Testing
@testable import NotebookEditor

/// Drives the real Mac text view through the same calls typing makes, and checks the
/// Markdown that comes out. The iPhone shares the engine; only the thin view wrapper differs.
@MainActor
struct Harness {
    let view: EditorTextView
    let coordinator: EditorCoordinator
    var engine: EditorEngine { coordinator.engine }

    init(_ markdown: String = "", controller: EditorController = EditorController(), onCommit: @escaping (String) -> Void = { _ in }) {
        coordinator = EditorCoordinator(controller: controller)
        view = EditorTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: 0, y: 0, width: 500, height: 800)
        coordinator.attach(view)
        coordinator.session.onCommit = onCommit
        coordinator.session.update(markdown: markdown)
    }

    var markdown: String { engine.markdown }
    /// The visible text: without the sentinel at the start (see EditorAttributes.swift).
    var text: String { String(view.string.dropFirst()) }

    func type(_ s: String) {
        for ch in s {
            if ch == "\n" {
                view.insertNewline(nil)
            } else {
                view.insertText(String(ch), replacementRange: view.selectedRange())
            }
        }
    }

    func backspace(_ times: Int = 1) {
        for _ in 0..<times { view.deleteBackward(nil) }
    }

    /// Positions are in the visible text (`text`).
    func caret(_ location: Int) { view.setSelectedRange(NSRange(location: location + 1, length: 0)) }
    func select(_ location: Int, _ length: Int) { view.setSelectedRange(NSRange(location: location + 1, length: length)) }
    func caretAtEnd() { caret(text.utf16.count - 1) }

    func numbers() -> [Int?] {
        let storage = view.textStorage!
        var out: [Int?] = []
        var p = engine.paragraph(at: 0)
        while p.end > p.start {
            out.append(storage.attribute(.nbListNumber, at: p.contentEnd, effectiveRange: nil) as? Int)
            if p.end >= storage.length { break }
            p = engine.paragraph(at: p.end)
        }
        return out
    }
}

@MainActor
@Suite("Editor")
struct EditorTests {
    @Test func loadsAndSavesMarkdownUnchanged() {
        let md = "# Title\n\nSome **bold** and *italic* text.\n\n- one\n    - two\n1. first\n2. second\n- [ ] todo ^t-1\n- [x] done\n\n> quote\n\n```swift\nlet x = 1\nprint(x)\n```\n\n---\n\nEnd with [a link](https://example.com).\n"
        let h = Harness(md)
        #expect(h.markdown == md)
        #expect(h.text.hasSuffix("\n"))
        #expect(!h.text.contains("\u{2028}"))  // each code line is a paragraph
    }

    @Test func emptyDocument() {
        let h = Harness("")
        #expect(h.text == "\n")
        #expect(h.markdown == "")
        h.type("Hello")
        #expect(h.markdown == "Hello\n")
    }

    @Test func markdownBlockShortcuts() {
        let h = Harness()
        h.type("# Title\n")
        h.type("- item\n")
        h.type("second\n\n")
        h.type("1. one\ntwo\n\n")
        h.type("[] task\n\n")
        h.type("> wise words\n\n")
        h.type("plain")
        // Return on an empty item leaves the list; the next shortcut starts a new one right there.
        #expect(h.markdown == "# Title\n\n- item\n- second\n1. one\n2. two\n- [ ] task\n\n> wise words\n\nplain\n")
    }

    @Test func inlineShortcuts() {
        let h = Harness()
        h.type("a **bold** b *it* c `code` d ~~gone~~ e ==mark== f")
        #expect(h.markdown == "a **bold** b *it* c `code` d ~~gone~~ e ==mark== f\n")
        // Text typed after a shortcut is plain.
        let doc = h.engine.document
        #expect(doc.blocks[0].content.runs.map(\.marks) == [[], .bold, [], .italic, [], .code, [], .strikethrough, [], .highlight, []])
    }

    @Test func asterisksThatAreNotMarkdownStayText() {
        let h = Harness()
        h.type("5 * 3 = 15 and snake_case")
        #expect(h.engine.document.blocks[0].content.runs.count == 1)
        #expect(h.markdown == "5 * 3 = 15 and snake_case\n")
    }

    @Test func returnInListsAndHeadings() {
        let h = Harness("- [x] done ^t-1\n")
        h.caretAtEnd()
        h.type("\nnext")
        // The new item is unchecked and does not copy the anchor.
        #expect(h.markdown == "- [x] done ^t-1\n- [ ] next\n")
        h.type("\n\n")
        #expect(h.markdown == "- [x] done ^t-1\n- [ ] next\n")
        h.type("after")
        #expect(h.markdown == "- [x] done ^t-1\n- [ ] next\n\nafter\n")

        let heading = Harness("# Head\n")
        heading.caretAtEnd()
        heading.type("\nbody")
        #expect(heading.markdown == "# Head\n\nbody\n")
    }

    @Test func returnInTheMiddleSplitsTheItem() {
        let h = Harness("- abcd\n")
        h.caret(2)  // the text is "abcd\n": list markers are drawn, not typed
        h.type("\n")
        #expect(h.markdown == "- ab\n- cd\n")
    }

    @Test func returnAtStartOfItemInsertsAbove() {
        let h = Harness("- [x] done ^a\n")
        h.caret(0)
        h.type("\n")
        #expect(h.markdown == "- [ ]\n- [x] done ^a\n")
    }

    @Test func nestedEmptyItemOutdentsBeforeLeaving() {
        let h = Harness("- a\n    - b\n")
        h.caretAtEnd()
        h.type("\n\n")
        #expect(h.markdown == "- a\n    - b\n-\n")
        h.type("\n")
        #expect(h.markdown == "- a\n    - b\n")
    }

    @Test func backspaceRemovesFormattingThenJoins() {
        let h = Harness("Para\n\n- item\n")
        // The text is "Para\nitem\n" (the blank line only separates blocks in Markdown).
        h.caret(5)
        h.backspace()
        #expect(h.markdown == "Para\n\nitem\n")
        h.backspace()
        #expect(h.markdown == "Paraitem\n")
    }

    @Test func joiningKeepsTheFirstParagraphsStyle() {
        let h = Harness("# Head\n\n\nbody\n")
        // The text is "Head\n\nbody\n": one empty paragraph between them.
        h.caret(6)
        h.backspace()
        #expect(h.view.selectedRange() == NSRange(location: 6, length: 0))
        h.backspace()
        #expect(h.markdown == "# Headbody\n")
    }

    @Test func tabIndentsListItems() {
        let h = Harness("- a\n- b\n")
        h.caret(4)
        h.view.insertTab(nil)
        #expect(h.markdown == "- a\n    - b\n")
        h.view.insertBacktab(nil)
        #expect(h.markdown == "- a\n- b\n")
    }

    @Test func numberingFollowsEdits() {
        let h = Harness("1. a\n2. b\n3. c\n")
        #expect(h.numbers() == [1, 2, 3])
        h.caret(2)  // start of "b"
        h.backspace()  // "b" becomes body text: numbering restarts after it
        #expect(h.numbers() == [1, nil, 1])
        #expect(h.markdown == "1. a\n\nb\n\n1. c\n")
    }

    @Test func codeBlocks() {
        let h = Harness()
        h.type("```js\nlet x = 1\nlet y = 2\n\nafter")
        #expect(h.markdown == "```js\nlet x = 1\nlet y = 2\n```\n\nafter\n")
    }

    @Test func dividerShortcutAndTypingOnADivider() {
        let h = Harness()
        h.type("---\nbelow")
        #expect(h.markdown == "---\n\nbelow\n")
        h.caret(0)
        h.type("x")
        #expect(h.markdown == "---\n\nx\n\nbelow\n")
    }

    @Test func toggleMarksAndBlocks() {
        let h = Harness("hello world\n")
        h.select(0, 5)
        h.engine.toggle(.bold)
        #expect(h.markdown == "**hello** world\n")
        h.engine.toggle(.bold)
        #expect(h.markdown == "hello world\n")
        h.engine.setBlock(.checklist(checked: false))
        #expect(h.markdown == "- [ ] hello world\n")
        h.engine.setBlock(.checklist(checked: false))
        #expect(h.markdown == "hello world\n")
    }

    @Test func checkboxToggle() {
        let h = Harness("- [ ] task\n")
        h.engine.toggleChecklistItem(atParagraphStart: 0)
        #expect(h.markdown == "- [x] task\n")
    }

    @Test func blockConversionToAndFromCode() {
        let h = Harness("a\n\nb\n\nc\n")
        h.select(0, 5)
        h.engine.setBlock(.code(language: ""))
        #expect(h.markdown == "```\na\nb\nc\n```\n")
        h.engine.setBlock(.code(language: ""))
        #expect(h.markdown == "a\n\nb\n\nc\n")
    }

    @Test func selectAllAndTypeKeepsTheFinalNewline() {
        let h = Harness("# a\n\n- b\n")
        h.view.selectAll(nil)
        h.type("x")
        #expect(h.text == "x\n")
        #expect(h.markdown == "# x\n")
    }

    @Test func copyAndPasteMarkdown() {
        let h = Harness("Intro\n\n- one\n- two\n")
        h.select(0, h.text.utf16.count - 1)
        let copied = h.engine.copySelection()
        #expect(copied?.markdown == "Intro\n\n- one\n- two")
        #expect(copied?.plain == "Intro\none\ntwo")

        let target = Harness("Start end\n")
        target.caret(6)
        target.engine.insert(markdown: "**bold**", replacing: target.view.selectedRange())
        #expect(target.markdown == "Start **bold**end\n")
        target.caretAtEnd()
        target.engine.insert(plainText: "# Pasted\n- x\n- y", replacing: target.view.selectedRange())
        #expect(target.markdown == "Start **bold**end\n\n# Pasted\n\n- x\n- y\n")
    }

    @Test func typingAfterAMarkCommandUsesIt() {
        let h = Harness("a\n")
        h.caretAtEnd()
        h.engine.toggle(.bold)
        h.type("bc")
        h.engine.toggle(.bold)
        h.type("d")
        #expect(h.markdown == "a**bc**d\n")
    }

    @Test func backspaceAtTheStartOfTheNote() {
        let h = Harness("# Title\n")
        h.caret(0)
        h.backspace()
        #expect(h.markdown == "Title\n")
        h.backspace()
        #expect(h.markdown == "Title\n")
        #expect(h.view.string.hasPrefix("\u{FEFF}"))
    }

    @Test func joiningTextOntoADividerReplacesIt() {
        let h = Harness("---\n\ntext\n")
        h.caret(1)  // the text is "\ntext\n": the divider is an empty paragraph
        h.backspace()
        #expect(h.markdown == "text\n")
    }

    @Test func returnInsideCodeAndLeavingIt() {
        let h = Harness("```\nab\n```\n")
        h.caret(1)
        h.type("\n")
        #expect(h.markdown == "```\na\nb\n```\n")
        h.caretAtEnd()
        h.type("\n\nafter")
        #expect(h.markdown == "```\na\nb\n```\n\nafter\n")
    }

    @Test func pasteAtTheStartOfALine() {
        let h = Harness("end\n")
        h.caret(0)
        h.engine.insert(markdown: "# Head\n- item", replacing: h.view.selectedRange())
        #expect(h.markdown == "# Head\n\n- item\n\nend\n")
        #expect(h.view.selectedRange() == NSRange(location: 1 + "Head\nitem".utf16.count, length: 0))
    }

    @Test func shortcutsSurviveFastTyping() {
        // On iOS marker characters are removed after the key press; a fast typist (or a
        // hardware keyboard) can get several keys in first.
        let h = Harness()
        h.engine.defersAfterInput = true
        h.type("- first item\nsecond\n\n[] buy **milk** now\n\n```js\nlet x\n\n---\nend")
        h.engine.defersAfterInput = false
        h.engine.didChangeText()
        #expect(h.markdown == "- first item\n- second\n- [ ] buy **milk** now\n\n```js\nlet x\n```\n\n---\n\nend\n")
        #expect(h.view.selectedRange() == NSRange(location: h.view.string.utf16.count - 1, length: 0))
    }

    @Test func outsideChangesAreAdoptedUnlessTyping() {
        let h = Harness("one\n")
        var commits: [String] = []
        h.coordinator.session.onCommit = { commits.append($0) }
        h.coordinator.session.update(markdown: "two\n")
        #expect(h.markdown == "two\n")
        h.caretAtEnd()
        h.type("!")
        // Unsaved typing wins over a change arriving now…
        h.coordinator.session.update(markdown: "three\n")
        #expect(h.markdown == "two!\n")
        // …and is saved.
        h.coordinator.session.flush()
        #expect(commits == ["two!\n"])
        // Its own save coming back is ignored.
        h.coordinator.session.update(markdown: "two!\n")
        #expect(h.markdown == "two!\n")
    }
}
#endif
