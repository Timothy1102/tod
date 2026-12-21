import Foundation
import SwiftData
import Testing
@testable import NotebookCore
@testable import NotebookData

@MainActor
@Suite("Store operations and smart lists")
struct OperationsTests {
    func makeStore() throws -> IndexStore {
        IndexStore(container: try IndexStore.makeContainer(name: "ops-\(UUID().uuidString)", inMemory: true))
    }

    func todos(_ store: IndexStore) throws -> [TodoItem] { try store.context.fetch(FetchDescriptor<TodoItem>()) }

    @Test func updateChangesOnlyTouchedFieldsAndSkipsNoOps() throws {
        let store = try makeStore()
        let note = Note(title: "A", body: "one", tags: ["x"])
        try store.save(note)
        var changes = 0
        store.onLocalChange = { changes += 1 }

        // Another "device" changes the tags after the editor loaded the note.
        try store.update(Note.self, id: note.id) { $0.tags = ["y"] }
        // The editor then saves only the body.
        try store.update(Note.self, id: note.id) { $0.body = "two" }
        // Writing the same value is not an edit.
        try store.update(Note.self, id: note.id) { $0.body = "two" }

        let saved = try #require(try store.record(Note.self, id: note.id))
        #expect(saved.tags == ["y"])
        #expect(saved.body == "two")
        #expect(changes == 2)
    }

    @Test func trashFolderTakesSubfoldersAndNotesAndRestoreBringsThemBack() throws {
        let store = try makeStore()
        let top = Folder(name: "Work"), sub = Folder(name: "Meetings", parent: top.id), other = Folder(name: "Home")
        for f in [top, sub, other] { try store.save(f) }
        let n1 = Note(title: "In top", folder: top.id), n2 = Note(title: "In sub", folder: sub.id), n3 = Note(title: "Elsewhere", folder: other.id)
        for n in [n1, n2, n3] { try store.save(n) }

        #expect(Set(try store.noteIDs(inFolderTree: top.id)) == [n1.id, n2.id])
        try store.trashFolder(id: top.id)
        #expect(try store.record(Note.self, id: n2.id)?.isDeleted == true)
        #expect(try store.record(Folder.self, id: sub.id)?.isDeleted == true)
        #expect(try store.record(Note.self, id: n3.id)?.isDeleted == false)

        try store.restoreNote(id: n2.id)
        #expect(try store.record(Note.self, id: n2.id)?.isDeleted == false)
        #expect(try store.record(Folder.self, id: sub.id)?.isDeleted == false)
        #expect(try store.record(Folder.self, id: top.id)?.isDeleted == false)
        #expect(try store.record(Note.self, id: n1.id)?.isDeleted == true)
    }

    @Test func folderCannotMoveIntoItsOwnSubtree() throws {
        let store = try makeStore()
        let a = Folder(name: "A"), b = Folder(name: "B", parent: a.id)
        try store.save(a); try store.save(b)
        try store.moveFolder(id: a.id, toParent: b.id)
        #expect(try store.record(Folder.self, id: a.id)?.parent == nil)
        try store.moveFolder(id: b.id, toParent: nil)
        #expect(try store.record(Folder.self, id: b.id)?.parent == nil)
    }

    @Test func trashProjectTakesItsTodos() throws {
        let store = try makeStore()
        let p = Project(title: "Launch")
        try store.save(p)
        let t = Todo(title: "Ship", project: p.id), loose = Todo(title: "Other")
        try store.save(t); try store.save(loose)
        try store.trashProject(id: p.id)
        #expect(try store.record(Todo.self, id: t.id)?.isDeleted == true)
        #expect(try store.record(Todo.self, id: loose.id)?.isDeleted == false)
        try store.restoreTodo(id: t.id)
        #expect(try store.record(Project.self, id: p.id)?.isDeleted == false)
    }

    @Test func tagsAreCountedRenamedAndRemovedEverywhere() throws {
        let store = try makeStore()
        try store.save(Note(title: "N", tags: ["Work", "home"]))
        try store.save(Todo(title: "T", tags: ["work"]))
        var deleted = Todo(title: "Gone", tags: ["work"]); deleted.deleted = .now
        try store.save(deleted)

        let usage = try store.tagUsage()
        #expect(usage.map(\.name) == ["home", "Work"])
        #expect(usage.first { $0.id == "work" }.map { ($0.notes, $0.todos) } ?? (0, 0) == (1, 1))

        // Renaming onto an existing tag merges instead of duplicating.
        try store.renameTag("WORK", to: "#home")
        #expect(try store.tagUsage().map(\.name) == ["home"])
        let note = try #require(try store.context.fetch(FetchDescriptor<NoteItem>()).first)
        #expect(note.tags == ["home"])

        try store.removeTag("home")
        #expect(try store.tagUsage().isEmpty)
    }

