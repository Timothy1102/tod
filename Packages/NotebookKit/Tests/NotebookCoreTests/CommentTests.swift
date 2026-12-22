import Foundation
import Testing
@testable import NotebookCore

@Suite("Todo comments")
struct CommentTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func todo() -> Todo { Todo(id: "T", title: "Call the bank", now: t0) }

    func merge(_ base: Todo, _ a: Todo, _ b: Todo) -> RecordMerge.Result {
        let r = RecordMerge.merge(base: base.file, local: a.file, remote: b.file, kind: .todo)
        let other = RecordMerge.merge(base: base.file, local: b.file, remote: a.file, kind: .todo)
        #expect(r.merged == other.merged, "merge must not depend on which device runs it")
        return r
    }

    func comments(_ r: RecordMerge.Result) -> [String] { Todo(file: r.merged, fallbackID: "").comments.map(\.text) }

    @Test(arguments: [
        "They call back on Tuesday.", "Two lines\n\n  - and: a #list\nwith \"quotes\" \\ done", "Gọi lại ngân hàng 👍🏽", "---", "null", "42",
        "separators\u{2028}and\u{2029}next\u{85}line \u{FEFF}bom \u{7}bell",
    ])
    func surviveTheFile(text: String) throws {
        var t = todo()
        t.addComment(text, now: t0 + 1)
        t.addComment("Second", now: t0 + 2)
        t.editComment(t.comments[1].id, text: "Second, edited", now: t0 + 3)
        let read = try Todo.decode(t.encoded(), fallbackID: "")
        #expect(read == t)
        #expect(read.comments.map(\.text) == [text, "Second, edited"])
        #expect(read.comments[1].edited == t0 + 3)
        #expect(read.encoded() == t.encoded())
    }

    @Test func filesWithoutCommentsDoNotMentionThem() {
        #expect(!String(decoding: todo().encoded(), as: UTF8.self).contains("comments"))
    }

    @Test func blankTextIsIgnored() {
        var t = todo()
        t.addComment(" \n ")
        #expect(t.comments.isEmpty)
        t.addComment(" Kept \n", now: t0)
        t.editComment(t.comments[0].id, text: "  ")
        #expect(t.comments.map(\.text) == ["Kept"])
        #expect(t.comments[0].edited == nil)
    }

    @Test func handWrittenAndUnknownPartsAreKept() throws {
        let text = "---\nid: T\ntitle: X\ncomments:\n  - Just text\n  - { id: C, created: 2026-12-21T15:02:00Z, text: Hi, mood: good }\n---\n"
        let t = try Todo.decode(Data(text.utf8), fallbackID: "")
        #expect(t.comments.map(\.text) == ["Just text", "Hi"])
        #expect(t.comments == (try Todo.decode(Data(text.utf8), fallbackID: "")).comments, "IDs are stable")
        #expect(String(decoding: t.encoded(), as: UTF8.self).contains("mood: good"))
    }

    @Test func commentsAddedOnBothSidesAreAllKept() {
        var base = todo(); base.addComment("First", now: t0)
        var a = base; a.addComment("Mac", now: t0 + 10); a.touch(t0 + 10)
        var b = base; b.addComment("Phone", now: t0 + 5); b.touch(t0 + 20)
        let r = merge(base, a, b)
        #expect(comments(r) == ["First", "Phone", "Mac"])
        #expect(!r.hadConflict)
    }

    @Test func deletedOnOneSideAddedOnTheOther() {
        var base = todo(); base.addComment("Old", now: t0)
        var a = base; a.removeComment(base.comments[0].id); a.touch(t0 + 10)
        var b = base; b.addComment("New", now: t0 + 5); b.touch(t0 + 20)
        #expect(comments(merge(base, a, b)) == ["New"])
    }

    @Test func editBeatsDelete() {
        var base = todo(); base.addComment("Old", now: t0)
        let id = base.comments[0].id
        var a = base; a.editComment(id, text: "Changed", now: t0 + 5); a.touch(t0 + 5)
        var b = base; b.removeComment(id); b.touch(t0 + 20)
        let r = merge(base, a, b)
        #expect(comments(r) == ["Changed"])
        #expect(!r.hadConflict)
    }

    @Test func sameCommentEditedOnBothKeepsTheLoser() {
        var base = todo(); base.addComment("Old", now: t0)
        let id = base.comments[0].id
        var a = base; a.editComment(id, text: "A", now: t0 + 5); a.touch(t0 + 5)
        var b = base; b.editComment(id, text: "B", now: t0 + 6); b.touch(t0 + 6)
        let r = merge(base, a, b)
        #expect(comments(r) == ["B"])
        #expect(r.conflictedKeys == ["comments"])
        #expect(r.loser == a.file)
    }

    @Test func nextOccurrenceStartsWithoutComments() throws {
        var t = todo()
        t.start = PlanDate("2026-12-21")
        t.setRepeat(Recurrence(.day))
        t.addComment("Only about today")
        #expect(try #require(t.nextOccurrence()).comments.isEmpty)
        #expect(Todo.nextSubtasks([t], parent: "P")[0].comments.isEmpty)
    }

    @Test func tidyExportQuotesThem() {
        var t = todo()
        t.body = "Notes"
        t.addComment("Line one\nLine two", now: t0)
        let day = LocalDate(t0).description
        #expect(TidyExport.todoLines(t, children: [:], indent: 0)
            == "- [ ] Call the bank\n  Notes\n\n  > \(day): Line one\n  > Line two\n\n")
    }
}
