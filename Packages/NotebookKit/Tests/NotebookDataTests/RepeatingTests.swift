import Foundation
import SwiftData
import Testing
@testable import NotebookCore
@testable import NotebookData
@testable import NotebookSync

@MainActor
@Suite("Repeating todos, areas, filters, settings")
struct RepeatingTests {
    func makeStore() throws -> IndexStore {
        IndexStore(container: try IndexStore.makeContainer(name: "rep-\(UUID().uuidString)", inMemory: true))
    }

    func daily(_ store: IndexStore) throws -> Todo {
        var t = Todo(title: "Water plants", start: PlanDate(.today()))
        t.setRepeat(Recurrence(.day))
        try store.save(t)
        return t
    }

    func live(_ store: IndexStore) throws -> [TodoItem] {
        try store.context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.deletedAt == nil }))
    }

    @Test func completingMakesTheNextOneOnce() throws {
        let store = try makeStore()
        let t = try daily(store)
        _ = try store.addSubtask(to: t.id, title: "Balcony")
        let sub = try #require(try store.subtaskIDs(of: t.id).first)
        try store.update(Todo.self, id: sub) { $0.setStatus(.done) }
        try store.update(Todo.self, id: t.id) { $0.setStatus(.done) }

        let next = try #require(try store.nextOccurrence(after: t.id))
        #expect(next.start?.day == LocalDate.today().adding(days: 1))
        #expect(next.repeats == Recurrence(.day))
        let nextSubs = try store.subtaskIDs(of: next.id)
        #expect(nextSubs.count == 1)
        #expect(try store.record(Todo.self, id: nextSubs[0])?.status == .todo)
        #expect(try store.record(Todo.self, id: sub)?.status == .done)
        #expect(try live(store).count == 4)
        #expect(try live(store).first { $0.recordID == next.id }?.repeats == true)

        // Done → cancelled is not another completion.
        try store.update(Todo.self, id: t.id) { $0.setStatus(.cancelled) }
        #expect(try live(store).count == 4)
    }

    @Test func reopeningTakesTheNextOneBack() throws {
        let store = try makeStore()
        let t = try daily(store)
        try store.update(Todo.self, id: t.id) { $0.setStatus(.done) }
        try store.update(Todo.self, id: t.id) { $0.setStatus(.todo) }
        #expect(try live(store).map(\.recordID) == [t.id])
        try store.update(Todo.self, id: t.id) { $0.setStatus(.done) }
        #expect(try live(store).count == 2)

        // Once the next one was edited, reopening leaves it alone.
        let next = try #require(try store.nextOccurrence(after: t.id))
        try store.update(Todo.self, id: next.id, now: .now + 5) { $0.title = "Water all plants" }
        try store.update(Todo.self, id: t.id) { $0.setStatus(.todo) }
        #expect(try live(store).count == 2)
    }

    @Test func checkingTheLinkedLineRepeatsToo() throws {
        let store = try makeStore()
        let note = Note(title: "N", body: "- [ ] Water ^t-1\n")
        try store.save(note)
        let t = try store.makeTodo(fromLine: "t-1", inNote: note.id, title: "Water", checked: false)
        try store.update(Todo.self, id: t.id) { $0.setRepeat(Recurrence(.week)) }
        try store.update(Note.self, id: note.id) { $0.body = "- [x] Water ^t-1\n" }
        let next = try #require(try store.nextOccurrence(after: t.id))
        #expect(next.source == TodoSource(note: note.id))
        // The line stays checked, and stays with the completed todo.
        #expect(try store.record(Note.self, id: note.id)?.body == "- [x] Water ^t-1\n")
        #expect(try store.linkedTodo(noteID: note.id, anchor: "t-1")?.recordID == t.id)
    }

    @Test func twoDevicesCompletingMakeOneNextTodo() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "rep-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = LocalFolder(root: root, coordinated: false)
        let a = try makeStore(), b = try makeStore()
        let ea = SyncEngine(folder: folder, store: a), eb = SyncEngine(folder: folder, store: b)
        let t = try daily(a)
        try a.save(SavedFilter(name: "F", filter: TodoFilter(tags: ["x"])))
        try a.updateSettings { $0.accent = "purple" }
        try await ea.sync()
        try await eb.sync()
        #expect(try b.settings()?.accent == "purple")
        #expect(try b.context.fetch(FetchDescriptor<FilterItem>()).first?.saved.filter.tags == ["x"])

        try a.update(Todo.self, id: t.id) { $0.setStatus(.done) }
        try b.update(Todo.self, id: t.id, now: .now + 60) { $0.setStatus(.done) }
        try await ea.sync()
        let report = try await eb.sync()
        try await ea.sync()
        for s in [a, b] {
            #expect(try live(s).count == 2)
            #expect(try s.history(of: RecordPath(.todo, Todo.nextOccurrenceID(after: t.id))).isEmpty)
        }
        #expect(!report.conflicts.contains(RecordPath(.todo, Todo.nextOccurrenceID(after: t.id))))

        // Rebuilding the index from the folder brings filters and settings back.
        try b.eraseIndex()
        try await eb.sync()
        #expect(try b.settings()?.accent == "purple")
        #expect(try b.context.fetchCount(FetchDescriptor<FilterItem>()) == 1)
    }

    /// `syncStates` leaves the merge base out; a touched but unchanged file must not lose it.
    @Test func touchedFileKeepsItsMergeBase() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "rep-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try makeStore()
        let engine = SyncEngine(folder: LocalFolder(root: root, coordinated: false), store: store)
        let note = Note(title: "T")
        try store.save(note)
        try await engine.sync()
        let file = root.appending(path: note.path.relativePath)
        try FileManager.default.setAttributes([.modificationDate: Date.now + 100], ofItemAtPath: file.path(percentEncoded: false))
        #expect(try await engine.sync().applied.isEmpty)
        #expect(try (store.record(note.path) as StoredRecord?)?.sync.snapshot?["title"] == "T")
    }

    @Test func filterOrderAndAreas() throws {
        let store = try makeStore()
        let area = Area(name: "Work")
        try store.save(area)
        let project = Project(title: "Launch", area: area.id)
        try store.save(project)
        try store.save(Todo(title: "b", priority: .low, project: project.id, order: "a"))
        try store.save(Todo(title: "a", priority: .high, deadline: PlanDate(.today()), project: project.id, order: "b"))
        try store.save(Todo(title: "c", status: .done, project: project.id))
        try store.save(Todo(title: "elsewhere"))
        let todos = try live(store), projects = try store.context.fetch(FetchDescriptor<ProjectItem>())
        func titles(_ sort: FilterSort, completed: Bool = false) -> [String] {
            SavedFilter(name: "", filter: TodoFilter(areas: [area.id], includesCompleted: completed), sort: sort)
                .apply(to: todos, projects: projects, today: .today()).map(\.title)
        }
        #expect(titles(.manual) == ["b", "a"])
        #expect(titles(.date) == ["a", "b"])
        #expect(titles(.priority) == ["a", "b"])
        #expect(titles(.title, completed: true) == ["a", "b", "c"])

        try store.trashArea(id: area.id)
        #expect(try store.record(Project.self, id: project.id)?.area == area.id)
        #expect(try store.record(Project.self, id: project.id)?.isDeleted == false)
    }
}
