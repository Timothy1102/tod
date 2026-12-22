#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import NotebookCore
@testable import NotebookEditor

@MainActor
@Suite("Editor style")
struct StyleTests {
    @Test func theColumnIsCentredWhenTheViewIsWider() {
        let style = EditorStyle(maxLineWidth: 600)
        #expect(style.horizontalInset(width: 1000) == 200)
        #expect(style.horizontalInset(width: 610) == EditorStyle.margin)
        #expect(style.horizontalInset(width: 0) == EditorStyle.margin)
        #expect(EditorStyle(maxLineWidth: nil).horizontalInset(width: 2000) == EditorStyle.margin)
    }

    @Test(arguments: EditorStyle.Design.allCases)
    func everyDesignKeepsTheSize(_ design: EditorStyle.Design) {
        let font = EditorStyle(design: design).font(ofSize: 17)
        #expect(font.pointSize == 17)
        #expect((font.fontName == NSFont.systemFont(ofSize: 17).fontName) == (design == .system))
        #expect(font.isFixedPitch == (design == .mono))
    }

    /// Fonts and colours are only looks: the Markdown stays the same.
    @Test func styleNeverChangesTheMarkdown() {
        let markdown = "# Title\n\nSome **bold** and `code`\n\n- [x] done\n- [ ] open\n"
        for design in EditorStyle.Design.allCases {
            let coordinator = EditorCoordinator(controller: EditorController(), style: EditorStyle(design: design, size: 22, accent: .purple))
            let view = EditorTextView(usingTextLayoutManager: true)
            view.frame = NSRect(x: 0, y: 0, width: 500, height: 800)
            coordinator.attach(view)
            coordinator.session.update(markdown: markdown)
            #expect(coordinator.engine.markdown == Harness(markdown).markdown)
        }
    }

    @Test func checkOrUncheckTheLineAtTheCaret() {
        let h = Harness("- [ ] one\n- [ ] two\n\nplain\n")
        let before = h.markdown
        h.caret(1)
        h.engine.toggleChecked()
        #expect(h.markdown.contains("- [x] one\n- [ ] two"))
        h.engine.toggleChecked()
        #expect(h.markdown == before)
        h.caret(h.text.utf16.count - 1)
        h.engine.toggleChecked()
        #expect(h.markdown == before)
    }
}
#endif
