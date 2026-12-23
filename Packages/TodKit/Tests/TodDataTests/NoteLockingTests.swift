import Foundation
import SwiftData
import Testing
@testable import TodCore
@testable import TodData
@testable import TodSync

@MainActor
@Suite("Locked notes in the index")
struct NoteLockingTests {
    let quick = 1000
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func makeStore() throws -> IndexStore {
        IndexStore(container: try IndexStore.makeContainer(name: "lock-\(UUID().uuidString)", inMemory: true))
    }

    /// A store with a password, an open vault and one locked note.
    func locked(_ body: String = "PIN 4711, see [[Other]]\n") async throws -> (IndexStore, String) {
        let store = try makeStore()
        let note = Note(title: "Bank", body: body, tags: ["money"], now: t0)
        try store.save(note, now: t0)
        try await store.createNotePassword("pw", iterations: quick)
        try store.lockNote(id: note.id, now: t0 + 5)
        return (store, note.id)
    }

    func item(_ store: IndexStore, _ id: String) throws -> NoteItem {
        try #require(try store.context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.recordID == id })).first)
    }

    /// Everything the index holds about a note, as text.
    func stored(_ store: IndexStore, _ id: String) throws -> String {
        let i = try item(store, id)
        let entry = try #require(try store.entry(RecordPath(.note, id)))
        let versions = try store.versions(of: RecordPath(.note, id)).map { RecordCodec.encodeString($0.content, kind: .note) }
        return ([i.body, i.plainText, i.preview, i.linkKeys.joined(), String(decoding: entry.content, as: UTF8.self)] + versions).joined(separator: "\n")
    }

    @Test func nothingReadableIsStoredOrFound() async throws {
        let (store, id) = try await locked()
        let i = try item(store, id)
        #expect(i.isLocked)
        #expect(i.title == "Bank")
        #expect(i.tagNames == ["money"])
        #expect(try !stored(store, id).contains("4711"))
        #expect(try !stored(store, id).contains("Other"))
        #expect(try store.search("4711").isEmpty)
        #expect(try store.search("bank").notes.count == 1)
        #expect(try store.lockedNoteCount() == 1)
        #expect(try store.tidyExportFiles().isEmpty)
        try store.update(Note.self, id: id) { $0.pinned = true }
        #expect(try store.widgetSnapshot(hasFolder: true).pinnedNotes.first?.preview == "Locked")
    }

    @Test func thePasswordOpensItUntilTheVaultIsClosed() async throws {
        let (store, id) = try await locked("PIN 4711\n")
        #expect(store.readableText(of: try item(store, id)) == "PIN 4711\n")
        store.vault.close()
        #expect(store.readableText(of: try item(store, id)) == nil)
        await #expect(throws: NoteLockError.wrongPassword) { try await store.unlockNotes(password: "no", for: id) }
        #expect(!store.vault.isOpen)
        try await store.unlockNotes(password: "pw", for: id)
        #expect(store.readableText(of: try item(store, id)) == "PIN 4711\n")
    }

    @Test func editingKeepsItLocked() async throws {
        let (store, id) = try await locked("One\n")
        try store.setText("Two 4711\n", ofNote: id)
        #expect(store.readableText(of: try item(store, id)) == "Two 4711\n")
        #expect(try !stored(store, id).contains("4711"))
        // The same text again is no edit.
        let before = try item(store, id).body
        try store.setText("Two 4711\n", ofNote: id)
        #expect(try item(store, id).body == before)

        #expect(try store.append("Three", toNote: id))
        #expect(store.readableText(of: try item(store, id)) == "Two 4711\n\nThree\n")

        store.vault.close()
        let closed = try item(store, id).body
        #expect(throws: NoteLockError.locked) { try store.setText("Lost\n", ofNote: id) }
        #expect(throws: NoteLockError.locked) { try store.append("Four", toNote: id) }
        #expect(try item(store, id).body == closed)
        // What is not the text can still change.
        try store.update(Note.self, id: id) { $0.title = "Bank account" }
        try await store.unlockNotes(password: "pw")
        #expect(store.readableText(of: try item(store, id)) == "Two 4711\n\nThree\n")
    }

    @Test func historyIsLockedAndOpenedWithTheNote() async throws {
        let store = try makeStore()
        var note = Note(title: "N", body: "First 4711\n", now: t0)
        try store.save(note, now: t0)
        note.body = "Second\n"
        try store.save(note, now: t0 + 3600)
        let path = RecordPath(.note, note.id)
        #expect(try store.history(of: path).count == 1)

        try await store.createNotePassword("pw", iterations: quick)
        try store.lockNote(id: note.id, now: t0 + 7200)
        // Locking keeps no readable copy of what was there.
        #expect(try store.history(of: path).count == 1)
        #expect(try !stored(store, note.id).contains("4711"))
        let version = try #require(try store.history(of: path).first)
        #expect(store.readable(version.content).body == "First 4711\n")

        try store.restoreVersion(version.id, now: t0 + 9000)
        #expect(try item(store, note.id).isLocked)
        #expect(store.readableText(of: try item(store, note.id)) == "First 4711\n")
        #expect(try !stored(store, note.id).contains("4711"))

        try store.removeLock(id: note.id, now: t0 + 10_000)
        #expect(try item(store, note.id).body == "First 4711\n")
        #expect(try item(store, note.id).plainText.contains("4711"))
        #expect(try store.history(of: path).allSatisfy { !LockedText.isLocked($0.content.body) })
    }

