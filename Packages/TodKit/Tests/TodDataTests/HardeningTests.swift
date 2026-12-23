import Foundation
import SwiftData
import Testing
@testable import TodCore
@testable import TodData
@testable import TodSync

/// Phase 6: search, archive, version history, conflict badges, emptying the trash.
@MainActor
@Suite("Search, history and trash")
struct HardeningTests {
    func makeStore() throws -> IndexStore {
        IndexStore(container: try IndexStore.makeContainer(name: "test-\(UUID().uuidString)", inMemory: true))
    }

    func tempFolder() throws -> (URL, LocalFolder) {
        let root = FileManager.default.temporaryDirectory.appending(path: "tod-hardening-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (root, LocalFolder(root: root))
    }

    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Search

    @Test func searchFindsNotesTodosAndProjects() throws {
        let store = try makeStore()
        try store.save(Note(title: "Bank meeting", body: "Ask about the **transfer** limit\n", tags: ["finance"]), now: t0)
        try store.save(Note(title: "Groceries", body: "Milk, bread, bank statement\n"), now: t0 + 10)
        try store.save(Note(title: "Old bank notes", archived: true), now: t0 + 5)
        try store.save(Todo(title: "Call the bank", tags: ["finance"]), now: t0)
        try store.save(Todo(title: "Done bank thing", status: .done), now: t0 + 50)
        try store.save(Todo(title: "Unrelated", body: "bank in the notes"), now: t0 + 1)
        try store.save(Project(title: "Banking", body: "accounts\n"), now: t0)
        var trashed = Note(title: "Trashed bank")
        trashed.deleted = t0
        try store.save(trashed, now: t0)

        let all = try store.search("bank")
        // Title matches first, then newest; archived notes are found; trashed ones are not.
        #expect(all.notes.map(\.title) == ["Old bank notes", "Bank meeting", "Groceries"])
        // Open before completed.
        #expect(all.todos.map(\.title) == ["Call the bank", "Unrelated", "Done bank thing"])
        #expect(all.projects.map(\.title) == ["Banking"])

        // Text inside the formatted body is found; formatting is not.
        #expect(try store.search("transfer limit").notes.map(\.title) == ["Bank meeting"])
        #expect(try store.search("**transfer").notes.isEmpty)

        // Tag filters, alone or with words.
        let tagged = try store.search("#finance")
        #expect(tagged.notes.map(\.title) == ["Bank meeting"])
        #expect(tagged.todos.map(\.title) == ["Call the bank"])
        #expect(try store.search("#finance call").notes.isEmpty)
        #expect(try store.search("").isEmpty)
    }

    @Test func tagSearchMatchesWholeTagsOnly() throws {
        let store = try makeStore()
        try store.save(Note(title: "A", tags: ["Work", "home/garden"]))
        try store.save(Note(title: "B", tags: ["workshop"]))
        #expect(try store.search("#work").notes.map(\.title) == ["A"])
        #expect(try store.search("#WORK #home/garden").notes.map(\.title) == ["A"])
        #expect(try store.search("#home").notes.isEmpty)
        try store.renameTag("work", to: "Büro")
        #expect(try store.search("#büro").notes.map(\.title) == ["A"])
        #expect(try store.search("#work").notes.isEmpty)
    }

    @Test func libraryStatsCountWhatTheSidebarShows() async throws {
        let store = try makeStore()
        try store.save(Note(title: "A", folder: "F1", tags: ["Work"]), now: t0)
        try store.save(Note(title: "B", folder: "F1"), now: t0 + 1)
        try store.save(Note(title: "C"), now: t0 + 2)
        var archived = Note(title: "Old", folder: "F1", tags: ["work"])
        archived.archived = true
        try store.save(archived, now: t0 + 3)
        let gone = Note(title: "Gone", folder: "F1", tags: ["lost"])
        try store.save(gone, now: t0 + 4)
        try store.trash(Note.self, id: gone.id)
        try store.save(Todo(title: "T", tags: ["work", "home"], order: "a"), now: t0)

        let container = store.container
        let (stats, titles, latest) = try await Task.detached {
            (try LibraryStats.read(from: container), try TitleEntry.notes(from: container), try TitleEntry.notes(from: container, limit: 2))
        }.value
        #expect(stats.notes == 3)
        #expect(stats.archived == 1)
        #expect(stats.templates == 0)
        #expect(stats.deleted == 1)
        #expect(stats.perFolder == ["F1": 2])
        #expect(stats.tags == (try store.tagUsage()))
        #expect(stats.tags.map(\.id) == ["home", "work"])
        #expect(titles.map(\.title) == ["Old", "C", "B", "A"])
        #expect(titles[0].isArchived)
        #expect(latest.map(\.title) == ["Old", "C"])
        #expect(try TitleEntry.openTodos(from: container).map(\.title) == ["T"])
    }

    @Test func searchAcrossFiveThousandNotesIsFast() throws {
        let store = try makeStore()
        let words = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel"]
        for i in 0..<5000 {
            let body = (0..<40).map { words[($0 * 7 + i) % words.count] }.joined(separator: " ")
            let note = Note(title: "Note \(i)", body: body + (i % 500 == 0 ? " needle" : "") + "\n")
            // Insert directly: saving one by one would dominate the test's run time.
            let entry = RecordEntry(path: note.path, content: note.encoded())
            store.context.insert(entry)
            store.context.insert(NoteItem(note))
        }
        try store.context.save()

        let clock = ContinuousClock()
        var result = SearchMatches(query: SearchQuery(""), notes: [], todos: [], projects: [])
        let elapsed = clock.measure { result = (try? store.search("needle")) ?? result }
        #expect(result.notes.count == 10)
        print("search over 5,000 notes: \(elapsed)")
        // The budget is 100 ms on a device (PLAN.md 4.4); allow slack for test machines.
        #expect(elapsed < .milliseconds(500))

        // A word in every note: only the newest are read, and an old title match still comes first.
        let old = Note(title: "Alpha", body: "old\n", now: Date(timeIntervalSince1970: 0))
        store.context.insert(NoteItem(old))
        try store.context.save()
        let common = try store.search("alpha")
        #expect(common.hasMoreNotes)
        #expect(common.notes.count == SearchQuery.noteLimit + 1)
        #expect(common.notes.first?.recordID == old.id)
        #expect(!result.hasMoreNotes)
        #expect(try store.search("needle alpha bravo golf hotel").notes.count == 10)
        #expect(try store.search("needle zulu").notes.isEmpty)
    }

    // MARK: Version history

    @Test func notesGetThrottledSnapshotsBeforeEdits() throws {
        let store = try makeStore()
        var note = Note(title: "Plan", body: "first\n", now: t0)
        try store.save(note, now: t0)
        #expect(try store.history(of: note.path).isEmpty)

        note.body = "second\n"
        try store.save(note, now: t0 + 60)
        note.body = "third\n"
        try store.save(note, now: t0 + 120)      // within 10 minutes: no new snapshot
        note.pinned = true
        try store.save(note, now: t0 + 2000)     // not a title/text change: no snapshot
        note.body = "fourth\n"
        try store.save(note, now: t0 + 2100)

        let history = try store.history(of: note.path)
        #expect(history.map(\.content.body) == ["third\n", "first\n"])
        #expect(history.allSatisfy { $0.reason == .snapshot })
    }

    @Test func restoringANoteKeepsTheCurrentVersion() throws {
        let store = try makeStore()
        var note = Note(title: "Plan", body: "original\n", folder: "F1", now: t0)
        try store.save(note, now: t0)
        note.title = "Plan v2"
        note.body = "rewritten\n"
        try store.save(note, now: t0 + 60)
        try store.update(Note.self, id: note.id, now: t0 + 70) { $0.tags = ["work"] }

        let old = try #require(try store.history(of: note.path).first)
        try store.restoreVersion(old.id, now: t0 + 100)

        let restored = try #require(try store.record(Note.self, id: note.id))
        #expect(restored.title == "Plan")
        #expect(restored.body == "original\n")
        #expect(restored.tags == ["work"])   // only title and text come back
        #expect(restored.folder == "F1")
        #expect(store.dirtyCount == 1)

        let history = try store.history(of: note.path)
        let before = try #require(history.first { $0.reason == .restore })
        #expect(before.content.body == "rewritten\n")
    }

    @Test func restoringATodoBringsBackItsFields() throws {
        let store = try makeStore()
        let todo = Todo(title: "Call", priority: .high, tags: ["a"], now: t0)
        try store.save(todo, now: t0)
        try store.saveVersion(todo.path, content: todo.file, reason: .conflict, date: t0)
        try store.update(Todo.self, id: todo.id, now: t0 + 10) { $0.title = "Call later"; $0.priority = .low; $0.tags = [] }

        try store.restoreVersion(try #require(try store.history(of: todo.path).first).id, now: t0 + 20)
        let restored = try #require(try store.record(Todo.self, id: todo.id))
        #expect(restored.title == "Call")
        #expect(restored.priority == .high)
        #expect(restored.tags == ["a"])
        #expect(restored.created == todo.created)
        #expect(restored.isDeleted == false)
    }

    @Test func conflictsBadgeUntilSeen() async throws {
        let (_, folder) = try tempFolder()
        let a = try makeStore(), b = try makeStore()
        let ea = SyncEngine(folder: folder, store: a), eb = SyncEngine(folder: folder, store: b)
        let note = Note(title: "Plan", body: "v1\n", now: t0)
        try a.save(note, now: t0)
        try await ea.sync()
        try await eb.sync()
        try a.update(Note.self, id: note.id, now: t0 + 10) { $0.body = "from A\n" }
        try b.update(Note.self, id: note.id, now: t0 + 20) { $0.body = "from B\n" }
        try await ea.sync()
        try await eb.sync()

        #expect(try b.unseenConflictKeys() == ["note/\(note.id)"])
        #expect(try a.unseenConflictKeys().isEmpty)
        try b.markConflictsSeen(note.path)
        #expect(try b.unseenConflictKeys().isEmpty)
        // The losing version is still in the history.
        #expect(try b.history(of: note.path).contains { $0.reason == .conflict && $0.content.body == "from A\n" && $0.seen })
    }

    // MARK: Archive

    @Test func archivedNotesKeepTheirPlace() throws {
        let store = try makeStore()
        let note = Note(title: "Old", folder: "F", pinned: true)
        try store.save(note, now: t0)
        try store.update(Note.self, id: note.id, now: t0 + 1) { $0.archived = true }
        let item = try #require(try store.context.fetch(FetchDescriptor<NoteItem>()).first)
        #expect(item.archived)
        #expect(item.folderID == "F")
        #expect(try store.record(Note.self, id: note.id)?.file["archived"] == .bool(true))
    }

    // MARK: Emptying the trash

    @Test func purgingRemovesTrashedRecordsEverywhere() async throws {
        let (root, folder) = try tempFolder()
        let a = try makeStore(), b = try makeStore()
        let ea = SyncEngine(folder: folder, store: a), eb = SyncEngine(folder: folder, store: b)
        let gone = Note(title: "Gone", body: "x\n"), live = Note(title: "Live")
        try a.save(gone)
        try a.save(live)
        try a.saveVersion(gone.path, content: gone.file, reason: .conflict, date: .now)
        try await ea.sync()
        try await eb.sync()

        try a.trash(Note.self, id: gone.id)
        // Asking to purge a record that is not in the trash does nothing.
        let report = try await ea.sync(purging: [gone.path, live.path])
        #expect(report.purged == [gone.path])
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: gone.path.relativePath).path(percentEncoded: false)))
        #expect(try a.record(Note.self, id: live.id) != nil)
        #expect(try a.record(Note.self, id: gone.id) == nil)

