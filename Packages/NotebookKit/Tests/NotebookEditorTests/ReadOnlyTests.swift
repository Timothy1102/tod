#if os(macOS)
import AppKit
import NotebookCore
import Testing
@testable import NotebookEditor

@MainActor
@Suite("A note shown to read only")
struct ReadOnlyTests {
    static let note = "# Plan\n\n- [ ] Buy milk\n- [x] Call Anna\n\nSome text\n"

    @Test func nothingChangesTheText() {
        let controller = EditorController()
        var saved: [String] = [], todos = 0, attachments = 0
        controller.makeTodo = { _, _, _ in todos += 1 }
        controller.storeAttachment = { _ in attachments += 1; return nil }
        let h = Harness(Self.note, controller: controller) { saved.append($0) }
        #expect(controller.isEditable, "notes open ready to edit")
        controller.isEditable = false
        #expect(!h.view.isEditable)
        #expect(h.view.isSelectable)

        let before = h.markdown
        h.caretAtEnd()
        h.type("typed\n")
        h.backspace(3)
        h.select(0, 4)
        controller.toggle(.bold)
        controller.setBlock(.quote)
        controller.indent()
        controller.insertDivider()
        controller.toggleChecked()
        controller.startNoteLink()
        controller.makeTodoFromLine()
        controller.insertAttachments([.data(Data([1]), fileExtension: "png", name: nil)])
        h.engine.insert(markdown: "pasted\n\ntext", replacing: h.view.selectedRange())
        h.engine.setLink("https://example.com", range: h.view.selectedRange())
        h.engine.toggleChecklistItem(atParagraphStart: h.engine.paragraph(at: 8).start)
        h.view.cut(nil)
        h.view.paste(nil)
        controller.flush()
        #expect(h.markdown == before)
        #expect(saved.isEmpty)
        #expect(todos == 0)
        #expect(attachments == 0)
    }

    @Test func typingIsSavedWhenReadingStartsAndGoesOnAfterwards() {
        let controller = EditorController()
        var saved: [String] = []
        let h = Harness("One\n", controller: controller) { saved.append($0) }
        h.caretAtEnd()
        h.type(" two")
        controller.isEditable = false
        #expect(saved == ["One two\n"])
        controller.isEditable = true
        h.caretAtEnd()
        h.type(" three")
        controller.flush()
        #expect(saved.last == "One two three\n")
    }

    @Test func changesFromElsewhereStillArrive() {
        let controller = EditorController()
        let h = Harness("- [ ] Milk\n", controller: controller)
        controller.isEditable = false
        h.coordinator.session.update(markdown: "- [x] Milk\n")
        #expect(h.markdown == "- [x] Milk\n")
    }

    @Test func aRebuiltTextViewStaysReadOnly() {
        // A new note font makes a new text view for the same controller.
        let controller = EditorController()
        _ = Harness("One\n", controller: controller)
        controller.isEditable = false
        let h = Harness("One\n", controller: controller)
        #expect(!h.view.isEditable)
        h.type("x")
        #expect(h.markdown == "One\n")
    }
}
#endif
