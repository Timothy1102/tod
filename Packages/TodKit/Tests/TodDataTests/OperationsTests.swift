import Foundation
import SwiftData
import Testing
@testable import TodCore
@testable import TodData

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

    @Test func closingAProjectClosesItsTodosAndReopeningBringsThemBack() throws {
        let store = try makeStore()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let project = Project(title: "Move")
        try store.save(project)
        var open = Todo(title: "Pack"), done = Todo(title: "Order boxes"), daily = Todo(title: "Water plants")
        let other = Todo(title: "Elsewhere")
        open.project = project.id
        done.project = project.id
        done.setStatus(.done, now: now.addingTimeInterval(-86400))
        daily.project = project.id
        daily.start = PlanDate(.today())
        daily.setRepeat(Recurrence(.day))
        for t in [open, done, daily, other] { try store.save(t) }

        try store.closeProject(id: project.id, as: .done, now: now)
        #expect(try store.record(Project.self, id: project.id)?.status == .done)
        #expect(try store.record(Project.self, id: project.id)?.completed == now)
        // Nothing of it is left open, and a repeating todo doesn't start again.
        #expect(try todos(store).filter { $0.projectID == project.id && $0.isOpen }.isEmpty)
        #expect(try todos(store).count == 4)
        #expect(try store.record(Todo.self, id: other.id)?.status == .todo)

        try store.reopenProject(id: project.id)
        #expect(try store.record(Project.self, id: project.id)?.status == .todo)
        #expect(try store.record(Project.self, id: project.id)?.completed == nil)
        #expect(try store.record(Todo.self, id: open.id)?.status == .todo)
        #expect(try store.record(Todo.self, id: daily.id)?.status == .todo)
        // Completed before the project was.
        #expect(try store.record(Todo.self, id: done.id)?.status == .done)
    }

    @Test func aDuplicateIsOpenAndComesRightAfter() throws {
        let store = try makeStore()
        var a = Todo(title: "A", order: "V")
        a.tags = ["x"]
        a.body = "Notes\n"
        a.priority = .high
        a.addComment("Said something")
        a.setStatus(.inProgress)
        let b = Todo(title: "B", order: "k"), same = Todo(title: "Same key", order: "V")
        for t in [a, b, same] { try store.save(t) }
        let sub = try #require(try store.addSubtask(to: a.id, title: "Step"))
        try store.update(Todo.self, id: sub.id) { $0.setStatus(.done) }

        let copy = try #require(try store.duplicateTodo(id: a.id))
        #expect(copy.title == "A" && copy.tags == ["x"] && copy.body == "Notes\n" && copy.priority == .high)
        #expect(copy.status == .todo && copy.comments.isEmpty)
        #expect(copy.order > "V" && copy.order < "k")
        let subs = try store.subtaskIDs(of: copy.id).compactMap { try store.record(Todo.self, id: $0) }
        #expect(subs.map(\.title) == ["Step"] && subs[0].status == .todo)
        #expect(try store.subtaskIDs(of: a.id) == [sub.id])
    }

    @Test func theLogbookIsGroupedByDayThenMonth() throws {
        let store = try makeStore()
        let today = LocalDate.today()
        func add(_ title: String, daysAgo: Int) throws {
            var t = Todo(title: title)
            t.setStatus(.done, now: today.adding(days: -daysAgo).startOfDay().addingTimeInterval(3600))
            try store.save(t)
        }
        for (title, days) in [("a", 0), ("b", 0), ("c", 1), ("d", 70), ("e", 200)] { try add(title, daysAgo: days) }
        let log = TodoArrangement(try todos(store), scope: .smart(.logbook), options: TodoViewOptions(), today: today)
        let groups = log.groupsByCompletion(today: today)
        #expect(groups.map(\.key) == [.day(today), .day(today.adding(days: -1)), .month(CalendarMonth(today.adding(days: -70))),
                                      .month(CalendarMonth(today.adding(days: -200)))])
        #expect(groups.map { $0.todos.count } == [2, 1, 1, 1])
    }

    @Test func theDatabaseMovesInOneStep() throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appending(path: "move-\(UUID().uuidString)", directoryHint: .isDirectory)
        let new = base.appending(path: "com.example/Database", directoryHint: .isDirectory)
        try files.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: base) }
        // Nothing there yet: nothing happens.
        try IndexStore.moveDatabase(name: "Index", from: base, to: new)
        #expect(!files.fileExists(atPath: new.path))

        let note = Note(title: "Kept")
        do {
            let store = IndexStore(container: try IndexStore.makeContainer(name: "Index", folder: base))
            try store.save(note)
        }
        try Data("other app".utf8).write(to: base.appending(path: "Other.store"))
        try IndexStore.moveDatabase(name: "Index", from: base, to: new)
        #expect(try files.contentsOfDirectory(atPath: base.path).sorted() == ["Other.store", "com.example"])
        #expect(try files.contentsOfDirectory(atPath: base.appending(path: "com.example").path) == ["Database"])
        let moved = IndexStore(container: try IndexStore.makeContainer(name: "Index", folder: new))
        #expect(try moved.record(Note.self, id: note.id)?.title == "Kept")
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

    /// Sorting reads each key once. The order is the one that comparing the todos themselves gives.
    @Test func smartListOrder() throws {
        let store = try makeStore()
        let today = LocalDate(year: 2026, month: 12, day: 23)
        var random = SystemRandomNumberGenerator()
        for i in 0..<80 {
            let days = { Int.random(in: -3...6, using: &random) }
            var todo = Todo(title: "\(i)", start: i % 3 == 0 ? PlanDate(today.adding(days: days())) : nil,
                            deadline: i % 2 == 0 ? PlanDate(today.adding(days: days())) : nil,
                            order: ["a0", "a1", "aV", "ak", "b0"].randomElement(using: &random)!)
            if i % 4 == 0 { todo.setStatus(.done, now: Date(timeIntervalSince1970: 1_800_000_000 + Double(days() * 100))) }
            try store.save(todo)
        }
        let todos = try store.context.fetch(FetchDescriptor<TodoItem>())
        let manual = { (a: TodoItem, b: TodoItem) in a.order != b.order ? a.order < b.order : a.recordID < b.recordID }
        func check(_ list: SmartList, _ comesFirst: (TodoItem, TodoItem) -> Bool) {
            let shown = list.filter(todos, today: today)
            #expect(shown.count > 1)
            #expect(shown.map(\.recordID) == todos.filter { list.includes($0, today: today) }.sorted(by: comesFirst).map(\.recordID))
        }
        check(.inbox, manual)
        check(.today) { a, b in
            let x = a.isOverdue(today: today), y = b.isOverdue(today: today)
            return x != y ? x : manual(a, b)
        }
        check(.upcoming) { a, b in
            let x = a.nextDate(after: today), y = b.nextDate(after: today)
            return x != y ? x < y : manual(a, b)
        }
        check(.logbook) { ($0.completedAt ?? $0.updated) > ($1.completedAt ?? $1.updated) }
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
        // Unless it is the one that is restored.
        try store.trashTodo(id: parent.id)
        try store.restoreTodo(id: a.id)
        #expect(try store.subtaskIDs(of: parent.id) == [a.id, b.id])
    }

    @Test func restoresSeveralRecordsAndDeletesThemAgain() throws {
        let store = try makeStore()
        let folder = Folder(name: "Work"), project = Project(title: "Move"), area = Area(name: "Home")
        try store.save(folder); try store.save(project); try store.save(area)
        let note = Note(title: "Plan", folder: folder.id), other = Note(title: "Stays deleted")
        try store.save(note); try store.save(other)
        let todo = Todo(title: "Boxes", project: project.id)
        try store.save(todo)
        let sub = try #require(try store.addSubtask(to: todo.id, title: "Tape"))

        let deleted = Timestamp.truncated(Date.now.addingTimeInterval(-86_400))
        try store.trash(Note.self, id: other.id, now: deleted)
        try store.trash(Area.self, id: area.id, now: deleted)
        try store.trashFolder(id: folder.id, now: deleted)
        try store.trashProject(id: project.id, now: deleted)
        let gone = Set(try store.trashedPaths())

        // The folder, the project and the subtask come along; choosing one of them as well changes nothing.
        let back = try store.restore([note.path, todo.path, sub.path, area.path])
        #expect(Set(back.keys) == gone.subtracting([other.path]))
        #expect(back.values.allSatisfy { $0 == deleted })
        #expect(try store.trashedPaths() == [other.path])

        try store.trashAgain(back)
        #expect(Set(try store.trashedPaths()) == gone)
        // Still removed 30 days after they were first deleted.
        #expect(try store.record(Note.self, id: note.id)?.deleted == deleted)
        #expect(try store.record(Todo.self, id: todo.id)?.deleted == deleted)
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