    @Test func smartListMembership() throws {
        let store = try makeStore()
        let today = LocalDate(year: 2026, month: 12, day: 21)
        let inbox = Todo(title: "inbox", order: "a")
        let dueToday = Todo(title: "due today", deadline: PlanDate("2026-12-21T17:00"), order: "b")
        let overdue = Todo(title: "overdue", deadline: PlanDate("2026-12-19"), order: "c")
        let later = Todo(title: "later", start: PlanDate("2026-12-28"), order: "d")
        let someday = Todo(title: "someday", someday: true, order: "e")
        let project = Todo(title: "in project", project: "P", order: "f")
        let done = Todo(title: "done", status: .done, order: "g")
        let sub = Todo(title: "sub", parent: inbox.id, order: "h")
        for t in [inbox, dueToday, overdue, later, someday, project, done, sub] { try store.save(t) }

        let all = try todos(store)
        func titles(_ l: SmartList) -> [String] { l.filter(all, today: today).map(\.title) }
        #expect(titles(.inbox) == ["inbox", "due today", "overdue"])
        #expect(titles(.today) == ["overdue", "due today"])
        #expect(titles(.upcoming) == ["later"])
        #expect(titles(.anytime) == ["inbox", "due today", "overdue", "in project"])
        #expect(titles(.someday) == ["someday"])
        #expect(titles(.logbook) == ["done"])
    }

    @Test func subtasksAreTrashedAndRestoredWithTheirTodo() throws {
        let store = try makeStore()
        let parent = Todo(title: "Trip", project: "p")
        try store.save(parent)
        let a = try #require(try store.addSubtask(to: parent.id, title: "Passport"))
        let b = try #require(try store.addSubtask(to: parent.id, title: "Tickets"))
        #expect(a.project == "p")
        #expect(try store.subtaskIDs(of: parent.id) == [a.id, b.id])
        #expect(try store.addSubtask(to: parent.id, title: "  ") == nil)

        try store.trashTodo(id: parent.id)
        #expect(try store.subtaskIDs(of: parent.id).isEmpty)
        // Restoring a subtask brings back its parent and the siblings trashed with it.
        try store.restoreTodo(id: b.id)
        #expect(try store.record(Todo.self, id: parent.id)?.isDeleted == false)
        #expect(try store.subtaskIDs(of: parent.id) == [a.id, b.id])

        // A subtask deleted on its own earlier stays deleted when the parent comes back.
        try store.trash(Todo.self, id: a.id, now: .now.addingTimeInterval(-60))
        try store.trashTodo(id: parent.id)
        try store.restoreTodo(id: parent.id)
        #expect(try store.subtaskIDs(of: parent.id) == [b.id])
    }

    @Test func moveTodosRewritesOneOrder() throws {
        let store = try makeStore()
        let keys = FractionalIndex.sequence(4)
        let todos = keys.enumerated().map { Todo(title: "\($0.offset)", order: $0.element) }
        for t in todos { try store.save(t) }
        var changes = 0
        store.onLocalChange = { changes += 1 }
        try store.moveTodos(todos.map(\.id), fromOffsets: [3], toOffset: 1)
        #expect(changes == 1)
        let order = try self.todos(store).sorted { $0.order < $1.order }.map(\.title)
        #expect(order == ["0", "3", "1", "2"])
    }

    @Test func justCompletedTodosLingerInTheirList() throws {
        let store = try makeStore()
        let today = LocalDate.today()
        let t = Todo(title: "x", status: .done, start: PlanDate(today))
        try store.save(t)
        let items = try todos(store)
        #expect(SmartList.today.filter(items, today: today).isEmpty)
        #expect(SmartList.today.filter(items, today: today, lingering: [t.id]).map(\.recordID) == [t.id])
        #expect(SmartList.logbook.filter(items, today: today, lingering: [t.id]).isEmpty)
        #expect(SmartList.logbook.filter(items, today: today).count == 1)
    }

    @Test func todosWithRemindersSkipsClosedAndDeleted() throws {
        let store = try makeStore()
        let open = Todo(title: "a", reminders: [.at(PlanDate(.today()))])
        let done = Todo(title: "b", status: .done, reminders: [.at(PlanDate(.today()))])
        let none = Todo(title: "c")
        for t in [open, done, none] { try store.save(t) }
        #expect(try store.todosWithReminders().map(\.id) == [open.id])
    }
}
