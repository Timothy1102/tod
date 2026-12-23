import Foundation
import TodCore
import TodSync
import Observation
import SwiftData

// Locked notes. The index holds their text the way the folder does, encrypted (TodCore/Notes/NoteLock.swift);
// it can be read only while the vault has the key, which is from entering the password until it is closed.

/// The keys of the passwords entered, in memory only.
@MainActor
@Observable
public final class NoteVault {
    private(set) var keys: [String: NoteKeyMaterial] = [:]
    /// The text of notes on screen, so that it is not decrypted again for every redraw.
    @ObservationIgnored private var texts: [String: (sealed: String, text: String)] = [:]

    public var isOpen: Bool { !keys.isEmpty }
    /// The open keys, to encrypt attachments with or to keep in the keychain.
    public var openKeys: [NoteKeyMaterial] { keys.values.sorted { $0.id < $1.id } }

    func open(_ new: [NoteKeyMaterial]) {
        for key in new where keys[key.id] != key { keys[key.id] = key }
    }

    /// Forgets the keys and every text read with them.
    public func close() {
        texts = [:]
        if isOpen { keys = [:] }
    }

    func text(of noteID: String, sealed: String) -> String? {
        guard let id = LockedText.keyID(of: sealed), let key = keys[id] else { return nil }
        if let known = texts[noteID], known.sealed == sealed { return known.text }
        guard let text = try? LockedText.open(sealed, with: key) else { return nil }
        texts[noteID] = (sealed, text)
        return text
    }

    func seal(_ text: String, of noteID: String, with key: NoteKeyMaterial) throws -> String {
        let sealed = try LockedText.seal(text, with: key)
        texts[noteID] = (sealed, text)
        return sealed
    }

    func forget(_ noteID: String) { texts[noteID] = nil }
}

extension IndexStore {
    // MARK: Reading and writing text

    /// The Markdown of a note; nil if it is locked and the password was not entered.
    public func readableText(of note: Note) -> String? {
        note.isLocked ? vault.text(of: note.id, sealed: note.body) : note.body
    }

    /// The Markdown of a note; nil if it is locked and the password was not entered.
    public func readableText(of note: NoteItem) -> String? {
        note.isLocked ? vault.text(of: note.recordID, sealed: note.body) : note.body
    }

    /// Changes the text of a note. That of a locked note is encrypted first, and refused while it is locked.
    public func setText(_ text: String, ofNote id: String, now: Date = .now) throws {
        guard let note = try record(Note.self, id: id) else { return }
        guard note.isLocked else {
            try update(Note.self, id: id, now: now) { $0.body = text }
            return
        }
        guard let old = readableText(of: note), let key = LockedText.keyID(of: note.body).flatMap({ vault.keys[$0] }) else { throw NoteLockError.locked }
        // Encrypting the same text again would look like an edit.
        guard text != old else { return }
        let sealed = try vault.seal(text, of: id, with: key)
        try update(Note.self, id: id, now: now) { $0.body = sealed }
    }

    /// A version or record of a note with its text readable, if it is locked and the password was entered.
    public func readable(_ file: RecordFile) -> RecordFile {
        guard let key = LockedText.keyID(of: file.body).flatMap({ vault.keys[$0] }), let text = try? LockedText.open(file.body, with: key) else { return file }
        var out = file
        out.body = text
        return out
    }

    // MARK: Password

    /// The records the password opens, the first one made first.
    public func noteKeys() throws -> [NoteKey] {
        try allRecords(NoteKey.self).filter { !$0.isDeleted }.sorted { ($0.created, $0.id) < ($1.created, $1.id) }
    }

    /// A password was chosen, here or on another device.
    public var hasNotePassword: Bool { ((try? noteKeys()) ?? []).isEmpty == false }

