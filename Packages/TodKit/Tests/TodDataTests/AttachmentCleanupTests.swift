import Foundation
import TodCore
import TodSync
import Testing
@testable import TodData

/// The files of a note go with it when it is removed for good, and only then.
@MainActor
@Suite("Attachments of removed records")
struct AttachmentCleanupTests {
    let root: URL
    let folder: LocalFolder
    let store: IndexStore
    let engine: SyncEngine

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "cleanup-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root.appending(path: "attachments"), withIntermediateDirectories: true)
        folder = LocalFolder(root: root)
        store = try Self.makeStore()
        engine = SyncEngine(folder: folder, store: store)
    }

    static func makeStore() throws -> IndexStore {
        IndexStore(container: try IndexStore.makeContainer(name: "cleanup-\(UUID().uuidString)", inMemory: true))
    }

    func addFile(_ name: String) throws { try Data([1]).write(to: root.appending(path: "attachments/\(name)")) }

    var files: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: "attachments").path(percentEncoded: false))) ?? []).sorted()
    }

    func note(_ title: String, _ names: String...) throws -> Note {
        for name in names where !files.contains(name) { try addFile(name) }
        let note = Note(title: title, body: names.map { "![](../attachments/\($0))\n" }.joined())
        try store.save(note)
        return note
    }

    @Test func filesStayInTheTrashAndGoWithTheNote() async throws {
        let gone = try note("Gone", "A.png", "B.pdf")
        _ = try note("Live", "C.png")
        try store.trash(Note.self, id: gone.id)
        try await engine.sync()
        #expect(files == ["A.png", "B.pdf", "C.png"], "it can still be restored")
        try await engine.sync(purging: [gone.path])
        #expect(files == ["C.png"])
    }

    @Test func filesGoWhenTheTrashExpires() async throws {
        let old = try note("Old", "A.png")
        try store.trash(Note.self, id: old.id, now: .now - 31 * 24 * 3600)
        let report = try await engine.sync()
        #expect(report.purged == [old.path])
        #expect(report.removedAttachments == ["A.png"])
        #expect(files.isEmpty)
    }

    @Test func aFileInAnEarlierVersionGoesToo() async throws {
        let gone = try note("Gone", "A.png")
        try store.update(Note.self, id: gone.id) { $0.body = "No picture\n" }
        #expect(try store.attachments(of: gone.path) == ["A.png"])
        try store.trash(Note.self, id: gone.id)
        try await engine.sync(purging: [gone.path])
        #expect(files.isEmpty)
    }

    @Test func picturesOfATodoGoWithIt() async throws {
        for name in ["notes.png", "comment.png"] { try addFile(name) }
        var todo = Todo(title: "Gone")
        try store.save(todo)
        try store.update(Todo.self, id: todo.id) { $0.notes = PicturedText(pictures: [.init(source: "../attachments/notes.png")]) }
        try store.update(Todo.self, id: todo.id) { $0.addComment("![](../attachments/comment.png)") }
        todo = try #require(try store.record(Todo.self, id: todo.id))
        // Used by a comment, so a note that also had it doesn't take it along.
        let copy = try note("Copy", "comment.png")
        try store.trash(Note.self, id: copy.id)
        try await engine.sync(purging: [copy.path])
        #expect(files == ["comment.png", "notes.png"])

        try store.trashTodo(id: todo.id)
        try await engine.sync(purging: [todo.path])
        #expect(files.isEmpty)
    }

    @Test func aPictureTakenOutIsDeletedOnceNothingUsesIt() async throws {
        for name in ["kept.png", "gone.png"] { try addFile(name) }
        try store.save(Todo(title: "T", body: "![](../attachments/kept.png)\n"))
        let report = try await engine.sync(checking: ["kept.png", "gone.png"])
        #expect(report.removedAttachments == ["gone.png"])
        #expect(files == ["kept.png"])
    }

    @Test func picturesOfATodoAreFiledUnderItsProject() throws {
        let project = Project(title: "House: roof")
        try store.save(project)
        let todo = Todo(title: "Call Huế", project: project.id), sub = Todo(title: "Ask", parent: todo.id)
        try store.save(todo)
        try store.save(sub)
        #expect(try store.attachmentDirectory(ofTodo: todo.id) == "Todos/House-roof/Call-Huế")
        #expect(try store.attachmentDirectory(ofTodo: sub.id) == "Todos/House-roof/Call-Huế")
    }

    @Test func filesUsedElsewhereStay() async throws {
        let gone = try note("Gone", "note.png", "trash.png", "todo.png", "old.png", "titled.png", "own.png")
        _ = try note("Live", "note.png")
        let trashed = try note("In the trash", "trash.png")
        try store.trash(Note.self, id: trashed.id)
        var todo = Todo(title: "T")
        todo.body = "![](../attachments/todo.png)\n"
        try store.save(todo)
        // Only in the history of another note: restoring that version needs it.
        let edited = try note("Edited", "old.png")
        try store.update(Note.self, id: edited.id) { $0.body = "x\n" }
        // Written by hand in a form the app doesn't show as a picture.
        try store.save(Note(title: "By hand", body: "[a](../attachments/titled.png \"Title\")\n"))

        try store.trash(Note.self, id: gone.id)
        let report = try await engine.sync(purging: [gone.path])
        #expect(report.removedAttachments == ["own.png"])
        #expect(files == ["note.png", "old.png", "titled.png", "todo.png", "trash.png"])
    }

    @Test func filesWaitUntilLockedNotesCanBeChecked() async throws {
        let gone = try note("Gone", "A.png", "B.png")
        let secret = try note("Secret", "B.png")
        try await store.createNotePassword("pw", iterations: 1000)
        try store.lockNote(id: secret.id)
        store.vault.close()
        try store.trash(Note.self, id: gone.id)

        var report = try await engine.sync(purging: [gone.path])
        #expect(report.purged == [gone.path])
        #expect(files == ["A.png", "B.png"])
        #expect(report.uncheckedAttachments == ["A.png", "B.png"])

        try await store.unlockNotes(password: "pw")
        report = try await engine.sync(checking: report.uncheckedAttachments)
        #expect(files == ["B.png"], "the locked note uses it")
        #expect(report.uncheckedAttachments.isEmpty)
    }

    /// A locked note has files of its own, so todos don't have to wait for the password.
    @Test func picturesOfTodosDontWaitForLockedNotes() async throws {
        var todo = Todo(title: "Gone")
        let directory = try { try store.save(todo); return try store.attachmentDirectory(ofTodo: todo.id) }()
        try FileManager.default.createDirectory(at: root.appending(path: "attachments/\(directory)"), withIntermediateDirectories: true)
        let names = ["notes.png", "comment.png", "linked.png"].map { "\(directory)/\($0)" }
        for name in names { try addFile(name) }
        func exist() -> [Bool] { names.map { FileManager.default.fileExists(atPath: root.appending(path: "attachments/\($0)").path(percentEncoded: false)) } }
        try store.update(Todo.self, id: todo.id) {
            $0.notes = PicturedText(pictures: [names[0], names[2]].map { .init(source: AttachmentPath.source(fileName: $0)) })
            $0.addComment("![](../attachments/\(names[1]))")
        }
        todo = try #require(try store.record(Todo.self, id: todo.id))
        _ = try note("Uses one", names[2])
        let gone = try note("Gone", "A.png"), secret = try note("Secret", "B.png")
        try await store.createNotePassword("pw", iterations: 1000)
        try store.lockNote(id: secret.id)
        store.vault.close()

        // The comment is deleted.
        try store.update(Todo.self, id: todo.id) { $0.removeComment(todo.comments[0].id) }
        var report = try await engine.sync(checking: [names[1]])
        #expect(report.removedAttachments == [names[1]])
        #expect(exist() == [true, false, true])

        // The todo, along with a note, whose file does wait.
        try store.trashTodo(id: todo.id)
        try store.trash(Note.self, id: gone.id)
        report = try await engine.sync(purging: [todo.path, gone.path])
        #expect(report.removedAttachments == [names[0]])
        #expect(report.uncheckedAttachments == ["A.png"])
        #expect(exist() == [false, false, true], "a note uses the last one")
    }

    @Test func theOtherDeviceDeletesNothingItself() async throws {
        let other = try Self.makeStore()
        let otherEngine = SyncEngine(folder: folder, store: other)
        let gone = try note("Gone", "A.png")
        try await engine.sync()
        try await otherEngine.sync()
        try store.trash(Note.self, id: gone.id)
        try await engine.sync(purging: [gone.path])
        #expect(files.isEmpty)
        let report = try await otherEngine.sync()
        #expect(report.removed == [gone.path])
        #expect(report.removedAttachments.isEmpty && report.uncheckedAttachments.isEmpty)
    }

    @Test func theDirectoryOfTheNoteGoesWithItsLastFile() async throws {
        let work = Folder(name: "Work"), clients = Folder(name: "Clients", parent: work.id)
        try store.save(work)
        try store.save(clients)
        var gone = Note(title: "Trip: Huế", folder: clients.id)
        try store.save(gone)
        let directory = try store.attachmentDirectory(ofNote: gone.id)
        #expect(directory == "Work/Clients/Trip-Huế")
        try FileManager.default.createDirectory(at: root.appending(path: "attachments/\(directory)"), withIntermediateDirectories: true)
        try addFile(directory + "/A-12345678.png")
        try addFile(directory + "/.DS_Store")
        gone.body = "![](../attachments/\(directory)/A-12345678.png)\n"
        try store.save(gone)
        try store.trash(Note.self, id: gone.id)
        let report = try await engine.sync(purging: [gone.path])
        #expect(report.removedAttachments == [directory + "/A-12345678.png"])
        #expect(try FileManager.default.subpathsOfDirectory(atPath: root.appending(path: "attachments").path(percentEncoded: false)).sorted() == ["Work", "Work/Clients"])
    }

    @Test func onlyFilesInTheDirectoryAreRemoved() throws {
        try Data([1]).write(to: root.appending(path: "keep.txt"))
        for name in ["../keep.txt", "..", ".", "", "missing.png"] { try folder.removeAttachment(name) }
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "keep.txt").path(percentEncoded: false)))
        #expect(files.isEmpty)
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "attachments").path(percentEncoded: false)))
    }
}
