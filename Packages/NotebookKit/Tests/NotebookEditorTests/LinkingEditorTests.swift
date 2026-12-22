#if os(macOS)
import AppKit
import NotebookCore
import Testing
@testable import NotebookEditor

/// Images, files, note links and todos made from lines, through the real Mac text view.
@MainActor
@Suite("Editor: attachments and links")
struct LinkingEditorTests {
    /// Lets work queued on the main queue (selection after Backspace, …) run.
    func settle() async {
        try? await Task.sleep(for: .milliseconds(30))
    }

    @Test func attachmentsLoadAndSaveUnchanged() {
        let md = "Intro\n\n![Cat](../attachments/1.png)\n\n[Plan.pdf](../attachments/2.pdf)\n\nEnd\n"
        let h = Harness(md)
        #expect(h.markdown == md)
        #expect(h.text == "Intro\n\u{FFFC}\n\u{FFFC}\nEnd\n")
        #expect(h.engine.attachment(at: 7)?.source == "../attachments/1.png")
    }

    @Test func textTypedNextToAnImageGetsItsOwnLine() {
        let h = Harness("![](../attachments/1.png)\n")
        h.caret(1)  // after the image
        h.type("Caption")
        #expect(h.markdown == "![](../attachments/1.png)\n\nCaption\n")
        // The caret moved with the text.
        h.type("!")
        #expect(h.markdown == "![](../attachments/1.png)\n\nCaption!\n")
    }

    @Test func returnAroundAnImage() {
        let h = Harness("![](../attachments/1.png)\n")
        h.caret(0)
        h.type("\n")
        #expect(h.markdown == "\n![](../attachments/1.png)\n")
        h.caretAtEnd()
        h.type("\nafter")
        #expect(h.markdown == "\n![](../attachments/1.png)\n\nafter\n")
    }

    @Test func backspaceSelectsThenDeletesAnImage() async {
        let h = Harness("![](../attachments/1.png)\n\ntext\n")
        h.caret(2)  // start of "text"
        h.backspace()
        await settle()
        #expect(h.markdown == "![](../attachments/1.png)\n\ntext\n")
        #expect(h.view.selectedRange() == NSRange(location: 1, length: 1))
        h.backspace()
        await settle()
        #expect(h.text == "\ntext\n")
        #expect(h.engine.document.blocks.map(\.kind) == [.paragraph, .paragraph])
    }

    @Test func backspaceRemovesAnEmptyLineAboveAnImage() async {
        let h = Harness("a\n\n\n![](../attachments/1.png)\n")
        #expect(h.text == "a\n\n\u{FFFC}\n")
        h.caret(3)  // before the image
        h.backspace()
        await settle()
        #expect(h.markdown == "a\n\n![](../attachments/1.png)\n")
        #expect(h.text == "a\n\u{FFFC}\n")
    }

    @Test func formattingCommandsLeaveImagesAlone() {
        let h = Harness("a\n\n![](../attachments/1.png)\n")
        h.select(0, 3)
        h.engine.setBlock(.bullet)
        #expect(h.markdown == "- a\n\n![](../attachments/1.png)\n")
    }

    @Test func insertingAttachments() {
        let h = Harness("one\n\ntwo\n")
        h.caret(4)  // start of "two"
        h.engine.insertAttachments([.image(source: "../attachments/x.png", alt: ""), .file(source: "../attachments/y.pdf", name: "y.pdf")])
        #expect(h.markdown == "one\n\n![](../attachments/x.png)\n\n[y.pdf](../attachments/y.pdf)\n\ntwo\n")
        h.type("2")
        #expect(h.markdown.hasSuffix("\n\n2two\n"))
        // On an empty line the attachments replace it, and the caret is on a new line after them.
        let e = Harness("")
        e.engine.insertAttachments([.image(source: "../attachments/x.png", alt: "")])
        e.type("next")
        #expect(e.markdown == "![](../attachments/x.png)\n\nnext\n")
        // Pasting text on an image's line puts it on a new line.
        e.caret(0)
        e.engine.insert(plainText: "pasted", replacing: NSRange(location: 1, length: 0))
        #expect(e.markdown == "![](../attachments/x.png)\n\npasted\n\nnext\n")
        #expect(e.text == "\u{FFFC}\npasted\nnext\n")
    }

    @Test func noteLinkAutocomplete() {
        let controller = EditorController()
        let h = Harness("", controller: controller)
        h.type("See [[pla")
        #expect(controller.linkQuery == "pla")
        h.type("n")
        #expect(controller.linkQuery == "plan")
        controller.completeNoteLink(noteID: "N-1", title: "Project plan")
        #expect(controller.linkQuery == nil)
        h.type(" now")
        #expect(h.markdown == "See [Project plan](../notes/N-1.md) now\n")
        // The link opens the note.
        #expect(h.engine.link(at: 6) == .note("N-1"))
    }

    @Test func noteLinkQueryRules() {
        let controller = EditorController()
        let h = Harness("", controller: controller)
        h.type("`[[code")
        #expect(controller.linkQuery == "code")  // the backtick isn't closed: not code yet
        h.type("` and [[done]] ")
        #expect(controller.linkQuery == nil)
        h.type("[[x")
        #expect(controller.linkQuery == "x")
        controller.dismissLinkSuggestions()
        #expect(controller.linkQuery == nil)
        h.type("y")
        #expect(controller.linkQuery == nil)  // dismissed until a new [[
        controller.startNoteLink()
        #expect(controller.linkQuery == "")
    }

