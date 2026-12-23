import Foundation
import SwiftData
import Testing
@testable import TodCore
@testable import TodData
@testable import TodSync

/// The budgets of PLAN.md 4.4 that don't need a screen, over 5,000 notes and 2,000 todos.
///
/// Tests run unoptimised and on whatever machine is at hand, so the limits here are loose: they catch
/// something becoming ten times slower, not ten percent. Timings are printed ("perf: …").
@MainActor
@Suite("Performance", .serialized)
struct PerformanceTests {
    static let noteCount = 5_000, todoCount = 2_000

    @discardableResult
    func measure<T>(_ name: String, limit: Duration, _ work: () throws -> T) rethrows -> T {
        let clock = ContinuousClock()
        let start = clock.now
        let result = try work()
        let time = clock.now - start
        print("perf: \(name): \(time.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1))))")
        #expect(time < limit, "\(name) took \(time)")
        return result
    }

    @discardableResult
    func measure<T>(_ name: String, limit: Duration, _ work: () async throws -> T) async rethrows -> T {
        let clock = ContinuousClock()
        let start = clock.now
        let result = try await work()
        let time = clock.now - start
        print("perf: \(name): \(time.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1))))")
        #expect(time < limit, "\(name) took \(time)")
        return result
    }

    /// A sync folder with the files, as another device would have left it.
    func makeFolder() throws -> LocalFolder {
        let root = FileManager.default.temporaryDirectory.appending(path: "perf-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = LocalFolder(root: root, coordinated: false)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try folder.ensureDirectories()
        try folder.writeRootFile(TodManifest.fileName, data: JSONEncoder().encode(TodManifest()))
        let words = ["meeting", "launch", "plan", "budget", "review", "garden", "invoice", "holiday", "recipe", "book"]
        for i in 0..<Self.noteCount {
            let line = (0..<12).map { words[(i * 7 + $0 * 3) % words.count] }.joined(separator: " ")
            let note = Note(title: "Note \(i) \(words[i % words.count])", body: "# Heading\n\n\(line)\n\n- [ ] item \(i)\n- **bold** text\n",
                            tags: [words[i % 5]])
            try folder.write(note.path, data: note.encoded())
        }
        for i in 0..<Self.todoCount {
            let todo = Todo(title: "Todo \(i)", start: i % 3 == 0 ? PlanDate(.today()) : nil, tags: [words[i % 5]],
                            order: FractionalIndex.first)
            try folder.write(todo.path, data: todo.encoded())
        }
        return folder
    }

    @Test(.timeLimit(.minutes(2))) func fiveThousandNotes() async throws {
        let folder = try makeFolder()
        let storeURL = folder.root.deletingLastPathComponent().appending(path: "perf-\(UUID().uuidString).store")
        defer {
            try? FileManager.default.removeItem(at: folder.root)
            for suffix in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(at: URL(filePath: storeURL.path() + suffix)) }
        }
        func open() throws -> IndexStore {
            IndexStore(container: try ModelContainer(for: IndexStore.schema, configurations: ModelConfiguration(schema: IndexStore.schema, url: storeURL)))
        }
        var store = try open()
        try await measure("first sync, \(Self.noteCount + Self.todoCount) files", limit: .seconds(90)) {
            try await SyncEngine(folder: folder, store: store).sync()
        }

        // A launch: open the index and read what the Today list and sidebar show.
        store = try measure("open index + first lists", limit: .seconds(2)) {
            let s = try open()
            _ = SmartList.today.filter(try s.context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.deletedAt == nil })), today: .today())
            _ = try s.context.fetchCount(FetchDescriptor<NoteItem>())
            return s
        }
        let engine = SyncEngine(folder: folder, store: store)
        try await measure("sync pass, nothing changed", limit: .seconds(8)) { try await engine.sync() }
        // The part of a pass that runs on the main actor.
        _ = try measure("main-actor part of a pass", limit: .seconds(4)) { try store.syncStates() }

        try measure("search, common words", limit: .milliseconds(1500)) { _ = try store.search("launch budget") }
        try measure("search, one letter", limit: .milliseconds(1500)) { _ = try store.search("e") }
        try measure("search, tag", limit: .milliseconds(1500)) { _ = try store.search("#meeting") }
        let anyNote = try #require(try store.context.fetch(FetchDescriptor<NoteItem>()).first)
        try measure("backlinks of a note", limit: .milliseconds(1500)) { _ = try store.backlinks(to: anyNote.recordID) }
        let todo = try #require(try store.context.fetch(FetchDescriptor<TodoItem>()).first)
        try measure("complete a todo", limit: .milliseconds(500)) {
            try store.update(Todo.self, id: todo.recordID) { $0.setStatus(.done) }
        }
        let todos = try store.context.fetch(FetchDescriptor<TodoItem>())
        for (name, scope) in [("everything", TodoScope.all), ("Today", .smart(.today)), ("Anytime", .smart(.anytime))] {
            measure("arrange the list of \(name)", limit: .milliseconds(500)) {
                _ = TodoArrangement(todos, scope: scope, options: TodoViewOptions(), today: .today())
            }
        }
        _ = try measure("order for a new todo", limit: .milliseconds(1500)) { try store.orderAfterLast(TodoItem.self, key: \.order) }
        _ = try measure("tag usage", limit: .seconds(3)) { try store.tagUsage() }
    }

    /// What saving a 20,000-word note costs after a pause in typing, besides turning the text into Markdown.
    @Test func savingALongNote() throws {
        let container = try ModelContainer(for: IndexStore.schema, configurations: ModelConfiguration(schema: IndexStore.schema, isStoredInMemoryOnly: true))
        let store = IndexStore(container: container)
        let line = "The quick brown fox jumps over the **lazy** dog and keeps running through the long green field today.\n\n"
        let note = Note(title: "Long", body: String(repeating: line, count: 1_100))
        try store.save(note)
        try measure("save a 20,000-word note", limit: .seconds(2)) { try store.update(Note.self, id: note.id) { $0.body += "more\n" } }
        measure("  plain text", limit: .seconds(1)) { _ = PlainText.from(markdown: note.body) }
        measure("  preview", limit: .seconds(1)) { _ = PlainText.preview(markdown: note.body, title: note.title) }
        measure("  links", limit: .seconds(1)) { _ = NoteLinks.references(inMarkdown: note.body) }
        measure("  encode", limit: .seconds(1)) { _ = note.encoded() }
    }
}