    /// Notes that are locked, those in Recently Deleted left out.
    public func lockedNoteCount() throws -> Int {
        try context.fetchCount(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.isLocked && $0.deletedAt == nil }))
    }

    /// The keys in use: of the password, and of every locked note (whose record may not have arrived yet).
    public func noteKeyIDs() throws -> Set<String> {
        let locked = try context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.isLocked }))
        return Set(try noteKeys().map(\.id)).union(locked.compactMap { LockedText.keyID(of: $0.body) })
    }

    /// Chooses the first password. The vault is open afterwards.
    public func createNotePassword(_ password: String, iterations: Int = NoteKey.defaultIterations, now: Date = .now) async throws {
        try await setNotePassword(password, for: [.random()], iterations: iterations, now: now)
    }

    /// Opens the vault with the password.
    ///
    /// - Parameter noteID: the note to be read. It may have been locked with another password than the one that is right.
    public func unlockNotes(password: String, for noteID: String? = nil, now: Date = .now) async throws {
        vault.open(try await keys(openedBy: password))
        try tidyLockedNotes(now: now)
        if let noteID, let note = try record(Note.self, id: noteID), readableText(of: note) == nil {
            guard let id = LockedText.keyID(of: note.body) else { throw NoteLockError.damaged }
            throw vault.keys[id] == nil ? NoteLockError.otherPassword : NoteLockError.damaged
        }
    }

    /// A new password for all locked notes, for someone who knows the current one.
    public func changeNotePassword(from current: String, to new: String, iterations: Int = NoteKey.defaultIterations, now: Date = .now) async throws {
        vault.open(try await keys(openedBy: current))
        // Every open key: notes locked with different passwords have the same one from now on.
        try await setNotePassword(new, for: vault.openKeys, iterations: iterations, now: now)
        try tidyLockedNotes(now: now)
    }

    /// A new password for whoever holds the keys, without the current one. The caller has made sure who is asking.
    public func resetNotePassword(to new: String, with keys: [NoteKeyMaterial], iterations: Int = NoteKey.defaultIterations, now: Date = .now) async throws {
        guard !keys.isEmpty else { throw NoteLockError.locked }
        vault.open(keys)
        try await setNotePassword(new, for: vault.openKeys, iterations: iterations, now: now)
        try tidyLockedNotes(now: now)
    }

    private func setNotePassword(_ password: String, for keys: [NoteKeyMaterial], iterations: Int, now: Date) async throws {
        let made = try await Task.detached(priority: .userInitiated) {
            try keys.map { try NoteKey($0, password: password, iterations: iterations, now: now) }
        }.value
        for new in made {
            if try record(NoteKey.self, id: new.id) != nil {
                try update(NoteKey.self, id: new.id, now: now) { $0.lock = new.lock }
            } else {
                try save(new, now: now)
            }
        }
        vault.open(keys)
    }

    private func keys(openedBy password: String) async throws -> [NoteKeyMaterial] {
        let records = try noteKeys()
        guard !records.isEmpty else { throw NoteLockError.noPassword }
        let results = await Task.detached(priority: .userInitiated) {
            records.map { record in Result { try record.open(password: password) } }
        }.value
        let opened = results.compactMap { try? $0.get() }
        if opened.isEmpty { _ = try results[0].get() }
        return opened
    }

    // MARK: Locking and unlocking a note

    /// The key a note is locked with from now on; nil until the password was entered.
    public func lockingKey() throws -> NoteKeyMaterial? { try noteKeys().compactMap { vault.keys[$0.id] }.first }

    /// The key a locked note is encrypted with; nil if it is not locked, or the password was not entered.
    public func key(ofNote id: String) throws -> NoteKeyMaterial? {
        try record(Note.self, id: id).flatMap { LockedText.keyID(of: $0.body) }.flatMap { vault.keys[$0] }
    }

    public func isLocked(note id: String) throws -> Bool { try record(Note.self, id: id)?.isLocked == true }

    /// Encrypts a note and its version history. The vault has to be open, and stays open.
    ///
    /// - Parameter attachments: files of the note that were encrypted too (old name → new name).
    public func lockNote(id: String, attachments: [String: String] = [:], now: Date = .now) throws {
        guard let note = try record(Note.self, id: id), !note.isLocked else { return }
        guard note.template == nil else { throw NoteLockError.isTemplate }
        guard let key = try lockingKey() else { throw NoteLockError.locked }
        let sealed = try vault.seal(AttachmentPath.renaming(attachments, inMarkdown: note.body), of: id, with: key)
        try sealHistory(of: id, with: key, attachments: attachments)
        try update(Note.self, id: id, now: now) { $0.body = sealed }
    }

    /// Makes a locked note an ordinary one again, along with its version history.
    public func removeLock(id: String, attachments: [String: String] = [:], now: Date = .now) throws {
        guard let note = try record(Note.self, id: id), note.isLocked else { return }
        guard let text = readableText(of: note) else { throw NoteLockError.locked }
        for version in try versionRecords(of: id) {
            guard let file = try? RecordCodec.decode(version.content, kind: .note), LockedText.isLocked(file.body) else { continue }
            var opened = readable(file)
            opened.body = AttachmentPath.renaming(attachments, inMarkdown: opened.body)
            version.content = RecordCodec.encode(opened, kind: .note)
        }
        try update(Note.self, id: id, now: now) { $0.body = AttachmentPath.renaming(attachments, inMarkdown: text) }
        vault.forget(id)
    }

    /// Where in `attachments/` new files of a note go, named after its folder and title. Never after its text,
    /// which may be locked.
    public func attachmentDirectory(ofNote id: String) throws -> String {
        guard let note = try record(Note.self, id: id) else { return "" }
        var folders: [String] = [], seen = Set<String>(), next = note.folder
        while let id = next, seen.insert(id).inserted, let folder = try record(Folder.self, id: id) {
            folders.insert(folder.name, at: 0)
            next = folder.parent
        }
        return AttachmentPath.directory(folders: folders, title: note.title, created: LocalDate(note.created))
    }

    /// The same for the pictures of a todo, in its notes and comments. A subtask's are with those of its todo.
    public func attachmentDirectory(ofTodo id: String) throws -> String {
        guard var todo = try record(Todo.self, id: id) else { return "" }
        if let parent = try todo.parent.flatMap({ try record(Todo.self, id: $0) }) { todo = parent }
        let project = try todo.project.flatMap { try record(Project.self, id: $0)?.title }
        return AttachmentPath.directory(ofTodoIn: project, title: todo.title, created: LocalDate(todo.created))
    }

    /// The attachments a record links to, now or in an earlier version, as far as they can be read.
    public func attachments(of path: RecordPath) throws -> Set<String> {
        guard let current = try record(path)?.content else { return [] }
        let key = RecordEntry.key(path)
        let versions = try context.fetch(FetchDescriptor<RecordVersion>(predicate: #Predicate { $0.key == key }))
            .compactMap { try? RecordCodec.decode($0.content, kind: path.kind) }
        return ([current] + versions).reduce(into: []) { $0.formUnion(AttachmentPath.referenced(in: readable($1))) }
    }

    /// Which of the files no record mentions any more, now or in an earlier version.
    public func unusedAttachments(among names: Set<String>) throws -> UnusedAttachments {
        var left = names, allRead = true
        guard !left.isEmpty else { return UnusedAttachments(unmentioned: [], allRead: true) }
        for note in try context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.isLocked })) {
            guard let text = readableText(of: note) else {
                allRead = false
                continue
            }
            left.subtract(AttachmentPath.mentioned(left, in: text))
        }
        var live = Set<String>()
        var entries = FetchDescriptor<RecordEntry>()
        entries.propertiesToFetch = [\.key, \.content]
        for entry in try context.fetch(entries) {
            live.insert(entry.key)
            left.subtract(AttachmentPath.mentioned(left, in: String(decoding: entry.content, as: UTF8.self)))
        }
        // Versions of a record that is gone can't be restored, so they don't count.
        for version in try context.fetch(FetchDescriptor<RecordVersion>()) where live.contains(version.key) && !left.isEmpty {
            var text = String(decoding: version.content, as: UTF8.self)
            if let path = Self.path(forKey: version.key), path.kind == .note, let file = try? RecordCodec.decode(version.content, kind: .note), LockedText.isLocked(file.body) {
                text = readable(file).body
                if LockedText.isLocked(text) { allRead = false }
            }
            left.subtract(AttachmentPath.mentioned(left, in: text))
        }
        return UnusedAttachments(unmentioned: left, allRead: allRead)
    }

    /// What had to wait for the password: earlier versions of notes that were locked on another device, and
    /// lines whose todo changed while the note was locked.
    private func tidyLockedNotes(now: Date) throws {
        // The todos are ahead: a line that was not brought up to date yet must not change its todo back.
        let wasUpdating = isUpdatingLinkedLines
        isUpdatingLinkedLines = true
        defer { isUpdatingLinkedLines = wasUpdating }
        for note in try context.fetch(FetchDescriptor<NoteItem>(predicate: #Predicate { $0.isLocked })) {
            let id = note.recordID
            guard let key = LockedText.keyID(of: note.body).flatMap({ vault.keys[$0] }) else { continue }
            try sealHistory(of: id, with: key)
            guard note.deletedAt == nil else { continue }
            for item in try context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.sourceNoteID == id && $0.deletedAt == nil })) {
                if let todo = try record(Todo.self, id: item.recordID) { try updateLine(of: todo, now: now) }
            }
        }
        if context.hasChanges { try context.save() }
    }

    private func sealHistory(of noteID: String, with key: NoteKeyMaterial, attachments: [String: String] = [:]) throws {
        for version in try versionRecords(of: noteID) {
            guard var file = try? RecordCodec.decode(version.content, kind: .note), !LockedText.isLocked(file.body) else { continue }
            file.body = try LockedText.seal(AttachmentPath.renaming(attachments, inMarkdown: file.body), with: key)
            version.content = RecordCodec.encode(file, kind: .note)
            eraseOldTextSoon()
        }
    }

    private func versionRecords(of noteID: String) throws -> [RecordVersion] {
        let key = RecordEntry.key(RecordPath(.note, noteID))
        return try context.fetch(FetchDescriptor<RecordVersion>(predicate: #Predicate { $0.key == key }))
    }
}