    @Test func removingTheLockNeedsThePassword() async throws {
        let (store, id) = try await locked()
        store.vault.close()
        #expect(throws: NoteLockError.locked) { try store.removeLock(id: id) }
        #expect(try item(store, id).isLocked)
        let other = Note(title: "Other", body: "x\n")
        try store.save(other)
        #expect(throws: NoteLockError.locked) { try store.lockNote(id: other.id) }
        #expect(try !item(store, other.id).isLocked)
    }

    @Test func aNewPasswordOpensEveryNote() async throws {
        let (store, id) = try await locked("PIN\n")
        let sealed = try item(store, id).body
        store.vault.close()
        await #expect(throws: NoteLockError.wrongPassword) { try await store.changeNotePassword(from: "no", to: "new", iterations: quick) }
        try await store.changeNotePassword(from: "pw", to: "new", iterations: quick)
        #expect(try item(store, id).body == sealed, "no note is rewritten")
        store.vault.close()
        await #expect(throws: NoteLockError.wrongPassword) { try await store.unlockNotes(password: "pw") }
        try await store.unlockNotes(password: "new", for: id)
        #expect(store.readableText(of: try item(store, id)) == "PIN\n")
    }

    @Test func aForgottenPasswordIsReplacedWithTheKey() async throws {
        let (store, id) = try await locked("PIN\n")
        let kept = store.vault.openKeys
        #expect(try store.noteKeyIDs() == Set(kept.map(\.id)))
        store.vault.close()
        await #expect(throws: NoteLockError.locked) { try await store.resetNotePassword(to: "new", with: [], iterations: quick) }
        try await store.resetNotePassword(to: "new", with: kept, iterations: quick)
        store.vault.close()
        try await store.unlockNotes(password: "new", for: id)
        #expect(store.readableText(of: try item(store, id)) == "PIN\n")
        #expect(try store.noteKeys().count == 1)

        // Even if the key's file was deleted from the folder.
        try store.context.fetch(FetchDescriptor<RecordEntry>(predicate: #Predicate { $0.kindRaw == "key" })).forEach(store.context.delete)
        try store.context.save()
        store.vault.close()
        #expect(!store.hasNotePassword)
        await #expect(throws: NoteLockError.noPassword) { try await store.unlockNotes(password: "new") }
        #expect(try store.noteKeyIDs() == Set(kept.map(\.id)))
        try await store.resetNotePassword(to: "again", with: kept, iterations: quick)
        store.vault.close()
        try await store.unlockNotes(password: "again", for: id)
    }

    @Test func passwordsChosenOnTwoDevicesComeTogether() async throws {
        let (a, first) = try await locked("From A\n")
        let (b, second) = try await locked("From B\n")
        try await b.changeNotePassword(from: "pw", to: "other", iterations: quick)
        // B's note and key arrive on A.
        for path in try [RecordPath(.note, second), #require(try b.noteKeys().first).path] {
            let content = try #require(try b.record(path)).content
            #expect(try a.applyRemote(path, content: content, sync: SyncState(hash: "h", snapshot: content)))
        }
        a.vault.close()
        try await a.unlockNotes(password: "pw", for: first)
        await #expect(throws: NoteLockError.otherPassword) { try await a.unlockNotes(password: "pw", for: second) }
        try await a.unlockNotes(password: "other", for: second)
        #expect(a.readableText(of: try item(a, first)) == "From A\n")
        try await a.changeNotePassword(from: "pw", to: "one", iterations: quick)
        a.vault.close()
        try await a.unlockNotes(password: "one", for: first)
        #expect(a.readableText(of: try item(a, second)) == "From B\n")
    }

    /// The note was locked on another device: this one still has readable versions, which go at the next chance.
    @Test func lockingArrivesFromAnotherDevice() async throws {
        let (b, id) = try await locked("PIN 4711\n")
        let a = try makeStore()
        try a.save(Note(id: id, title: "Bank", body: "PIN 4711 old\n", now: t0), now: t0)
        try a.save(Note(id: id, title: "Bank", body: "PIN 4711\n", now: t0), now: t0 + 3600)
        let path = RecordPath(.note, id)
        let mine = try #require(try a.record(path)).content
        #expect(try a.commitWrite(path, expected: mine, content: mine, sync: SyncState(hash: "h0", snapshot: mine)))
        #expect(try a.history(of: path).count == 1)
        for p in try [path, #require(try b.noteKeys().first).path] {
            let content = try #require(try b.record(p)).content
            #expect(try a.applyRemote(p, content: content, sync: SyncState(hash: "h", snapshot: content)))
        }
        #expect(try item(a, id).isLocked)
        #expect(a.readableText(of: try item(a, id)) == nil)
        #expect(try a.history(of: path).count == 1, "no readable copy is added")
        try await a.unlockNotes(password: "pw", for: id)
        #expect(try !stored(a, id).contains("4711"))
        let entry = try #require(try a.entry(path))
        #expect(!String(decoding: entry.syncedSnapshot ?? Data(), as: UTF8.self).contains("4711"))
    }

    @Test func linkedTodosFollowOnceTheNoteIsOpen() async throws {
        let (store, id) = try await locked("- [ ] Milk ^t-1\n- [ ] Bread ^t-2\n")
        let milk = try store.makeTodo(fromLine: "t-1", inNote: id, title: "Milk", checked: false)
        let bread = try store.makeTodo(fromLine: "t-2", inNote: id, title: "Bread", checked: false)
        // Open: both ways at once.
        try store.setText("- [x] Milk ^t-1\n- [ ] Bread ^t-2\n", ofNote: id)
        #expect(try store.record(Todo.self, id: milk.id)?.status == .done)
        try store.update(Todo.self, id: milk.id) { $0.setStatus(.todo) }
        #expect(store.readableText(of: try item(store, id)) == "- [ ] Milk ^t-1\n- [ ] Bread ^t-2\n")

        // Locked: the lines wait, and don't change the todos back.
        store.vault.close()
        for t in [milk, bread] { try store.update(Todo.self, id: t.id) { $0.setStatus(.done) } }
        try await store.unlockNotes(password: "pw")
        #expect(store.readableText(of: try item(store, id)) == "- [x] Milk ^t-1\n- [x] Bread ^t-2\n")
        for t in [milk, bread] { #expect(try store.record(Todo.self, id: t.id)?.status == .done) }
    }

    @Test func templatesAndLocksDontMix() async throws {
        let (store, id) = try await locked()
        #expect(throws: NoteLockError.isTemplate) { try store.setTemplate(id, .note) }
        var template = Note(title: "T", body: "x\n")
        template.template = .note
        try store.save(template)
        #expect(throws: NoteLockError.isTemplate) { try store.lockNote(id: template.id) }
    }

    @Test func attachmentsStillInUseAreKept() async throws {
        let (store, id) = try await locked("![](../attachments/A.png)\n![](../attachments/B.png)\n")
        try store.save(Note(title: "Also", body: "![](../attachments/B.png)\n"))
        #expect(try store.attachments(of: RecordPath(.note, id)) == ["A.png", "B.png"])
        try store.removeLock(id: id, attachments: ["A.png": "C.png"])
        #expect(try item(store, id).body == "![](../attachments/C.png)\n![](../attachments/B.png)\n")
        #expect(try store.unusedAttachments(among: ["A.png", "B.png"]) == UnusedAttachments(unmentioned: ["A.png"], allRead: true))
        // Not while there is a note that can't be checked.
        try store.lockNote(id: id)
        store.vault.close()
        let checked = try store.unusedAttachments(among: ["A.png", "B.png"])
        #expect(checked.unused.isEmpty && checked.undecided == ["A.png"], "the other note uses B")
    }

    /// The files of the database, not what it answers: SQLite keeps replaced values for a while.
    @Test func theOldTextIsErasedFromTheDatabaseFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "erase-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = IndexStore(container: try IndexStore.makeContainer(name: "Index", folder: folder))
        func remains() throws -> [String] {
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { try Data(contentsOf: $0).range(of: Data("zanzibar".utf8)) != nil }.map(\.lastPathComponent)
        }

        // Long enough to need pages of its own, and with an earlier version and a synced copy.
        let filler = String(repeating: "zanzibar and more. ", count: 2000)
        let note = Note(title: "Bank", body: filler, now: t0)
        let path = RecordPath(.note, note.id)
        try store.save(note, now: t0)
        try store.saveVersion(path, content: note.file, reason: .snapshot, date: t0)
        #expect(try store.commitWrite(path, expected: try #require(try store.record(path)).content, content: try #require(try store.record(path)).content,
                                      sync: SyncState(hash: "a", snapshot: note.file, stamp: nil)))
        try await store.createNotePassword("pw", iterations: quick)
        #expect(store.erasing == nil)
        try store.lockNote(id: note.id, now: t0 + 5)
        #expect(store.erasing != nil)
        let sealed = try #require(try store.record(path)).content
        #expect(try store.commitWrite(path, expected: sealed, content: sealed, sync: SyncState(hash: "b", snapshot: sealed, stamp: nil)))
        #expect(try !remains().isEmpty)

        #expect(store.eraseOldText())
        #expect(try remains() == [])
        // The database still works, and still has the note.
        #expect(store.readableText(of: try #require(try store.record(Note.self, id: note.id))) == filler)
        try store.save(Note(title: "After", body: "x", now: t0), now: t0 + 9)
        #expect(try store.context.fetchCount(FetchDescriptor<NoteItem>()) == 2)
    }
}
