import Foundation
import SwiftData
import Testing
@testable import NotebookCore
@testable import NotebookData
@testable import NotebookSync

@MainActor
@Suite("SwiftData index")
struct IndexStoreTests {
    func makeStore() throws -> IndexStore {
        IndexStore(container: try IndexStore.makeContainer(name: "test-\(UUID().uuidString)", inMemory: true))
    }

    func tempFolder() throws -> LocalFolder {
        let root = FileManager.default.temporaryDirectory.appending(path: "notebook-data-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return LocalFolder(root: root)
    }

    @Test func saveProjectsAndMarksDirty() throws {
        let store = try makeStore()
        var changes = 0
        store.onLocalChange = { changes += 1 }
        let note = Note(title: "Hello", body: "# Hello\n\nSome **bold** text\n")
        try store.save(note)

        let items = try store.context.fetch(FetchDescriptor<NoteItem>())
        #expect(items.count == 1)
        #expect(items.first?.preview == "Some bold text")
        #expect(store.dirtyCount == 1)
        #expect(changes == 1)
        #expect(try store.record(Note.self, id: note.id)?.title == "Hello")
    }

    @Test func syncBetweenTwoIndexes() async throws {
        let folder = try tempFolder()
        let mac = try makeStore(), phone = try makeStore()
        let macEngine = SyncEngine(folder: folder, store: mac)
        let phoneEngine = SyncEngine(folder: folder, store: phone)

        let todo = Todo(title: "Call the bank", priority: .high, deadline: PlanDate("2026-12-24T17:00"), tags: ["finance"])
        try mac.save(todo)
        try await macEngine.sync()
        #expect(mac.dirtyCount == 0)

        try await phoneEngine.sync()
        let items = try phone.context.fetch(FetchDescriptor<TodoItem>())
        #expect(items.count == 1)
        #expect(items.first?.priority == .high)
        #expect(items.first?.deadline == "2026-12-24T17:00")
        #expect(items.first?.tags == ["finance"])

        // Complete on the phone, see it on the Mac.
        var t = try #require(try phone.record(Todo.self, id: todo.id))
        t.setStatus(.done)
        try phone.save(t)
        try await phoneEngine.sync()
        try await macEngine.sync()
        let macItem = try #require(try mac.context.fetch(FetchDescriptor<TodoItem>()).first)
        #expect(macItem.status == .done)
        #expect(macItem.isOpen == false)
    }

    @Test func trashPurgeAndRebuild() async throws {
        let folder = try tempFolder()
        let store = try makeStore()
        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        let later = clock.addingTimeInterval(31 * 24 * 3600)
        let note = Note(title: "Gone soon")
        let keep = Note(title: "Stays")
        try store.save(note, now: clock)
        try store.save(keep, now: clock)
        try store.trash(Note.self, id: note.id, now: clock)

        let engine = SyncEngine(folder: folder, store: store, now: { later })
        let r = try await engine.sync()
        // Written first (so other devices see the tombstone), then purged in the same pass since it is old enough.
        #expect(r.purged == [note.path])
        #expect(try store.context.fetch(FetchDescriptor<NoteItem>()).map(\.title) == ["Stays"])

        try store.eraseIndex()
        #expect(try store.context.fetchCount(FetchDescriptor<NoteItem>()) == 0)
        try await SyncEngine(folder: folder, store: store).sync()
        #expect(try store.context.fetch(FetchDescriptor<NoteItem>()).map(\.title) == ["Stays"])
    }

    @Test func conflictLoserLandsInVersionHistory() async throws {
        let folder = try tempFolder()
        let a = try makeStore(), b = try makeStore()
        let ea = SyncEngine(folder: folder, store: a), eb = SyncEngine(folder: folder, store: b)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let note = Note(title: "Plan", body: "v1\n", now: t0)
        try a.save(note, now: t0)
        try await ea.sync()
        try await eb.sync()

        var na = try #require(try a.record(Note.self, id: note.id)); na.body = "from A\n"
        try a.save(na, now: t0 + 10)
        var nb = try #require(try b.record(Note.self, id: note.id)); nb.body = "from B\n"
        try b.save(nb, now: t0 + 20)

        try await ea.sync()
        try await eb.sync()
        let history = try b.versions(of: note.path).filter { $0.reason == .conflict }
        #expect(history.count == 1)
        #expect(history.first?.content.body == "from A\n")
        #expect(try b.record(Note.self, id: note.id)?.body == "from B\n")
    }

    /// A list on screen still holds its items for a moment after their files disappeared.
    /// Everything a view reads from them must answer; SwiftData stops the app for a stored array.
    @Test func itemsOfRemovedRecordsCanStillBeRead() async throws {
        let folder = try tempFolder()
        let store = try makeStore()
        let engine = SyncEngine(folder: folder, store: store)
        let project = Project(title: "Move")
        var todo = Todo(title: "Pack"); todo.tags = ["home"]; todo.project = project.id
        var note = Note(title: "List", body: "See [[Pack]]\n"); note.tags = ["home"]
        var filter = SavedFilter(name: "Home"); filter.filter.tags = ["home"]
        try store.save(project); try store.save(todo); try store.save(note); try store.save(filter)
        try await engine.sync()

        let todoItem = try #require(try store.context.fetch(FetchDescriptor<TodoItem>()).first)
        let noteItem = try #require(try store.context.fetch(FetchDescriptor<NoteItem>()).first)
        let projectItem = try #require(try store.context.fetch(FetchDescriptor<ProjectItem>()).first)
        let filterItem = try #require(try store.context.fetch(FetchDescriptor<FilterItem>()).first)
        #expect(todoItem.tagNames == ["home"])
        #expect(noteItem.tagNames == ["home"])

        for path in [project.path, todo.path, note.path, filter.path] { try folder.remove(path) }
        #expect(try await engine.sync().removed.count == 4)
        #expect(try store.context.fetchCount(FetchDescriptor<TodoItem>()) == 0)

        #expect(todoItem.title == "Pack")
        #expect(todoItem.tagNames.isEmpty)
        #expect(noteItem.tagNames.isEmpty)
        #expect(noteItem.linkKeys.isEmpty)
        #expect(projectItem.tagNames.isEmpty)
        #expect(filterItem.saved.name == "Home")
        // What the lists, the board, the calendar and the search do with them.
        #expect(SearchQuery("#home").matches(todoItem) == false)
        #expect(SearchQuery("pack").matches(todoItem))
        for layout in TodoViewOptions.Layout.allCases {
            var options = TodoViewOptions(); options.layout = layout; options.tags = ["home"]
            _ = TodoArrangement([todoItem], scope: .project(project.id), options: options, projects: [projectItem], today: .today(), lingering: [])
        }
    }
}
