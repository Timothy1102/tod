import Foundation
import Testing
@testable import NotebookCore

@Suite("Text with pictures")
struct PicturedTextTests {
    let a = PicturedText.Picture(source: "../attachments/Todos/Bank/a-12345678.png")
    let b = PicturedText.Picture(source: "../attachments/Todos/Bank/b-12345678.jpg", alt: "The [form]")

    @Test(arguments: ["", " ", "\n", "Ask", "Ask \n", "Ask\n\n\n", "\n\nAsk\n  - and\n\n  this ", "![web](https://example.com/a.png)", "a\n\n[f](../attachments/x.pdf)\n"])
    func theTextComesBackExactly(text: String) {
        #expect(PicturedText(markdown: text).text == text)
        #expect(PicturedText(markdown: text).pictures.isEmpty)
        #expect(PicturedText(text: text).markdown == text)
        for pictures in [[a], [a, b], [a, a]] {
            let content = PicturedText(text: text, pictures: pictures)
            #expect(PicturedText(markdown: content.markdown) == content)
        }
    }

    @Test func writtenLikeInANote() {
        #expect(PicturedText(text: "Ask", pictures: [a, b]).markdown
            == "Ask\n\n![](../attachments/Todos/Bank/a-12345678.png)\n![The \\[form\\]](../attachments/Todos/Bank/b-12345678.jpg)\n")
        #expect(PicturedText(pictures: [a]).markdown == "![](../attachments/Todos/Bank/a-12345678.png)\n")
        #expect(BlockDocument(markdown: PicturedText(pictures: [a]).markdown).blocks.map(\.kind) == [.image(source: a.source, alt: "")])
    }

    @Test func picturesWrittenByHandAreFound() {
        let content = PicturedText(markdown: "One\n\n![](../attachments/a.png)\n\nTwo\n![](../attachments/b.png)\n\n![](../attachments/c.png)")
        #expect(content.text == "One\n\nTwo")
        #expect(content.sources == ["../attachments/a.png", "../attachments/b.png", "../attachments/c.png"])
    }

    @Test func aTodoKeepsThemInItsFile() throws {
        var todo = Todo(title: "Call the bank", body: "Ask about the limit.\n")
        todo.notes.pictures.append(a)
        todo.addComment(PicturedText(pictures: [b]).markdown)
        todo.addComment(PicturedText(text: "See", pictures: [a, b]).markdown)
        let read = try Todo.decode(todo.encoded(), fallbackID: "")
        #expect(read == todo)
        #expect(read.notes == PicturedText(text: "Ask about the limit.\n", pictures: [a]))
        #expect(read.comments.map(\.content) == [PicturedText(pictures: [b]), PicturedText(text: "See", pictures: [a, b])])

        todo.notes.text = "New"
        #expect(todo.notes.pictures == [a])
        todo.notes.pictures = []
        #expect(todo.body == "New")
    }

    @Test func filesInCommentsAreReferenced() {
        var todo = Todo(title: "T", body: "![](../attachments/body.png)\n")
        todo.addComment("![](../attachments/comment.png)")
        #expect(AttachmentPath.referenced(in: todo.file) == ["body.png", "comment.png"])
    }

    @Test func appleRemindersGetsOnlyTheText() {
        let todo = Todo(title: "T", body: PicturedText(text: "Ask", pictures: [a]).markdown)
        #expect(todo.mirrored().notes == "Ask")
    }

    @Test func theTidyExportPointsAtItsOwnCopies() {
        var todo = Todo(title: "T", body: PicturedText(text: "Ask", pictures: [a]).markdown)
        todo.addComment(PicturedText(text: "See", pictures: [a]).markdown)
        let files = TidyExport.files(notes: [], todos: [todo], projects: [], folders: [], areas: [])
        let text = files.map { String(decoding: $0.data, as: UTF8.self) }.joined()
        #expect(text.contains("![](Attachments/Todos/Bank/a-12345678.png)"))
        #expect(!text.contains("../attachments"))
    }
}