    @Test func suggestionKeys() {
        let controller = EditorController()
        var picked: LinkSuggestion?
        controller.pickSuggestion = { picked = $0 }
        let h = Harness("", controller: controller)
        h.type("[[a")
        controller.linkSuggestions = [LinkSuggestion(noteID: "1", title: "A"), LinkSuggestion(noteID: nil, title: "a")]
        #expect(controller.handleSuggestionKey(.down))
        #expect(controller.handleSuggestionKey(.accept))
        #expect(picked == LinkSuggestion(noteID: nil, title: "a"))
        #expect(controller.handleSuggestionKey(.escape))
        #expect(!controller.handleSuggestionKey(.down))
    }

    @Test func wikiLinksLookLikeLinks() {
        let h = Harness("See [[Project Plan]] now\n")
        let storage = h.view.textStorage!
        let url = storage.attribute(.link, at: 6, effectiveRange: nil) as? URL
        #expect(url?.scheme == "x-notebook-wiki")
        #expect(h.engine.link(at: 6) == .wiki("Project Plan"))
        #expect(h.engine.link(at: 2) == nil)
        #expect(h.markdown == "See [[Project Plan]] now\n")
    }

    @Test func webAddressesLookAndOpenLikeLinks() {
        let md = "`https://code.example`\n\n[text](https://other.example)\n\nSee https://example.com/plan now\n"
        let h = Harness(md)
        func link(_ text: String) -> EditorLink? { h.engine.link(at: (h.text as NSString).range(of: text).location + 2) }
        #expect(link("https://example.com") == .url(URL(string: "https://example.com/plan")!))
        #expect(link("text") == .url(URL(string: "https://other.example")!))
        #expect(link("https://code") == nil)
        #expect(link("See") == nil)
        // Only how it looks: the note stays as it was typed.
        #expect(h.markdown == md)
        // Typed, then broken again.
        h.caretAtEnd()
        h.type("\nwww.example.org")
        guard case .url(let typed)? = link("www.example") else {
            Issue.record("no link: \(String(describing: link("www.example"))) in \(h.text)")
            return
        }
        // The system decides between http and https.
        #expect(typed.host() == "www.example.org")
        let at = (h.text as NSString).range(of: "www.example.org").location
        h.caret(at + 2)
        h.type(" ")
        #expect(h.engine.link(at: at + 5) == nil)
    }

    @Test func makeTodoFromLine() {
        let controller = EditorController()
        var made: [(String, String, Bool)] = []
        controller.makeTodo = { made.append(($0, $1, $2)) }
        var saved: [String] = []
        let h = Harness("Call **Bob**\n- [x] Done thing\n\n# Head\n", controller: controller) { saved.append($0) }
        h.select(0, 20)
        controller.makeTodoFromLine()
        #expect(made.count == 2)
        #expect(made[0].1 == "Call Bob")
        #expect(made[0].2 == false)
        #expect(made[1].1 == "Done thing")
        #expect(made[1].2 == true)
        let a0 = made[0].0, a1 = made[1].0
        // The note was saved with the anchors before the todos were made.
        #expect(saved.last == "- [ ] Call **Bob** ^\(a0)\n- [x] Done thing ^\(a1)\n\n# Head\n")
        // Again: same anchors, so the app finds the same todos.
        made = []
        h.select(0, 20)
        controller.makeTodoFromLine()
        #expect(made.map(\.0) == [a0, a1])
    }

    @Test func storeChangesBackToAnEarlierSaveAreShown() {
        var saved: [String] = []
        let h = Harness("- [ ] Call ^t-1\n") { saved.append($0) }
        h.engine.toggleChecklistItem(atParagraphStart: 1)
        h.coordinator.session.flush()
        #expect(saved == ["- [x] Call ^t-1\n"])
        h.coordinator.session.update(markdown: "- [x] Call ^t-1\n")  // the echo: nothing to do
        // The linked todo was reopened: the store has the line unchecked again, like before the save.
        h.coordinator.session.update(markdown: "- [ ] Call ^t-1\n")
        #expect(h.markdown == "- [ ] Call ^t-1\n")
    }

    @Test func linkedLinesShowABadge() {
        let controller = EditorController()
        let h = Harness("- [ ] Call Bob ^t-1\n", controller: controller)
        controller.linkedAnchors = ["t-1"]
        h.view.layoutSubtreeIfNeeded()
        let layout = h.view.textLayoutManager!
        layout.ensureLayout(for: layout.documentRange)
        var badge: CGRect?
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { f in
            if let r = (f as? BlockLayoutFragment)?.badgeRect() { badge = r.offsetBy(dx: f.layoutFragmentFrame.minX, dy: f.layoutFragmentFrame.minY) }
            return badge == nil
        }
        let r = try! #require(badge)
        #expect(h.engine.linkedTodoBadge(at: CGPoint(x: r.midX, y: r.midY), layoutManager: layout) == "t-1")
        controller.linkedAnchors = []
        #expect(h.engine.linkedTodoBadge(at: CGPoint(x: r.midX, y: r.midY), layoutManager: layout) == nil)
    }
}
#endif
