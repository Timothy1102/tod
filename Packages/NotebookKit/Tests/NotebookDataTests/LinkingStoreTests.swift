import Foundation
import SwiftData
import Testing
@testable import NotebookCore
@testable import NotebookData

@MainActor
@Suite("Links, linked todos, daily notes, templates")
struct LinkingStoreTests {
    func makeStore() throws -> IndexStore {
        IndexStore(container: try IndexStore.makeContainer(name: "link-\(UUID().uuidString)", inMemory: true))
    }

    @Test func backlinksByIDAndByTitle() throws {
        let store = try makeStore()
        let target = Note(title: "Project Plan")
        let byID = Note(title: "Weekly", body: "See [the plan](\(NoteLinks.destination(noteID: target.id))).\n")
        let byTitle = Note(title: "Imported", body: "From Obsidian: [[project plan]]\n")
        let unrelated = Note(title: "Other", body: "[[Something else]] and [web](https://x.y)\n")
        for n in [target, byID, byTitle, unrelated] { try store.save(n) }

        #expect(Set(try store.backlinks(to: target.id).map(\.recordID)) == [byID.id, byTitle.id])
        let all = try store.context.fetch(FetchDescriptor<NoteItem>())
        #expect(Set(NoteItem.backlinks(to: target.id, title: "Project Plan", in: all).map(\.recordID)) == [byID.id, byTitle.id])

        // Removing the link removes the backlink; trashed notes don't count.
        try store.update(Note.self, id: byID.id) { $0.body = "No link now.\n" }
        try store.trash(Note.self, id: byTitle.id)
        #expect(try store.backlinks(to: target.id).isEmpty)
        #expect(try store.note(titled: " PROJECT plan ")?.recordID == target.id)
    }

    @Test func todoFromALineFollowsTheLine() throws {
        let store = try makeStore()
        var note = Note(title: "Meeting", body: "- [ ] Send the **minutes** ^t-1\n- [ ] Book room\n")
        try store.save(note)
        let todo = try store.makeTodo(fromLine: "t-1", inNote: note.id, title: "Send the minutes", checked: false)
        #expect(todo.source == TodoSource(note: note.id, block: "t-1"))
        #expect(try store.linkedAnchors(inNote: note.id) == ["t-1"])
        // Asking again gives the same todo.
        #expect(try store.makeTodo(fromLine: "t-1", inNote: note.id, title: "x", checked: false).id == todo.id)

        // Checking the line completes the todo; editing its text renames it.
        try store.update(Note.self, id: note.id) { $0.body = "- [x] Send the minutes today ^t-1\n- [ ] Book room\n" }
        var t = try #require(try store.record(Todo.self, id: todo.id))
        #expect(t.status == .done)
        #expect(t.title == "Send the minutes today")

        // Reopening the todo unchecks the line; renaming it rewrites the line.
        try store.update(Todo.self, id: todo.id) { $0.setStatus(.todo); $0.title = "Send minutes" }
        note = try #require(try store.record(Note.self, id: note.id))
        #expect(note.body == "- [ ] Send minutes ^t-1\n- [ ] Book room\n")
        t = try #require(try store.record(Todo.self, id: todo.id))
        #expect(t.title == "Send minutes")
        #expect(t.status == .todo)
    }

    @Test func lineChangesThatDontNeedATodoUpdateWriteNothing() throws {
        let store = try makeStore()
        let note = Note(title: "N", body: "- [ ] Call Bob ^t-1\n")
        try store.save(note)
        let todo = try store.makeTodo(fromLine: "t-1", inNote: note.id, title: "Call Bob", checked: false)
        var changes = 0
        store.onLocalChange = { changes += 1 }
        // Formatting the line: same plain text, same state.
        try store.update(Note.self, id: note.id) { $0.body = "- [ ] Call **Bob** ^t-1\n" }
        #expect(changes == 1)
        // Removing the line leaves the todo alone.
        try store.update(Note.self, id: note.id) { $0.body = "Nothing\n" }
        #expect(try store.record(Todo.self, id: todo.id)?.title == "Call Bob")
        // Completing the todo now changes nothing in the note.
        try store.update(Todo.self, id: todo.id) { $0.setStatus(.done) }
        #expect(try store.record(Note.self, id: note.id)?.body == "Nothing\n")
    }

    @Test func checkedLineMakesACompletedTodo() throws {
        let store = try makeStore()
        let note = Note(title: "N", body: "- [x] Done already ^t-2\n")
        try store.save(note)
        let todo = try store.makeTodo(fromLine: "t-2", inNote: note.id, title: "Done already", checked: true)
        #expect(todo.status == .done)
        #expect(try store.record(Note.self, id: note.id)?.body == "- [x] Done already ^t-2\n")
    }

    @Test func dailyNoteIsMadeOnceFromTheDailyTemplate() throws {
        let store = try makeStore()
        let day = LocalDate(year: 2026, month: 12, day: 21)
        var template = Note(title: "Daily", body: "## Plan\n\n- [ ] \n")
        template.template = .daily
        try store.save(template)

        let first = try store.dailyNote(for: day)
        #expect(first.id == "daily-2026-12-21")
        #expect(first.body == "## Plan\n\n- [ ]\n")
        #expect(first.daily == day)
        try store.update(Note.self, id: first.id) { $0.body = "Written\n" }
        #expect(try store.dailyNote(for: day).body == "Written\n")
        #expect(try store.dailyNoteDays() == [day])

        // Deleted: opening it again starts a fresh one.
        try store.trash(Note.self, id: first.id)
        let fresh = try store.dailyNote(for: day)
        #expect(fresh.body == "## Plan\n\n- [ ]\n")
        #expect(!fresh.isDeleted)
    }

    @Test func templates() throws {
        let store = try makeStore()
        let ids = try store.addStarterTemplates()
        #expect(ids.count == 3)
        #expect(try store.templates().count == 3)
        #expect(try store.templates().filter { $0.template == .daily }.count == 1)
        // Adding them again doesn't make a second daily template.
        try store.addStarterTemplates()
        #expect(try store.templates().filter { $0.template == .daily }.count == 1)

        let meeting = try #require(try store.templates().first { $0.title.hasPrefix("Meeting") })
        let note = try #require(try store.createNote(fromTemplate: meeting.recordID, folder: "F"))
        #expect(!note.title.contains("{{"))
        #expect(note.folder == "F")
        #expect(note.template == nil)
        #expect(note.tags == ["meeting"])

        // One daily template at a time; making a note a template unpins it.
        let mine = Note(title: "Mine", pinned: true)
        try store.save(mine)
        try store.setTemplate(mine.id, .daily)
        #expect(try store.templates().filter { $0.template == .daily }.map(\.recordID) == [mine.id])
        #expect(try store.record(Note.self, id: mine.id)?.pinned == false)
        try store.setTemplate(mine.id, nil)
        #expect(try store.record(Note.self, id: mine.id)?.template == nil)
    }
}