        let rb = try await eb.sync()
        #expect(rb.removed == [gone.path])
        #expect(try b.context.fetch(FetchDescriptor<NoteItem>()).map(\.title) == ["Live"])

        try a.deleteHistory(of: gone.path)
        #expect(try a.history(of: gone.path).isEmpty)
    }

    @Test func historySurvivesIndexRebuild() throws {
        let store = try makeStore()
        let note = Note(title: "Keep")
        try store.save(note)
        try store.saveVersion(note.path, content: note.file, reason: .conflict, date: .now)
        try store.eraseIndex()
        #expect(try store.history(of: note.path).count == 1)
    }
}

extension HardeningTests {
    @Test func oldPartOfTheChangeLogIsForgotten() async throws {
        let (root, _) = try tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        // SwiftData keeps the log for databases on disk only.
        let store = IndexStore(container: try IndexStore.makeContainer(name: "log", folder: root))
        let note = Note(title: "First")
        try store.save(note)
        try await Task.sleep(for: .milliseconds(20))
        let between = Date.now
        try await Task.sleep(for: .milliseconds(20))
        try store.update(Note.self, id: note.id) { $0.title = "Second" }

        func log() throws -> [DefaultHistoryTransaction] {
            try ModelContext(store.container).fetchHistory(HistoryDescriptor<DefaultHistoryTransaction>())
        }
        #expect(try log().contains { $0.timestamp < between })
        let recent = try log().filter { $0.timestamp >= between }.count
        #expect(recent > 0)

        try IndexStore.trimChangeLog(of: store.container, before: between)
        #expect(try log().count == recent)
        #expect(try store.record(Note.self, id: note.id)?.title == "Second")
        // Saving goes on as before.
        try store.update(Note.self, id: note.id) { $0.title = "Third" }
        #expect(try store.record(Note.self, id: note.id)?.title == "Third")
    }

    @Test func staleProjectionsAreRecomputedOnce() throws {
        let store = try makeStore()
        let note = Note(title: "N", body: "call \\*\\*the\\*\\* bank\n")
        try store.save(note)
        let item = try #require(try store.context.fetch(FetchDescriptor<NoteItem>()).first)
        item.plainText = "stale"   // as left by an older version of the app
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))
        #expect(try store.reprojectIfNeeded(defaults: defaults, key: "v"))
        #expect(item.plainText == "call **the** bank")
        #expect(try store.reprojectIfNeeded(defaults: defaults, key: "v") == false)
    }
}
